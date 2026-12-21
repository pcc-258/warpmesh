import Foundation

extension APIClient {
    func openWebSocket(device: String, kind: String, path: String, query: [String: String] = [:]) async throws -> WebSocketClient {
        let ticket = try await wsTicket(device: device, kind: kind)
        guard var comps = URLComponents(string: baseURL) else {
            throw APIError(message: "服务器地址无效", status: 0)
        }
        comps.scheme = (comps.scheme == "https") ? "wss" : "ws"
        comps.path = path
        var items = [URLQueryItem(name: "device", value: device)]
        for (k, v) in query { items.append(URLQueryItem(name: k, value: v)) }
        comps.queryItems = items
        guard let url = comps.url else {
            throw APIError(message: "无法构造 WebSocket 地址", status: 0)
        }
        return WebSocketClient(url: url, protocolToken: ticket.protocolName)
    }
}
