import Foundation
import Network

/// Tiny HTTP server on Network.framework serving the hub protocol. One request per connection.
public final class HubServer: @unchecked Sendable {
    public let port: UInt16
    public let exposeOnNetwork: Bool
    /// A connection that hasn't been answered and closed by then is dropped, so stalled or half-open clients can't pile up.
    public let connectionTimeout: TimeInterval
    /// Connections kept open at once that haven't presented the token. One more drops the oldest from the host that holds the most,
    /// so strangers can't push out a paired device. Connections with the token don't count and are never dropped for room.
    public let maxPendingConnections: Int
    private let router: HubRouter
    /// Connections that haven't presented the token, oldest first. Only touched on `queue`.
    private var pending: [NWConnection] = []
    private static let maxHeadBytes = 64 * 1024
    private static let maxBodyBytes = 4 * 1024 * 1024
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "app.lishuyu.quotapulse.hub")
    private let lock = NSLock()
    private var _state: String = "stopped"
    public var state: String { lock.withLock { _state } }

    public init(port: UInt16, exposeOnNetwork: Bool, router: HubRouter, connectionTimeout: TimeInterval = 30, maxPendingConnections: Int = 32) {
        self.port = port
        self.exposeOnNetwork = exposeOnNetwork
        self.connectionTimeout = connectionTimeout
        self.maxPendingConnections = maxPendingConnections
        self.router = router
    }

    public func start() throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        if !exposeOnNetwork {
            params.requiredInterfaceType = .loopback
        }
        let listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: port)!)
        listener.stateUpdateHandler = { [weak self] st in
            guard let self else { return }
            let text: String = switch st {
            case .ready: "listening on :\(self.port)\(self.exposeOnNetwork ? "" : " (loopback)")"
            case let .failed(e): "failed: \(e.localizedDescription)"
            case .cancelled: "stopped"
            case .waiting(let e): "waiting: \(e.localizedDescription)"
            default: "starting"
            }
            self.lock.withLock { self._state = text }
            QPLog.hub.notice("hub \(text, privacy: .public)")
        }
        listener.newConnectionHandler = { [weak self] conn in self?.handle(conn) }
        listener.start(queue: queue)
        self.listener = listener
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        lock.withLock { _state = "stopped" }
    }

    private func handle(_ conn: NWConnection) {
        pending.append(conn)
        conn.stateUpdateHandler = { [weak self, weak conn] st in
            switch st {
            case .cancelled: self?.pending.removeAll { $0 === conn }
            case .failed: conn?.cancel()
            default: break
            }
        }
        if pending.count > maxPendingConnections { dropOnePending() }
        conn.start(queue: queue)
        queue.asyncAfter(deadline: .now() + connectionTimeout) { [weak conn] in
            guard let conn, conn.state != .cancelled else { return }
            QPLog.hub.notice("hub connection timed out")
            conn.cancel()
        }
        var buffer = Data()
        var head: HTTPParser.Head?
        func respond(to req: HubRouter.Request) {
            Task {
                let resp = await self.router.handle(req)
                QPLog.hub.debug("\(req.method, privacy: .public) \(req.path, privacy: .public) → \(resp.status)")
                conn.send(content: HTTPParser.serialize(resp), completion: .contentProcessed { _ in conn.cancel() })
            }
        }
        func readMore() {
            conn.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
                guard let self else { return }
                if let data { buffer.append(data) }
                if head == nil, let parsed = HTTPParser.parseHead(buffer) {
                    // Without the token the answer is already known: don't wait for a body.
                    guard self.router.isAuthorized(parsed.request) else { respond(to: parsed.request); return }
                    head = parsed
                    self.pending.removeAll { $0 === conn }
                }
                if buffer.count > Self.maxHeadBytes + (head == nil ? 0 : Self.maxBodyBytes) { conn.cancel(); return }
                if let req = head?.request(body: buffer) {
                    respond(to: req)
                } else if isComplete || error != nil {
                    conn.cancel()
                } else {
                    readMore()
                }
            }
        }
        readMore()
    }

    private func dropOnePending() {
        func host(_ c: NWConnection) -> String {
            if case let .hostPort(host, _) = c.endpoint { "\(host)" } else { "?" }
        }
        let counts = pending.reduce(into: [String: Int]()) { $0[host($1), default: 0] += 1 }
        let most = counts.values.max() ?? 0
        guard let i = pending.firstIndex(where: { counts[host($0)] == most }) else { return }
        QPLog.hub.notice("hub has \(self.maxPendingConnections) connections without the token; dropping the oldest from the busiest host")
        pending.remove(at: i).cancel()
    }

    /// Best-effort list of IPv4 addresses for the pairing UI (Tailscale 100.x first).
    public static func localIPv4Addresses() -> [String] {
        var addrs: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(ptr.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0, let sa = ptr.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let bytes = host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                addrs.append(String(decoding: bytes, as: UTF8.self))
            }
        }
        return addrs.sorted { a, b in
            let ta = a.hasPrefix("100."), tb = b.hasPrefix("100.")
            if ta != tb { return ta }
            return a < b
        }
    }
}
