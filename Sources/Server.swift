import Foundation
import Network

/// One hook call from Claude Code. The connection stays open until `respond` is called,
/// so blocking hooks (questions, permissions) wait for you to answer on the pet.
final class HookRequest {
    let event: String
    let body: [String: Any]
    let app: String?
    var hostSession: String?   // the Claude desktop app's own id for this chat (local_…)
    private let conn: NWConnection
    private(set) var finished = false
    var onClientGone: (() -> Void)?

    init(event: String, body: [String: Any], app: String?, conn: NWConnection) {
        self.event = event
        self.body = body
        self.app = app
        self.conn = conn
    }

    /// `nil` means "no opinion": Claude Code carries on exactly as if Pip weren't there.
    func respond(_ json: [String: Any]?) {
        guard !finished else { return }
        finished = true
        var payload = Data()
        if let json, let d = try? JSONSerialization.data(withJSONObject: json) { payload = d }
        let head = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(payload.count)\r\nConnection: close\r\n\r\n"
        let conn = self.conn
        conn.send(content: Data(head.utf8) + payload, completion: .contentProcessed { _ in conn.cancel() })
    }

    func clientGone() {
        guard !finished else { return }
        finished = true
        conn.cancel()
        onClientGone?()
    }
}

/// Tiny HTTP server on 127.0.0.1 only. Everything runs on the main queue.
final class HookServer {
    let port: UInt16
    private var listener: NWListener?
    var onRequest: ((HookRequest) -> Void)?
    var onFailure: ((Error) -> Void)?

    init(port: UInt16) { self.port = port }

    func start() throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        let l = try NWListener(using: params)
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        l.stateUpdateHandler = { [weak self] state in
            if case .failed(let err) = state { self?.onFailure?(err) }
        }
        l.start(queue: .main)
        listener = l
    }

    private final class ConnState { var buffer = Data() }

    private func accept(_ c: NWConnection) {
        c.start(queue: .main)
        let st = ConnState()
        func readMore() {
            c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
                guard let self else { return }
                if let data { st.buffer.append(data) }
                if let req = self.parse(st.buffer, c) {
                    self.watchForClose(c, req)
                    self.onRequest?(req)
                    return
                }
                if isComplete || error != nil || st.buffer.count > 8 << 20 { c.cancel(); return }
                readMore()
            }
        }
        readMore()
    }

    /// If the hook process goes away (timeout, Esc in the terminal), drop the pending card.
    private func watchForClose(_ c: NWConnection, _ req: HookRequest) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] _, _, isComplete, error in
            if req.finished { return }
            if isComplete || error != nil { req.clientGone() } else { self?.watchForClose(c, req) }
        }
    }

    private func parse(_ buf: Data, _ c: NWConnection) -> HookRequest? {
        guard let sep = buf.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: buf[buf.startIndex..<sep.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ")
        var headers: [String: String] = [:]
        for line in lines {
            guard let i = line.firstIndex(of: ":") else { continue }
            headers[line[..<i].lowercased()] = line[line.index(after: i)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = sep.upperBound
        guard buf.count - (bodyStart - buf.startIndex) >= length else { return nil }
        let bodyData = buf[bodyStart..<(bodyStart + length)]
        let path = requestLine.count > 1 ? String(requestLine[1]) : "/"
        let event = path.hasPrefix("/hook/") ? String(path.dropFirst(6)) : path
        let body = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any] ?? [:]
        let app = headers["x-pip-app"].flatMap { $0.isEmpty ? nil : $0 }
        let req = HookRequest(event: event, body: body, app: app, conn: c)
        req.hostSession = headers["x-pip-host-session"].flatMap { $0.isEmpty ? nil : $0 }
        return req
    }
}
