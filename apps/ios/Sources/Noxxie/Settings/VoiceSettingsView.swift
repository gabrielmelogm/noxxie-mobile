import AVFoundation
import SwiftUI

struct VoiceSettingsView: View {
    @Environment(VoiceModel.self) private var voice
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @State private var test = MicrophoneTest()
    @State private var permissionRequest: Task<Void, Never>?

    var body: some View {
        SettingsPage("Voz e vídeo") {
            SettingsGroup("Voz") {
                Menu {
                    Button(settingsString("Automático", locale: locale)) { voice.selectMicrophone(nil) }
                    ForEach(voice.microphones, id: \.uid) { input in
                        Button(input.portName) { voice.selectMicrophone(input) }
                    }
                } label: {
                    SettingsRow("Microfone") {
                        SettingsText(voice.microphoneName).foregroundStyle(Theme.muted)
                        SettingsChevron("chevron.up.chevron.down")
                    }
                }
                .buttonStyle(.plain)
                SettingsDivider()
                Menu {
                    Button(settingsString("Alto-falante", locale: locale)) { voice.selectOutput(speaker: true) }
                    Button(settingsString("Receptor do iPhone", locale: locale)) { voice.selectOutput(speaker: false) }
                    ForEach(voice.microphones.filter { $0.portType != .builtInMic }, id: \.uid) { port in
                        Button(port.portName) { voice.selectMicrophone(port) }
                    }
                } label: {
                    SettingsRow("Saída de áudio") {
                        SettingsText(voice.outputName).foregroundStyle(Theme.muted)
                        SettingsChevron("chevron.up.chevron.down")
                    }
                }
                .buttonStyle(.plain)
            }
            .disabled(test.phase != .idle)
            VStack(spacing: 10) {
                SettingsGroup("Volume") {
                    slider("Microfone", binding: audio(\.microphone), range: 0...2, showValue: true)
                    slider("Saída", binding: audio(\.output), showValue: true)
                }
                SettingsGroup {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            Button(action: toggleTest) {
                                SettingsPill(title: test.phase.buttonTitle, symbol: test.phase.symbol)
                            }
                            .buttonStyle(.plain)
                            .disabled(permissionRequest != nil || voice.inCall)
                            TimelineView(.animation(minimumInterval: 0.06, paused: test.phase != .recording)) { _ in
                                meter(test.level)
                            }
                        }
                        SettingsText(voice.inCall ? "Saia da chamada para testar o microfone." : test.phase.description)
                            .font(.caption).foregroundStyle(Theme.muted)
                        if let error = test.error { SettingsText(error).font(.footnote).foregroundStyle(Color(hex: 0xFF858C)) }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                SettingsGroup {
                    slider("Sensibilidade", binding: audio(\.sensitivity))
                }
                SettingsNote("Aumente o nível para filtrar sons mais baixos.")
            }
        }
        .onAppear { voice.prepareRoutePicker() }
        .onDisappear { stopTest() }
        .onChange(of: voice.inCall) { _, inCall in if inCall { stopTest() } }
        .onChange(of: scenePhase) { _, phase in if phase == .background { stopTest() } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { notification in
            if notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                stopTest()
            }
        }
    }

    private func audio(_ keyPath: WritableKeyPath<VoiceAudioPreferences, Double>) -> Binding<Double> {
        Binding { voice.audioPreferences[keyPath: keyPath] } set: { value in
            var preferences = voice.audioPreferences
            preferences[keyPath: keyPath] = value
            voice.updateAudioPreferences(preferences)
            test.apply(preferences)
        }
    }

    private func slider(_ title: String, binding: Binding<Double>, range: ClosedRange<Double> = 0...1,
                        showValue: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                SettingsText(title).font(.footnote)
                Spacer()
                if showValue {
                    Text(binding.wrappedValue.formatted(.percent.precision(.fractionLength(0)).locale(locale)))
                        .font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted)
                        .accessibilityHidden(true)
                }
            }
            Slider(value: binding, in: range, step: 0.01)
                .tint(Theme.brand)
                .accessibilityLabel(Text(settingsString(title, locale: locale)))
                .accessibilityValue(Text(binding.wrappedValue.formatted(.percent.precision(.fractionLength(0)).locale(locale))))
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    private func meter(_ level: Double) -> some View {
        HStack(spacing: 3) {
            ForEach(0..<20) { segment in
                RoundedRectangle(cornerRadius: 1)
                    .fill(Double(segment + 1) / 20 <= level ? Theme.brand : .white.opacity(0.13))
            }
        }
        .frame(height: 15)
        .accessibilityHidden(true)
    }

    private func toggleTest() {
        switch test.phase {
        case .recording:
            test.playRecording()
        case .playing:
            stopTest()
        case .idle:
            test.error = nil
            permissionRequest = Task {
                let allowed = await AVAudioApplication.requestRecordPermission()
                guard !Task.isCancelled else { return }
                permissionRequest = nil
                guard allowed else {
                    test.error = "Permita o acesso ao microfone nos Ajustes do iPhone."
                    return
                }
                guard !voice.inCall else { return }
                test.start(preferences: voice.audioPreferences, configure: voice.configureMicrophoneTest) { [voice] in
                    if !voice.inCall { voice.deactivateAudio() }
                }
            }
        }
    }

    private func stopTest() {
        permissionRequest?.cancel()
        permissionRequest = nil
        test.stop()
    }
}

private extension MicrophoneTest.Phase {
    var buttonTitle: String {
        switch self {
        case .idle: "Testar"
        case .recording: "Parar e ouvir"
        case .playing: "Parar"
        }
    }

    var symbol: String {
        switch self {
        case .idle: "mic"
        case .recording, .playing: "stop.fill"
        }
    }

    var description: String {
        switch self {
        case .idle: "Grave até 10 segundos e ouça sua voz."
        case .recording: "Gravando… Toque em Parar e ouvir para reproduzir."
        case .playing: "Reproduzindo a gravação."
        }
    }
}
