import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Conexão com `/api/realtime`, como `apps/desktop/src/lib/realtime.ts`:
/// - autentica no primeiro frame (o token nunca vai na URL);
/// - guarda o `resume` do `ready` para manter o mesmo id depois de um deploy;
/// - manda `ping` a cada 5 s e reconecta se nada chegar em 45 s;
/// - reconecta em até 1 s quando o servidor fecha com 1012 (deploy) e com
///   espera crescente (até 10 s) nos outros casos;
/// - para de vez em `session.expired`.
public actor RealtimeClient {
    public nonisolated let events: AsyncStream<RealtimeEvent>
    /// `true` depois do `ready`, `false` quando a conexão cai.
    public nonisolated let connection: AsyncStream<Bool>

    private let url: URL
    private let session: URLSession
    private let eventSink: AsyncStream<RealtimeEvent>.Continuation
    private let connectionSink: AsyncStream<Bool>.Continuation

    private var token: String?
    private var resume: RealtimeCommand.ResumeToken?
    private var socket: URLSessionWebSocketTask?
    private var loop: Task<Void, Never>?
    private var watchedServer: String?
    private var connected = false
    private var lastFrame = Date()

    public init(url: URL) {
        self.url = url
        self.session = URLSession(configuration: .default)
        (events, eventSink) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(500))
        (connection, connectionSink) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    public func start(token: String) {
        guard loop == nil || self.token != token else { return }
        stop()
        self.token = token
        loop = Task { await self.run() }
    }

    public func stop() {
        loop?.cancel()
        loop = nil
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        token = nil
        resume = nil
        setConnected(false)
    }

    /// Assina o servidor na tela; reenviado depois de cada reconexão.
    public func watch(serverId: String?) {
        watchedServer = serverId
        if connected { send(.watchServer(serverId)) }
    }

    public func send(_ command: RealtimeCommand) {
        guard let socket, let text = try? command.encoded() else { return }
        socket.send(.string(text)) { _ in }
    }

    // MARK: - Ciclo da conexão

    private func run() async {
        var attempt = 0
        while !Task.isCancelled, let token {
            let closeCode = await connectOnce(token: token)
            setConnected(false)
            if Task.isCancelled || self.token == nil { return }
            // Chegou a ficar pronta: a espera recomeça do mínimo.
            if connectedOnce { attempt = 0; connectedOnce = false }
            if closeCode == 1012 {
                attempt = 0
                try? await Task.sleep(for: .milliseconds(Int.random(in: 0...1000)))
            } else {
                let delay = min(10_000, 500 * (1 << min(attempt, 5)))
                attempt += 1
                try? await Task.sleep(for: .milliseconds(delay))
            }
        }
    }

    private var connectedOnce = false

    /// Abre um socket e lê até ele cair. Devolve o código de fechamento.
    private func connectOnce(token: String) async -> Int? {
        let socket = session.webSocketTask(with: url)
        self.socket = socket
        lastFrame = Date()
        socket.resume()
        send(.authenticate(token: token, resume: resume))

        let keepalive = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, await self.tick(socket) else { return }
            }
        }
        defer { keepalive.cancel() }

        while !Task.isCancelled {
            let message: URLSessionWebSocketTask.Message
            do {
                message = try await socket.receive()
            } catch {
                break
            }
            lastFrame = Date()
            let data: Data
            switch message {
            case .string(let text): data = Data(text.utf8)
            case .data(let bytes): data = bytes
            @unknown default: continue
            }
            guard let event = try? RealtimeEvent.decode(data) else { continue }
            handle(event)
            if case .sessionExpired = event {
                socket.cancel(with: .normalClosure, reason: nil)
                self.token = nil
                break
            }
        }
        if self.socket === socket { self.socket = nil }
        let code = socket.closeCode.rawValue
        socket.cancel(with: .goingAway, reason: nil)
        return code
    }

    /// Ping da aplicação e cão de guarda. `false` encerra o laço.
    private func tick(_ socket: URLSessionWebSocketTask) -> Bool {
        guard self.socket === socket else { return false }
        if Date().timeIntervalSince(lastFrame) > 45 {
            socket.cancel(with: .goingAway, reason: nil)
            return false
        }
        if connected { send(.ping) }
        return true
    }

    private func handle(_ event: RealtimeEvent) {
        if case let .ready(peerId, proof) = event {
            resume = .init(peerId: peerId, proof: proof)
            connectedOnce = true
            setConnected(true)
            send(.watchServer(watchedServer))
        }
        eventSink.yield(event)
    }

    private func setConnected(_ value: Bool) {
        guard connected != value else { return }
        connected = value
        connectionSink.yield(value)
    }
}
