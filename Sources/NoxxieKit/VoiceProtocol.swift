import Foundation

/// Regras da chamada que precisam bater com os outros apps: o desktop
/// (`apps/desktop/src/lib/voice.ts`) e o motor nativo do Linux
/// (`packages/call-engine/src/peer.rs`).
public enum VoiceProtocol {
    /// Depois de uma queda do realtime, quanto tempo a chamada espera para
    /// voltar com o mesmo id (`RESUME_WINDOW_MS`).
    public static let resumeWindow: TimeInterval = 10
    /// Prazo para uma conexão com alguém voltar depois de cair.
    public static let peerRestoreTimeout: TimeInterval = 20
    /// Prazo para todas as conexões ficarem prontas.
    public static let connectTimeout: TimeInterval = 30

    /// Quem tem o id menor faz a primeira oferta; o outro espera.
    public static func makesInitialOffer(me: String, peer: String) -> Bool { me < peer }

    /// Numa colisão de ofertas, quem tem o id maior cede (perfect negotiation).
    public static func isPolite(me: String, peer: String) -> Bool { me > peer }

    /// O que um stream de vídeo é: o desktop dá o nome na sinalização; o motor
    /// nativo usa ids fixos; clientes antigos só mandavam a tela.
    public static func videoSource(streamId: String, named: [String: VideoSource]) -> VideoSource {
        named[streamId] ?? (streamId.contains("camera") ? .camera : .screen)
    }

    /// Se um áudio recebido é o da tela (vem no stream da tela) e não a voz.
    public static func isScreenAudio(streamId: String, named: [String: VideoSource]) -> Bool {
        named[streamId] == .screen || streamId == "disc-call-screen"
    }

    /// Pede Opus estéreo, para o áudio da tela (`opusStereo` em screenAudio.ts).
    public static func opusStereo(_ sdp: String) -> String {
        // Em Swift, "\r\n" é um caractere só: divide pelo separador que a SDP usa.
        let separator = sdp.contains("\r\n") ? "\r\n" : "\n"
        let lines = sdp.components(separatedBy: separator)
        var opus = Set<String>()
        for line in lines where line.hasPrefix("a=rtpmap:") {
            let parts = line.dropFirst("a=rtpmap:".count).split(separator: " ", maxSplits: 1)
            if parts.count == 2, parts[1].lowercased() == "opus/48000/2" { opus.insert(String(parts[0])) }
        }
        guard !opus.isEmpty else { return sdp }
        return lines.map { line -> String in
            guard line.hasPrefix("a=fmtp:") else { return line }
            let rest = line.dropFirst("a=fmtp:".count)
            guard let space = rest.firstIndex(of: " "), opus.contains(String(rest[..<space])) else { return line }
            let parameters = rest[rest.index(after: space)...].split(separator: ";").map(String.init)
            let extra = ["stereo=1", "sprop-stereo=1"].filter { !parameters.contains($0) }
            return extra.isEmpty ? line : line + ";" + extra.joined(separator: ";")
        }.joined(separator: separator)
    }

    /// Um candidato guardado de uma oferta desfeita pode ser de outra geração
    /// do ICE: só vale se a descrição aceita usar o mesmo `ice-ufrag`.
    public static func candidate(_ candidate: SignalPayload.Candidate, matches sdp: String?) -> Bool {
        guard let fragment = candidate.usernameFragment, !fragment.isEmpty else { return true }
        return sdp?.contains("a=ice-ufrag:\(fragment)\r\n") ?? false
    }
}
