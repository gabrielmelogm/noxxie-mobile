import AudioToolbox
import Foundation
@preconcurrency import WebRTC

struct VoiceAudioPreferences: Equatable, Sendable {
    var microphone = 1.0
    var output = 1.0
    var sensitivity = 0.0

    static func load() -> Self {
        let defaults = UserDefaults.standard
        let microphone = defaults.object(forKey: "voice.microphoneGain") as? Double ?? 1
        let output = defaults.object(forKey: "voice.outputGain") as? Double ?? 1
        let sensitivity = defaults.double(forKey: "voice.sensitivity")
        return Self(microphone: max(0, min(2, microphone)),
                    output: max(0, min(1, output)),
                    sensitivity: max(0, min(1, sensitivity)))
    }

    func save() {
        let defaults = UserDefaults.standard
        defaults.set(microphone, forKey: "voice.microphoneGain")
        defaults.set(output, forKey: "voice.outputGain")
        defaults.set(sensitivity, forKey: "voice.sensitivity")
    }
}

/// WebRTC usa o VoiceProcessingIO do iOS para eco e redução de ruído.
/// O ADM injeta os ajustes de ganho e sensibilidade entre a unidade e o WebRTC.
final class VoiceAudioDevice: NSObject, RTCAudioDevice, @unchecked Sendable {
    private static let sampleRate = 48_000.0
    private static let maximumFrames: UInt32 = 4_096

    private let lock = NSLock()
    private var preferences = VoiceAudioPreferences.load()
    private var recording = false
    private var playing = false
    private var unit: AudioUnit?
    private var audioDelegate: RTCAudioDeviceDelegate?
    private var delegate: RTCAudioDeviceDelegate? { lock.withLock { audioDelegate } }
    private let samples = UnsafeMutablePointer<Int16>.allocate(capacity: Int(maximumFrames))
    // O portão só é usado pelo callback de entrada.
    private var gateGain: Float = 0
    private var holdFrames: UInt32 = 0

    var deviceInputSampleRate: Double { Self.sampleRate }
    var deviceOutputSampleRate: Double { Self.sampleRate }
    var inputIOBufferDuration: TimeInterval { 0.01 }
    var outputIOBufferDuration: TimeInterval { 0.01 }
    var inputNumberOfChannels: Int { 1 }
    var outputNumberOfChannels: Int { 1 }
    var inputLatency: TimeInterval { 0 }
    var outputLatency: TimeInterval { 0 }

    var isInitialized: Bool { delegate != nil }
    var isPlayoutInitialized: Bool { unit != nil }
    var isRecordingInitialized: Bool { unit != nil }
    var isPlaying: Bool { lock.withLock { playing } }
    var isRecording: Bool { lock.withLock { recording } }

    deinit { samples.deallocate() }

    func update(_ preferences: VoiceAudioPreferences) {
        lock.withLock { self.preferences = preferences }
    }

    func initialize(with delegate: RTCAudioDeviceDelegate) -> Bool {
        lock.withLock { audioDelegate = delegate }
        return true
    }

    func terminateDevice() -> Bool {
        if let unit {
            AudioOutputUnitStop(unit)
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
        }
        unit = nil
        lock.withLock {
            playing = false
            recording = false
            audioDelegate = nil
        }
        return true
    }

    func initializePlayout() -> Bool { prepare() }
    func initializeRecording() -> Bool { prepare() }
    func startPlayout() -> Bool { setRunning(true, recordingSide: false) }
    func stopPlayout() -> Bool { setRunning(false, recordingSide: false) }
    func startRecording() -> Bool { setRunning(true, recordingSide: true) }
    func stopRecording() -> Bool { setRunning(false, recordingSide: true) }

    func resumeAfterInterruption() {
        guard let delegate else { return }
        let owner = Unchecked(value: delegate)
        delegate.dispatchAsync { [weak self] in
            guard let self, self.delegate === owner.value, let unit else { return }
            guard isRecording || isPlaying else { return }
            AudioOutputUnitStop(unit)
            owner.value.notifyAudioInputInterrupted()
            owner.value.notifyAudioOutputInterrupted()
            AudioOutputUnitStart(unit)
        }
    }

    private func setRunning(_ enabled: Bool, recordingSide: Bool) -> Bool {
        guard let unit else { return !enabled }
        let (wasRunning, running) = lock.withLock {
            let wasRunning = recording || playing
            if recordingSide { recording = enabled } else { playing = enabled }
            return (wasRunning, recording || playing)
        }
        guard wasRunning != running else { return true }
        let status = running ? AudioOutputUnitStart(unit) : AudioOutputUnitStop(unit)
        if status != noErr {
            lock.withLock {
                if recordingSide { recording = !enabled } else { playing = !enabled }
            }
        }
        return status == noErr
    }

    private func prepare() -> Bool {
        if unit != nil { return true }
        var description = AudioComponentDescription(componentType: kAudioUnitType_Output,
                                                    componentSubType: kAudioUnitSubType_VoiceProcessingIO,
                                                    componentManufacturer: kAudioUnitManufacturer_Apple,
                                                    componentFlags: 0, componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &description) else { return false }
        var instance: AudioUnit?
        guard AudioComponentInstanceNew(component, &instance) == noErr, let instance else { return false }
        var ready = false
        defer { if !ready { AudioComponentInstanceDispose(instance) } }
        var enabled: UInt32 = 1
        var maxFrames = Self.maximumFrames
        var format = AudioStreamBasicDescription(
            mSampleRate: Self.sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1,
            mBitsPerChannel: 16, mReserved: 0)
        let context = Unmanaged.passUnretained(self).toOpaque()
        var input = AURenderCallbackStruct(inputProc: { ref, flags, timestamp, bus, frames, _ in
            Unmanaged<VoiceAudioDevice>.fromOpaque(ref).takeUnretainedValue().capture(flags, timestamp, bus, frames)
        }, inputProcRefCon: context)
        var output = AURenderCallbackStruct(inputProc: { ref, flags, timestamp, bus, frames, buffer in
            guard let buffer else { return kAudio_ParamError }
            return Unmanaged<VoiceAudioDevice>.fromOpaque(ref).takeUnretainedValue().render(flags, timestamp, bus, frames, buffer)
        }, inputProcRefCon: context)
        guard set(instance, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &enabled),
              set(instance, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &enabled),
              set(instance, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxFrames),
              set(instance, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &format),
              set(instance, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &format),
              set(instance, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 1, &input),
              set(instance, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &output),
              AudioUnitInitialize(instance) == noErr else { return false }
        gateGain = 0
        holdFrames = 0
        unit = instance
        ready = true
        return true
    }

    private func set<T>(_ unit: AudioUnit, _ property: AudioUnitPropertyID, _ scope: AudioUnitScope,
                        _ bus: AudioUnitElement, _ value: inout T) -> Bool {
        withUnsafePointer(to: &value) {
            AudioUnitSetProperty(unit, property, scope, bus, $0, UInt32(MemoryLayout<T>.size)) == noErr
        }
    }

    private func capture(_ flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>, _ timestamp: UnsafePointer<AudioTimeStamp>,
                         _ bus: UInt32, _ frames: UInt32) -> OSStatus {
        let (recording, prefs, delegate) = lock.withLock { (recording, preferences, audioDelegate) }
        guard recording, let unit, let delegate else { return noErr }
        guard frames <= Self.maximumFrames else { return kAudioUnitErr_TooManyFramesToProcess }
        var buffer = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
            mNumberChannels: 1, mDataByteSize: frames * 2, mData: samples))
        let status = AudioUnitRender(unit, flags, timestamp, bus, frames, &buffer)
        guard status == noErr else { return status }
        processInput(frames, prefs: prefs)
        return delegate.deliverRecordedData(flags, timestamp, Int(bus), frames, &buffer, nil, nil)
    }

    private func processInput(_ frames: UInt32, prefs: VoiceAudioPreferences) {
        let input = UnsafeMutableBufferPointer(start: samples, count: Int(frames))
        let gain = Float(prefs.microphone)
        if prefs.sensitivity == 0 {
            for index in input.indices { input[index] = Self.scaled(input[index], by: gain) }
            gateGain = 1
            holdFrames = 0
            return
        }
        let peak = input.reduce(0) { max($0, abs(Int($1))) }
        // 0 deixa o microfone aberto; acima disso, escala de −80 a −15 dBFS.
        let threshold = Float(pow(10, (-80 + 65 * prefs.sensitivity) / 20)) * 32_768
        if Float(peak) * gain >= threshold { holdFrames = UInt32(Self.sampleRate * 0.3) }
        let opening = Float(1 / (Self.sampleRate * 0.005))
        let closing = Float(1 / (Self.sampleRate * 0.02))
        for index in input.indices {
            if holdFrames > 0 {
                holdFrames -= 1
                gateGain = min(1, gateGain + opening)
            } else {
                gateGain = max(0, gateGain - closing)
            }
            input[index] = Self.scaled(input[index], by: gain * gateGain)
        }
    }

    private func render(_ flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>, _ timestamp: UnsafePointer<AudioTimeStamp>,
                        _ bus: UInt32, _ frames: UInt32, _ output: UnsafeMutablePointer<AudioBufferList>) -> OSStatus {
        let (playing, gain, delegate) = lock.withLock { (playing, Float(preferences.output), audioDelegate) }
        let buffers = UnsafeMutableAudioBufferListPointer(output)
        guard playing, let delegate else {
            for buffer in buffers {
                if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
            }
            return noErr
        }
        let status = delegate.getPlayoutData(flags, timestamp, Int(bus), frames, output)
        if status == noErr, gain != 1 {
            for buffer in buffers {
                guard let samples = buffer.mData?.assumingMemoryBound(to: Int16.self) else { continue }
                for index in 0..<(Int(buffer.mDataByteSize) / 2) {
                    samples[index] = Self.scaled(samples[index], by: gain)
                }
            }
        }
        return status
    }

    private static func scaled(_ sample: Int16, by gain: Float) -> Int16 {
        Int16(clamping: Int(Float(sample) * gain))
    }
}
