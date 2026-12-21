import Foundation
import Network
import NoxxieKit

/// Servidor HTTP mínimo em `http://127.0.0.1:<porta>` que recebe o último
/// redirect do login, como o `tauri-plugin-oauth` faz no desktop.
///
/// A API só aceita esse tipo de redirect (plataforma `desktop`): não há
/// esquema de URL próprio do iOS. Enquanto a folha do
/// `ASWebAuthenticationSession` está aberta o app continua em primeiro plano,
/// então o listener recebe o pedido do navegador.
@MainActor
final class LoopbackServer {
    enum Failure: Error { case couldNotListen }

    private var listener: NWListener?
    private var waiting: CheckedContinuation<URL, Error>?
    private var received: Result<URL, Error>?
    private(set) var port: UInt16 = 0

    /// Abre o listener só na interface de loopback (sem pedir a permissão de
    /// rede local) e devolve a porta escolhida pelo sistema.
    func start() async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener

        return try await withCheckedThrowingContinuation { (ready: CheckedContinuation<UInt16, Error>) in
            starting = ready
            listener.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated { self?.listenerChanged(state) }
            }
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.accept(connection) }
            }
            listener.start(queue: .main)
        }
    }

    private var starting: CheckedContinuation<UInt16, Error>?

    private func listenerChanged(_ state: NWListener.State) {
        switch state {
        case .ready:
            port = listener?.port?.rawValue ?? 0
            starting?.resume(returning: port)
            starting = nil
        case .failed, .cancelled:
            starting?.resume(throwing: Failure.couldNotListen)
            starting = nil
        default:
            break
        }
    }

    /// Espera o navegador voltar com `?code=` (Google) ou `?ticket=` (Discord).
    func redirect() async throws -> URL {
        if let received { return try received.get() }
        return try await withCheckedThrowingContinuation { waiting = $0 }
    }

    /// Encerra a espera com `error` (folha fechada, tempo esgotado).
    func fail(_ error: Error) { finish(.failure(error)) }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func finish(_ result: Result<URL, Error>) {
        guard received == nil else { return }
        received = result
        waiting?.resume(with: result)
        waiting = nil
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: .main)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, _, _ in
            MainActor.assumeIsolated {
                guard let self else { connection.cancel(); return }
                let text = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
                let url = LoopbackRequest.callbackURL(fromRequest: text, port: self.port)
                // Só o redirect com parâmetros conta; ignora /favicon.ico etc.
                let isCallback = url.map { $0.path.isEmpty || $0.path == "/" } == true
                    && url.map { !LoopbackRequest.query($0).isEmpty } == true
                let page = isCallback ? Self.donePage : ""
                let status = isCallback ? "200 OK" : "404 Not Found"
                let response = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nConnection: close\r\n\r\n\(page)"
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
                if isCallback, let url { self.finish(.success(url)) }
            }
        }
    }

    private static let donePage = """
    <!doctype html><html lang="pt-BR"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
    <title>noxxie</title><body style="font-family:system-ui;display:grid;place-items:center;height:100vh;margin:0;background:#1b1b1b;color:#fff">
    <p>Pronto! Pode voltar ao noxxie.</p></body>
    """
}
