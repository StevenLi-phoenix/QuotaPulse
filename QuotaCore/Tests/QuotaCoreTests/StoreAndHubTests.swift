import Foundation
import Network
import os
import Testing
@testable import QuotaCore

@Suite struct StoreTests {
    let now = Date(timeIntervalSince1970: 1_760_600_000)

    func tempDir() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("qp-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    @Test func sampleStoreRoundTripAndPrune() async throws {
        let url = tempDir().appendingPathComponent("samples.json")
        let store = SampleStore(url: url, retentionDays: 1)
        await store.append([
            Sample(provider: .claude, window: "a", at: now.addingTimeInterval(-2 * 86400), value: 1),
            Sample(provider: .claude, window: "a", at: now, value: 2),
        ], now: now)
        try await store.flush()
        let reloaded = SampleStore(url: url)
        let all = await reloaded.all()
        #expect(all.count == 1)
        #expect(all.first?.value == 2)
    }

    @Test func settingsDefaultsAndPersistence() {
        let url = tempDir().appendingPathComponent("settings.json")
        let store = SettingsStore(url: url)
        var s = store.load()
        #expect(s.isEnabled(ClaudeProvider().descriptor), "Claude starts on")
        #expect(!s.isEnabled(DeepSeekProvider().descriptor), "API-key providers start off")
        #expect(s.pollInterval == 300)
        s.providers[.deepseek] = ProviderSettings(enabled: true, options: ["x": "y"])
        store.save(s)
        #expect(store.load() == s)
    }

    @Test func backoffGate() {
        var g = BackoffGate(base: 300, cap: 1800)
        #expect(!g.isBlocked(.claude, now: now))
        g.recordRateLimit(.claude, retryAfter: nil, now: now)
        #expect(g.isBlocked(.claude, now: now.addingTimeInterval(299)))
        #expect(!g.isBlocked(.claude, now: now.addingTimeInterval(301)))
        g.recordRateLimit(.claude, retryAfter: nil, now: now)
        #expect(g.blockedUntil[.claude] == now.addingTimeInterval(600))
        for _ in 0..<10 { g.recordRateLimit(.claude, retryAfter: nil, now: now) }
        #expect(g.blockedUntil[.claude] == now.addingTimeInterval(1800))
        g.recordRateLimit(.codex, retryAfter: now.addingTimeInterval(5000), now: now)
        #expect(g.blockedUntil[.codex] == now.addingTimeInterval(5000))
        g.recordSuccess(.claude)
        #expect(!g.isBlocked(.claude, now: now))
    }

    @Test func engineRefreshRecordsSamplesAndForecasts() async throws {
        struct StaticProvider: UsageProvider {
            let id: ProviderID
            var descriptor: ProviderDescriptor { ProviderDescriptor(id: id, defaultEnabled: true) }
            let util: Double
            func fetch(_ context: FetchContext) async throws -> ProviderSnapshot {
                ProviderSnapshot(id: id, fetchedAt: context.now, windows: [UsageWindow(id: "w", title: "W", utilization: util, resetsAt: context.now.addingTimeInterval(3600), duration: 5 * 3600)])
            }
        }
        struct Failing: UsageProvider {
            let descriptor = ProviderDescriptor(id: .codex, defaultEnabled: true)
            func fetch(_ context: FetchContext) async throws -> ProviderSnapshot { throw ProviderError.rateLimited(retryAfter: nil) }
        }
        let loc = DataLocation(root: tempDir())
        let engine = QuotaEngine(location: loc, providers: [StaticProvider(id: .claude, util: 10), Failing()], secrets: InMemorySecretStore(), transport: StubTransport(status: 500, json: ""), hubName: "test")
        let s1 = await engine.refresh(reason: "t1", now: now)
        #expect(s1.provider(.claude)?.status == .ok)
        #expect(s1.provider(.codex)?.status == .rateLimited(retryAfter: nil))
        #expect(s1.provider(.claude)?.forecasts["w"]?.confidence == .insufficient)
        // second refresh 20 minutes later: codex still blocked (kept previous), claude gets a forecast
        let s2 = await engine.refresh(reason: "t2", now: now.addingTimeInterval(20 * 60))
        #expect(s2.provider(.codex)?.status == .rateLimited(retryAfter: nil))
        #expect(s2.provider(.claude)?.forecasts["w"]?.confidence != .insufficient)
        #expect(await engine.sampleCount() == 2)
        // persisted snapshot readable by a fresh store (what the widget does)
        let onDisk = SnapshotStore(url: loc.snapshotURL).load()
        #expect(onDisk?.provider(.claude)?.windows.first?.utilization == 10)
        let hist = await engine.history(provider: .claude, hours: 24, now: now.addingTimeInterval(20 * 60))
        #expect(hist.count == 2)
    }

    @Test func aReusedReadingIsSampledOnceAtTheTimeItWasTaken() async throws {
        // What a gateway reading looks like to the engine: the same reading, taken 5 minutes before the first poll, on every poll.
        struct Reused: UsageProvider {
            let descriptor = ProviderDescriptor(id: .claude, defaultEnabled: true)
            let takenAt: Date
            func fetch(_ context: FetchContext) async throws -> ProviderSnapshot {
                ProviderSnapshot(id: .claude, fetchedAt: takenAt, windows: [UsageWindow(id: "w", title: "W", utilization: 30, resetsAt: takenAt.addingTimeInterval(3600), duration: 5 * 3600)])
            }
        }
        let takenAt = now.addingTimeInterval(-300)
        let engine = QuotaEngine(location: DataLocation(root: tempDir()), providers: [Reused(takenAt: takenAt)], secrets: InMemorySecretStore(), transport: StubTransport(status: 500, json: ""), hubName: "test")
        for minute in 0..<3 { _ = await engine.refresh(reason: "poll", now: now.addingTimeInterval(Double(minute) * 60)) }
        #expect(await engine.sampleCount() == 1)
        let hist = await engine.history(provider: .claude, hours: 24, now: now.addingTimeInterval(120))
        #expect(hist.map(\.at) == [takenAt])
    }

    @Test func aReusedReadingIsNotSampledAgainAfterALocalReadOrAFailure() async throws {
        // The gateway drops out for a poll, so the Mac reads for itself (or fails), then the same gateway reading is served again.
        struct Script: UsageProvider {
            let descriptor = ProviderDescriptor(id: .claude, defaultEnabled: true)
            let takenAt: Date
            func fetch(_ ctx: FetchContext) async throws -> ProviderSnapshot {
                let minute = Int(ctx.now.timeIntervalSince(takenAt) / 60)
                if minute == 15 { throw ProviderError.unauthorized("no") }
                let at = minute == 10 ? ctx.now : takenAt
                return ProviderSnapshot(id: .claude, fetchedAt: at, windows: [UsageWindow(id: "w", title: "W", utilization: minute == 10 ? 32 : 30, resetsAt: takenAt.addingTimeInterval(3600), duration: 5 * 3600)])
            }
        }
        let engine = QuotaEngine(location: DataLocation(root: tempDir()), providers: [Script(takenAt: now)], secrets: InMemorySecretStore(), transport: StubTransport(status: 500, json: ""), hubName: "test")
        for minute in [5, 10, 14, 15, 20] { _ = await engine.refresh(reason: "poll", now: now.addingTimeInterval(Double(minute) * 60)) }
        let hist = await engine.history(provider: .claude, hours: 24, now: now.addingTimeInterval(20 * 60))
        #expect(hist.map(\.at) == [now, now.addingTimeInterval(600)])
        #expect(hist.map(\.value) == [30, 32])
    }
}

@Suite struct HubTests {
    let now = Date(timeIntervalSince1970: 1_760_600_000)

    func router(token: String = "secret") -> HubRouter {
        let snap = QuotaSnapshot(generatedAt: now, hubName: "mini", providers: [ProviderSnapshot(id: .claude, fetchedAt: now, windows: [UsageWindow(id: "w", title: "W", utilization: 33, resetsAt: nil, duration: nil)])])
        return HubRouter(token: token, hubName: "mini", snapshot: { snap }, history: { p, h in
            [Sample(provider: p, window: "w", at: self.now, value: h)]
        })
    }

    @Test func authAndRoutes() async throws {
        let r = router()
        let noAuth = await r.handle(.init(method: "GET", path: "/v1/snapshot", query: [:], headers: [:]))
        #expect(noAuth.status == 401)
        let wrong = await r.handle(.init(method: "GET", path: "/v1/snapshot", query: [:], headers: ["Authorization": "Bearer nope"]))
        #expect(wrong.status == 401)
        let ok = await r.handle(.init(method: "GET", path: "/v1/snapshot", query: [:], headers: ["authorization": "Bearer secret"]))
        #expect(ok.status == 200)
        let snap = try JSON.decoder.decode(QuotaSnapshot.self, from: ok.body)
        #expect(snap.provider(.claude)?.windows.first?.utilization == 33)
        let health = await r.handle(.init(method: "GET", path: "/v1/health", query: ["token": "secret"], headers: [:]))
        #expect(health.status == 200)
        #expect(try JSON.decoder.decode(HubProtocol.Health.self, from: health.body).hubName == "mini")
        let hist = await r.handle(.init(method: "GET", path: "/v1/history", query: ["provider": "claude", "hours": "6"], headers: ["Authorization": "Bearer secret"]))
        #expect(try JSON.decoder.decode(HubProtocol.History.self, from: hist.body).samples.first?.value == 6)
        let bad = await r.handle(.init(method: "GET", path: "/v1/history", query: [:], headers: ["Authorization": "Bearer secret"]))
        #expect(bad.status == 400)
        #expect((await r.handle(.init(method: "POST", path: "/v1/snapshot", query: [:], headers: [:]))).status == 405)
        #expect((await r.handle(.init(method: "GET", path: "/nope", query: [:], headers: ["Authorization": "Bearer secret"]))).status == 404)
    }

    @Test func httpParserAndSerializer() {
        let raw = Data("GET /v1/history?provider=codex&hours=12 HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer abc\r\n\r\n".utf8)
        let req = HTTPParser.parse(raw)
        #expect(req?.method == "GET")
        #expect(req?.path == "/v1/history")
        #expect(req?.query["provider"] == "codex")
        #expect(req?.headers["Authorization"] == "Bearer abc")
        #expect(HTTPParser.parse(Data("GET / HTTP/1.1\r\nHost".utf8)) == nil)
        let out = String(decoding: HTTPParser.serialize(.init(status: 200, body: Data("{}".utf8))), as: UTF8.self)
        #expect(out.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(out.contains("Content-Length: 2\r\n"))
        #expect(out.hasSuffix("\r\n\r\n{}"))
    }

    @Test func pairingURLRoundTrip() {
        let p = HubPairing(baseURL: URL(string: "http://100.64.1.2:48422")!, token: "tok en", hubName: "Stevens-Mini")
        let back = HubPairing.parse(p.pairingURL)
        #expect(back == p)
        #expect(HubPairing.parse(URL(string: "https://example.com")!) == nil)
        #expect(HubPairing.randomToken().count == 32)
    }

    @Test func pairingLinkRefusesAnAddressThatReadsLikeAnotherHost() {
        func parse(_ base: String) -> HubPairing? {
            var c = URLComponents(string: "quotapulse://pair")!
            c.queryItems = [.init(name: "url", value: base), .init(name: "token", value: "t")]
            return HubPairing.parse(c.url!)
        }
        #expect(parse("http://100.64.1.2:48422")?.hubName == "100.64.1.2")
        #expect(parse("https://gateway.example/llm/hub") != nil)
        for bad in ["http://100.64.1.2:48422@other.example", "http://my-mac.local@other.example/", "http://", "file:///etc", "my-mac.local"] {
            #expect(parse(bad) == nil, "\(bad)")
        }
    }

    @Test func serverEndToEnd() async throws {
        let port = UInt16.random(in: 20000...40000)
        let server = HubServer(port: port, exposeOnNetwork: false, router: router())
        try server.start()
        try await Task.sleep(for: .milliseconds(300))
        let client = HubClient(pairing: HubPairing(baseURL: URL(string: "http://127.0.0.1:\(port)")!, token: "secret", hubName: "mini"))
        let h = try await client.health()
        #expect(h.ok && h.hubName == "mini")
        let s = try await client.snapshot()
        #expect(s.provider(.claude)?.windows.first?.utilization == 33)
        let bad = HubClient(pairing: HubPairing(baseURL: URL(string: "http://127.0.0.1:\(port)")!, token: "x", hubName: "mini"))
        await #expect(throws: HubClient.ClientError.self) { try await bad.snapshot() }
        server.stop()
    }

    @Test func aStalledConnectionIsDropped() async throws {
        let port = UInt16.random(in: 20000...40000)
        let server = HubServer(port: port, exposeOnNetwork: false, router: router(), connectionTimeout: 0.5)
        try server.start()
        defer { server.stop() }
        try await Task.sleep(for: .milliseconds(300))
        // Half a request line and then silence: the server must close the connection on its own.
        let conn = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        let q = DispatchQueue(label: "test.stalled")
        conn.start(queue: q)
        conn.send(content: Data("GET /v1/health HT".utf8), completion: .idempotent)
        let closed: Bool = await withCheckedContinuation { cont in
            let once = OSAllocatedUnfairLock(initialState: false)
            func finish(_ v: Bool) { if once.withLock({ let was = $0; $0 = true; return !was }) { cont.resume(returning: v) } }
            conn.receive(minimumIncompleteLength: 1, maximumLength: 1024) { _, _, isComplete, error in finish(isComplete || error != nil) }
            q.asyncAfter(deadline: .now() + 5) { finish(false) }
        }
        conn.cancel()
        #expect(closed)
    }

    /// A raw client connection that records what the hub answered and whether it closed the connection.
    final class RawClient: Sendable {
        let conn: NWConnection
        private let state = OSAllocatedUnfairLock(initialState: (reply: Data(), closed: false))
        var closed: Bool { state.withLock { $0.closed } }
        var reply: String { String(decoding: state.withLock { $0.reply }, as: UTF8.self) }

        init(host: NWEndpoint.Host = "127.0.0.1", port: UInt16, send text: String) {
            conn = NWConnection(host: host, port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            conn.start(queue: DispatchQueue(label: "test.raw"))
            send(text)
            receive()
        }
        func send(_ text: String) { conn.send(content: Data(text.utf8), completion: .idempotent) }
        private func receive() {
            conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
                guard let self else { return }
                let done = isComplete || error != nil
                self.state.withLock { if let data { $0.reply.append(data) }; if done { $0.closed = true } }
                if !done { self.receive() }
            }
        }
        func wait(_ condition: (RawClient) -> Bool) async throws -> Bool {
            for _ in 0..<100 { if condition(self) { return true }; try await Task.sleep(for: .milliseconds(20)) }
            return condition(self)
        }
    }

    static let half = "GET /v1/health HT"
    /// Below the system's ephemeral range (49152 and up), where another connection may already hold the port.
    static func port() -> UInt16 { .random(in: 20000...40000) }

    @Test func theOldestPendingConnectionIsDroppedPastTheCap() async throws {
        let port = Self.port()
        let server = HubServer(port: port, exposeOnNetwork: false, router: router(), maxPendingConnections: 2)
        try server.start()
        defer { server.stop() }
        try await Task.sleep(for: .milliseconds(300))
        var stalled: [RawClient] = []
        for _ in 0..<3 {
            stalled.append(RawClient(port: port, send: Self.half))
            try await Task.sleep(for: .milliseconds(200)) // the server must see them in this order
        }
        #expect(stalled.map(\.closed) == [true, false, false])
        // A full hub still answers a real client, and finished connections free their place.
        let client = HubClient(pairing: HubPairing(baseURL: URL(string: "http://127.0.0.1:\(port)")!, token: "secret", hubName: "mini"))
        for _ in 0..<5 { #expect(try await client.health().ok) }
        #expect(stalled.map(\.closed) == [true, true, false], "the last stalled connection fits beside one real client")
        stalled.forEach { $0.conn.cancel() }
    }

    @Test func aFloodDoesNotDropAConnectionThatPresentedTheToken() async throws {
        let port = Self.port()
        let server = HubServer(port: port, exposeOnNetwork: false, router: router(), maxPendingConnections: 4)
        try server.start()
        defer { server.stop() }
        try await Task.sleep(for: .milliseconds(300))
        // A paired device on a slow link: its headers have arrived, its body is still on the way.
        let device = RawClient(port: port, send: "GET /v1/health HTTP/1.1\r\nAuthorization: Bearer secret\r\nContent-Length: 4\r\n\r\nab")
        try await Task.sleep(for: .milliseconds(200))
        let flood = (0..<20).map { _ in RawClient(port: port, send: Self.half) }
        #expect(try await flood[0].wait { _ in flood.filter(\.closed).count >= 16 })
        #expect(!device.closed)
        device.send("cd")
        #expect(try await device.wait { $0.reply.hasPrefix("HTTP/1.1 200") })
        flood.forEach { $0.conn.cancel() }
    }

    @Test func aFloodFromOneHostDoesNotDropAnotherHostsConnection() async throws {
        let port = Self.port()
        let server = HubServer(port: port, exposeOnNetwork: false, router: router(), maxPendingConnections: 4)
        try server.start()
        defer { server.stop() }
        try await Task.sleep(for: .milliseconds(300))
        // Its token hasn't arrived yet, so only its address tells it from the flood.
        let device = RawClient(host: "::1", port: port, send: Self.half)
        try await Task.sleep(for: .milliseconds(200))
        let flood = (0..<20).map { _ in RawClient(port: port, send: Self.half) }
        #expect(try await flood[0].wait { _ in flood.filter(\.closed).count >= 16 })
        #expect(!device.closed)
        device.send("TP/1.1\r\nAuthorization: Bearer secret\r\n\r\n")
        #expect(try await device.wait { $0.reply.hasPrefix("HTTP/1.1 200") })
        flood.forEach { $0.conn.cancel() }
    }

    @Test func aWrongTokenIsAnsweredBeforeTheBodyArrives() async throws {
        let port = Self.port()
        let server = HubServer(port: port, exposeOnNetwork: false, router: router())
        try server.start()
        defer { server.stop() }
        try await Task.sleep(for: .milliseconds(300))
        let c = RawClient(port: port, send: "POST /v1/telemetry HTTP/1.1\r\nAuthorization: Bearer nope\r\nContent-Length: 1000\r\n\r\n")
        #expect(try await c.wait { $0.reply.hasPrefix("HTTP/1.1 401") && $0.closed })
        // Headers that never end are cut off too.
        let endless = RawClient(port: port, send: "GET / HTTP/1.1\r\nX: " + String(repeating: "a", count: 200_000))
        #expect(try await endless.wait { $0.closed })
    }
}

@Suite struct TelemetryTests {
    let now = Date(timeIntervalSince1970: 1_792_120_000)
    func tempDir() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("qp-telemetry-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    let identity = DeviceIdentity(name: "iPhone-TEST", appVersion: "0.2.0", platform: "iOS")

    @Test func writesJSONLinesPerDayAndCursor() throws {
        let logger = FileLogger(directory: tempDir(), identity: identity)
        logger.log("info", "hub", "fetch", ["status": "200"], at: now)
        logger.log("error", "hub", "fetch", ["status": "500"], at: now.addingTimeInterval(86400))
        logger.flush()
        let files = logger.logFiles()
        #expect(files.map(\.lastPathComponent) == ["quotapulse-2026-10-16.log", "quotapulse-2026-10-17.log"])
        let p = logger.pendingUpload()
        #expect(p.lines.count == 2)
        let e = TelemetryEvent.decode(line: Substring(p.lines[0]))
        #expect(e?.event == "fetch" && e?.fields["status"] == "200" && e?.device == "iPhone-TEST")
        logger.markUploaded(p)
        #expect(logger.pendingUpload().lines.isEmpty)
        logger.log("info", "hub", "fetch", ["status": "200"], at: now.addingTimeInterval(86400 + 10))
        logger.flush()
        #expect(logger.pendingUpload().lines.count == 1)
        // cursor survives a new logger instance
        let again = FileLogger(directory: logger.directory, identity: identity)
        #expect(again.pendingUpload().lines.count == 1)
    }

    @Test func enforcesTotalSizeCap() {
        let logger = FileLogger(directory: tempDir(), identity: identity, maxTotalBytes: 4000)
        let big = String(repeating: "x", count: 300)
        for d in 0..<5 {
            for i in 0..<5 { logger.log("info", "t", "e\(i)", ["pad": big], at: now.addingTimeInterval(Double(d) * 86400)) }
        }
        logger.flush()
        // Opening day 5 triggers the cap; older days are dropped first.
        logger.log("info", "t", "new", at: now.addingTimeInterval(5 * 86400))
        logger.flush()
        #expect(logger.totalBytes <= 4000 + 2000)
        #expect(logger.logFiles().last?.lastPathComponent == "quotapulse-2026-10-21.log")
        #expect(logger.logFiles().count < 6)
    }

    @Test func hubStoreIngestsAndIndexes() throws {
        let store = TelemetryStore(root: tempDir())
        let e1 = TelemetryEvent(ts: now, level: "info", category: "hub", event: "fetch", fields: ["ms": "120"], device: "iPhone-TEST", app: "0.2.0", platform: "iOS")
        let e2 = TelemetryEvent(ts: now.addingTimeInterval(5), level: "error", category: "hub", event: "fetch", fields: ["status": "500"], device: "iPhone-TEST", app: "0.2.0", platform: "iOS")
        let n = try store.ingest(lines: [Substring(e1.encodedLine()), Substring(e2.encodedLine()), "not json"], identity: identity, now: now)
        #expect(n == 2)
        let file = store.root.appendingPathComponent("iPhone-TEST/2026-10-16.log")
        #expect(FileManager.default.fileExists(atPath: file.path))
        let devices = store.devices()
        #expect(devices.count == 1)
        #expect(devices[0].eventCount == 2)
        #expect(devices[0].lastError == "fetch status=500")
        #expect(devices[0].appVersion == "0.2.0")
        _ = try store.ingest(lines: [Substring(e1.encodedLine())], identity: identity, now: now.addingTimeInterval(60))
        #expect(store.devices()[0].eventCount == 3)
        #expect(store.devices()[0].lastError == "fetch status=500")
    }

    @Test func routerAcceptsAuthenticatedPostOnly() async throws {
        let store = TelemetryStore(root: tempDir())
        let router = HubRouter(token: "secret", hubName: "mini", snapshot: { .empty }, history: { _, _ in [] },
                               telemetry: { lines, id in try? store.ingest(lines: lines, identity: id) })
        let e = TelemetryEvent(ts: now, level: "info", category: "app", event: "launch", device: "d", app: "1", platform: "iOS")
        let body = Data((e.encodedLine() + "\n").utf8)
        let noAuth = await router.handle(.init(method: "POST", path: "/v1/telemetry", query: [:], headers: [:], body: body))
        #expect(noAuth.status == 401)
        let ok = await router.handle(.init(method: "POST", path: "/v1/telemetry", query: [:], headers: ["Authorization": "Bearer secret", "X-Device-Name": "d", "X-App-Version": "1", "X-Platform": "iOS"], body: body))
        #expect(ok.status == 200)
        #expect(String(decoding: ok.body, as: UTF8.self) == "{\"accepted\":1}")
        #expect(store.devices().first?.name == "d")
        let wrongMethod = await router.handle(.init(method: "POST", path: "/v1/snapshot", query: [:], headers: ["Authorization": "Bearer secret"], body: body))
        #expect(wrongMethod.status == 405)
    }

    @Test func parserHandlesBodies() {
        let raw = Data("POST /v1/telemetry HTTP/1.1\r\nContent-Length: 5\r\nAuthorization: Bearer x\r\n\r\nhel".utf8)
        #expect(HTTPParser.parse(raw) == nil) // incomplete body
        let full = Data("POST /v1/telemetry HTTP/1.1\r\nContent-Length: 5\r\n\r\nhello".utf8)
        let req = HTTPParser.parse(full)
        #expect(req?.method == "POST")
        #expect(req?.body == Data("hello".utf8))
        let negative = HTTPParser.parse(Data("GET / HTTP/1.1\r\nContent-Length: -1\r\n\r\nabc".utf8))
        #expect(negative?.method == "GET")
        #expect(negative?.body.isEmpty == true)
    }

    @Test func clientUploadsAndAdvancesCursor() async throws {
        let logger = FileLogger(directory: tempDir(), identity: identity)
        logger.log("info", "pairing", "paired", at: now)
        logger.flush()
        let transport = StubTransport { req in
            #expect(req.httpMethod == "POST")
            #expect(req.value(forHTTPHeaderField: "X-Device-Name") == "iPhone-TEST")
            #expect(req.httpBody.map { String(decoding: $0, as: UTF8.self) }?.contains("\"paired\"") == true)
            return HTTPResponse(statusCode: 200, data: Data("{\"accepted\":1}".utf8))
        }
        let client = HubClient(pairing: HubPairing(baseURL: URL(string: "http://127.0.0.1:1")!, token: "t", hubName: "h"), transport: transport)
        let r = await client.syncTelemetry(from: logger)
        #expect(r.uploaded == 1 && r.error == nil)
        #expect(logger.pendingUpload().lines.isEmpty)
    }

    @Test func serverEndToEndTelemetry() async throws {
        let store = TelemetryStore(root: tempDir())
        let port = UInt16.random(in: 20000...40000)
        let router = HubRouter(token: "secret", hubName: "mini", snapshot: { .empty }, history: { _, _ in [] },
                               telemetry: { lines, id in try? store.ingest(lines: lines, identity: id) })
        let server = HubServer(port: port, exposeOnNetwork: false, router: router)
        try server.start()
        try await Task.sleep(for: .milliseconds(300))
        let logger = FileLogger(directory: tempDir(), identity: identity)
        for i in 0..<20 { logger.log("info", "hub", "fetch", ["i": "\(i)", "pad": String(repeating: "y", count: 200)], at: now) }
        logger.flush()
        let client = HubClient(pairing: HubPairing(baseURL: URL(string: "http://127.0.0.1:\(port)")!, token: "secret", hubName: "mini"))
        let r = await client.syncTelemetry(from: logger)
        #expect(r.uploaded == 20, "\(r.error ?? "")")
        #expect(store.devices().first?.eventCount == 20)
        server.stop()
    }
}
