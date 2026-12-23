import Foundation

final class WebSocketClient {
    private let task: URLSessionWebSocketTask
    private let session: URLSession
    private var closed = false
    var onText: ((String) -> Void)?
    var onBinary: ((Data) -> Void)?
    var onClosed: ((String?) -> Void)?

    init(url: URL, protocolToken: String) {
        var request = URLRequest(url: url)
        request.setValue(protocolToken, forHTTPHeaderField: "Sec-WebSocket-Protocol")
        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config)
        task = session.webSocketTask(with: request)
    }

    func connect() {
        task.resume()
        receiveLoop()
    }

    private func receiveLoop() {
        task.receive { [weak self] result in
            guard let self, !self.closed else { return }
            switch result {
            case .success(let message):
                switch message {
                case .string(let text):
                    DispatchQueue.main.async { self.onText?(text) }
                case .data(let data):
                    DispatchQueue.main.async {
                        if let onBinary = self.onBinary {
                            onBinary(data)
                        } else {
                            self.onText?(String(data: data, encoding: .utf8) ?? "")
                        }
                    }
                @unknown default:
                    break
                }
                self.receiveLoop()
            case .failure(let error):
                self.closed = true
                DispatchQueue.main.async { self.onClosed?(error.localizedDescription) }
            }
        }
    }

    func sendJSON(_ object: [String: Any]) {
        guard !closed, let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return }
        task.send(.string(text)) { _ in }
    }

    func sendBinary(_ data: Data) {
        guard !closed, !data.isEmpty else { return }
        task.send(.data(data)) { _ in }
    }

    func close() {
        guard !closed else { return }
        closed = true
        task.cancel(with: .normalClosure, reason: nil)
    }

    deinit {
        if !closed { task.cancel(with: .goingAway, reason: nil) }
        session.invalidateAndCancel()
    }
}
