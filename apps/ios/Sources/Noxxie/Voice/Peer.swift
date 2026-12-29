import Foundation
import NoxxieKit
@preconcurrency import WebRTC

/// A conexão WebRTC com outra pessoa da chamada e o estado da negociação,
/// como o `Peer` de `apps/desktop/src/lib/voice.ts`.
@MainActor
final class Peer {
    let id: String
    let pc: RTCPeerConnection
    /// O `RTCPeerConnection` só guarda o delegate como `weak`.
    let delegate: PeerDelegate

    /// Nome dos streams de vídeo da outra pessoa (tela ou câmera).
    var streams: [String: VideoSource] = [:]
    var makingOffer = false
    var ignoreOffer = false
    var settingAnswer = false
    /// Candidatos que chegaram antes da descrição remota.
    var candidates: [SignalPayload.Candidate] = []
    /// Sinais aplicados um de cada vez, na ordem em que chegaram.
    var queue: Task<Void, Never>?
    /// Prazo para a conexão voltar depois de cair.
    var restore: Task<Void, Never>?

    var sender: RTCRtpSender?
    var cameraSender: RTCRtpSender?
    var voiceReceiver: RTCRtpReceiver?
    var voiceTrack: RTCAudioTrack?
    var screenAudio: RTCAudioTrack?
    /// A que volume a mesa dela chega agora, a caminho de onde deve ficar.
    var distance: Double?

    init(id: String, pc: RTCPeerConnection, delegate: PeerDelegate) {
        self.id = id
        self.pc = pc
        self.delegate = delegate
    }

    /// Fecha a conexão e solta os callbacks.
    func close() {
        queue?.cancel()
        restore?.cancel()
        delegate.detach()
        pc.delegate = nil
        pc.close()
    }
}

/// Caixa para levar objetos do WebRTC (que não são `Sendable`) até a main
/// thread. Os callbacks do WebRTC chegam na thread de sinalização dele.
struct Unchecked<Value>: @unchecked Sendable {
    let value: Value
}

/// Recebe os callbacks do `RTCPeerConnection` e os repassa ao `VoiceModel`
/// na main thread, na ordem em que chegaram.
final class PeerDelegate: NSObject, RTCPeerConnectionDelegate, @unchecked Sendable {
    private let peerId: String
    private let lock = NSLock()
    private weak var _model: VoiceModel?

    init(model: VoiceModel, peerId: String) {
        self.peerId = peerId
        self._model = model
    }

    func detach() {
        lock.withLock { _model = nil }
    }

    private func main(_ body: @escaping @MainActor (VoiceModel, String) -> Void) {
        let id = peerId
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let model = self?.lock.withLock({ self?._model }) else { return }
                body(model, id)
            }
        }
    }

    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {
        main { model, id in model.negotiationNeeded(peerId: id) }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        let init_ = SignalPayload.Candidate(
            candidate: candidate.sdp,
            sdpMid: candidate.sdpMid,
            sdpMLineIndex: Int(candidate.sdpMLineIndex),
            usernameFragment: Self.ufrag(of: candidate.sdp)
        )
        main { model, id in model.localCandidate(init_, peerId: id) }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCPeerConnectionState) {
        main { model, id in model.connectionChanged(newState, peerId: id) }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams mediaStreams: [RTCMediaStream]) {
        let receiver = Unchecked(value: rtpReceiver)
        let streamId = mediaStreams.first?.streamId ?? ""
        main { model, id in model.receiverAdded(receiver.value, streamId: streamId, peerId: id) }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove rtpReceiver: RTCRtpReceiver) {
        let receiverId = rtpReceiver.receiverId
        main { model, id in model.receiverRemoved(receiverId, peerId: id) }
    }

    // Obrigatórios no protocolo, sem uso aqui (plano unificado).
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}

    /// O `ufrag` de um candidato, que o navegador manda como `usernameFragment`.
    static func ufrag(of candidate: String) -> String? {
        let parts = candidate.split(separator: " ")
        guard let index = parts.firstIndex(of: "ufrag"), index + 1 < parts.count else { return nil }
        return String(parts[index + 1])
    }
}
