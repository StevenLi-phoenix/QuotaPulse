import Foundation
import Testing
@testable import QuotaCore

@Suite struct ForecastTests {
    let now = Date(timeIntervalSince1970: 1_760_600_000)

    func window(util: Double, resetIn: TimeInterval = 2 * 3600, duration: TimeInterval = 5 * 3600) -> UsageWindow {
        UsageWindow(id: "five_hour", title: "5-hour", utilization: util, resetsAt: now.addingTimeInterval(resetIn), duration: duration)
    }

    func samples(_ points: [(minutesAgo: Double, value: Double)], resetsAt: Date? = nil) -> [Sample] {
        points.map { Sample(provider: .claude, window: "five_hour", at: now.addingTimeInterval(-$0.minutesAgo * 60), value: $0.value, resetsAt: resetsAt) }
    }

    @Test func insufficientWithOneSample() {
        let f = ForecastEngine.forecast(window: window(util: 10), samples: samples([(0, 10)]), now: now)
        #expect(f.confidence == .insufficient)
        #expect(f.sampleCount == 1)
    }

    @Test func insufficientWhenSpanTooShort() {
        let f = ForecastEngine.forecast(window: window(util: 12), samples: samples([(5, 10), (0, 12)]), now: now)
        #expect(f.confidence == .insufficient)
    }

    @Test func linearBurnProjectsExhaustionBeforeReset() {
        // 10 %/h for the last hour, 40 % used now, reset in 2 h → hits 100 % in 6 h, after reset.
        let s = samples([(60, 30), (45, 32.5), (30, 35), (15, 37.5), (0, 40)])
        let f = ForecastEngine.forecast(window: window(util: 40, resetIn: 2 * 3600), samples: s, now: now)
        #expect(abs(f.rate - 10) < 0.01)
        #expect(f.exhaustionAt == nil)
        #expect(abs((f.projectedAtReset ?? 0) - 60) < 0.01)
        #expect(f.confidence == .medium)
        // Faster burn: 40 %/h → full in 1.5 h, before the 2 h reset.
        let fast = samples([(60, 0), (30, 20), (0, 40)])
        let g = ForecastEngine.forecast(window: window(util: 40, resetIn: 2 * 3600), samples: fast, now: now)
        #expect(g.exhaustionAt != nil)
        #expect(abs(g.exhaustionAt!.timeIntervalSince(now) - 1.5 * 3600) < 1)
        #expect(g.projectedAtReset == 100)
    }

    @Test func paceDeltaAgainstLinearBudget() {
        // Window is 5h, 3h elapsed (reset in 2h) → linear budget 60 %. At 40 % we're 20 points under.
        let s = samples([(60, 30), (0, 40)])
        let f = ForecastEngine.forecast(window: window(util: 40, resetIn: 2 * 3600), samples: s, now: now)
        #expect(abs((f.paceDelta ?? 0) + 20) < 0.01)
    }

    @Test func resetInsideHistoryStartsNewCycle() {
        // Old cycle ran to 95 %, reset happened 50 min ago, new cycle climbs 0 → 10.
        let s = samples([(200, 80), (150, 90), (100, 95), (50, 0), (25, 5), (0, 10)])
        let w = UsageWindow(id: "five_hour", title: "5-hour", utilization: 10, resetsAt: now.addingTimeInterval(4 * 3600), duration: nil)
        let cycle = ForecastEngine.currentCycle(samples: s, window: w, now: now)
        #expect(cycle.count == 3)
        let f = ForecastEngine.forecast(window: w, samples: s, now: now)
        #expect(abs(f.rate - 12) < 0.01)
    }

    @Test func windowStartCutsOldSamples() {
        let s = samples([(300, 90), (200, 95), (100, 2), (0, 6)])
        // duration 5h, reset in 3h → start 2h ago (120 min) → only the last two samples count
        let w = window(util: 6, resetIn: 3 * 3600, duration: 5 * 3600)
        #expect(ForecastEngine.currentCycle(samples: s, window: w, now: now).count == 2)
    }

    @Test func staleSamplesAreIgnored() {
        let s = samples([(600, 50), (560, 55)])
        let f = ForecastEngine.forecast(window: window(util: 55), samples: s, now: now)
        #expect(f.confidence == .insufficient)
    }

    @Test func flatUsageHasNoExhaustion() {
        let s = samples([(90, 50), (60, 50), (30, 50), (0, 50)])
        let f = ForecastEngine.forecast(window: window(util: 50), samples: s, now: now)
        #expect(f.rate == 0)
        #expect(f.exhaustionAt == nil)
        #expect(f.projectedAtReset == 50)
    }

    @Test func balanceBurnAndTopUp() {
        let b = Balance(currency: "USD", total: 20)
        let s: [Sample] = [
            Sample(provider: .deepseek, window: "balance", at: now.addingTimeInterval(-3 * 86400), value: 5),
            Sample(provider: .deepseek, window: "balance", at: now.addingTimeInterval(-2 * 86400), value: 50), // top-up → new segment
            Sample(provider: .deepseek, window: "balance", at: now.addingTimeInterval(-1 * 86400), value: 35),
            Sample(provider: .deepseek, window: "balance", at: now, value: 20),
        ]
        let f = ForecastEngine.forecast(balance: b, samples: s, now: now)
        #expect(abs(f.rate - 15) < 0.01)                                // per day, as older apps read it
        #expect(abs((f.daysRemaining ?? 0) - 20.0 / 15.0) < 0.01)
        #expect(abs((f.ratePerHour ?? 0) - 15.0 / 24) < 0.001)           // the hourly pair next to it
        #expect(abs((f.hoursRemaining ?? 0) - 20.0 / 15.0 * 24) < 0.01)
        #expect(f.schemaVersion == Forecast.balanceSchema)
        #expect(f.sampleCount == 3)
    }

    @Test func balanceBurnIsQuotedPerHour() {
        // Credits that burn 300/h for two hours, as when a plan window is exhausted: the forecast is hours, not days.
        let b = Balance(currency: "credits", total: 68_000)
        let s = (0...12).map { Sample(provider: .codex, window: "balance", at: now.addingTimeInterval(-Double(12 - $0) * 600), value: 68_600 - Double($0) * 50) }
        let f = ForecastEngine.forecast(balance: b, samples: s, now: now)
        #expect(abs((f.ratePerHour ?? 0) - 300) < 0.5)
        #expect(abs(f.rate - 7_200) < 12)
        #expect(abs((f.hoursRemaining ?? 0) - 68_000.0 / 300) < 1)
        #expect(abs((f.exhaustionAt?.timeIntervalSince(now) ?? 0) - (f.hoursRemaining ?? 0) * 3600) < 1)
    }

    @Test func hourlyFieldsAreAddedNextToTheDailyOnes() throws {
        // A record from an app that only knew days still reads in hours; one with both pairs keeps both on the wire.
        let legacy = try JSONDecoder().decode(Forecast.self, from: Data(#"{"confidence":"high","rate":24,"daysRemaining":10,"sampleCount":5,"span":86400}"#.utf8))
        #expect(legacy.rate == 24 && legacy.daysRemaining == 10)
        #expect(legacy.balanceRatePerHour == 1)
        #expect(legacy.balanceHoursRemaining == 240)
        // 0.4.4 sent a per-hour `rate` and `hoursRemaining` only.
        let short = try JSONDecoder().decode(Forecast.self, from: Data(#"{"confidence":"high","rate":1,"hoursRemaining":240,"sampleCount":5,"span":86400}"#.utf8))
        #expect(short.balanceRatePerHour == 1)
        let both = Forecast(confidence: .high, rate: 24, daysRemaining: 10, ratePerHour: 1, hoursRemaining: 240, schemaVersion: 2, sampleCount: 5, span: 86400)
        let encoded = String(decoding: try JSONEncoder().encode(both), as: UTF8.self)
        #expect(encoded.contains("\"daysRemaining\"") && encoded.contains("\"hoursRemaining\"") && encoded.contains("\"ratePerHour\"") && encoded.contains("\"schemaVersion\":2"))
        #expect(try JSONDecoder().decode(Forecast.self, from: Data(encoded.utf8)) == both)
        let window = try JSONDecoder().decode(Forecast.self, from: Data(#"{"confidence":"low","rate":12.5,"projectedAtReset":88,"sampleCount":2,"span":60}"#.utf8))
        #expect(window.rate == 12.5 && window.ratePerHour == nil && window.balanceHoursRemaining == nil)
    }

    @Test func flatBalanceHasNoBurn() {
        // Codex credits after a top-up, unchanged for hours. With fractional-second timestamps the OLS
        // slope of a constant series is rounding noise (-4.6e-26/s for this input), which used to become
        // daysRemaining ≈ 1.9e25 and trap in Int().
        let b = Balance(currency: "credits", total: 74984.431055)
        let s = (0..<76).map { Sample(provider: .codex, window: "balance", at: now.addingTimeInterval(-Double($0) * 303.137), value: 74984.431055) }
        let f = ForecastEngine.forecast(balance: b, samples: s, now: now)
        #expect(f.confidence != .insufficient)
        #expect(f.rate == 0)
        #expect(f.daysRemaining == nil)
        #expect(f.hoursRemaining == nil)
        #expect(f.exhaustionAt == nil)
    }

    @Test func regressionAndDownsample() {
        #expect(Regression.slope([(0, 0), (1, 2), (2, 4)]) == 2)
        #expect(Regression.slope([(1, 5), (1, 7)]) == 0)
        let many = (0..<1000).map { Sample(provider: .claude, window: "w", at: now.addingTimeInterval(Double($0)), value: Double($0)) }
        let ds = Downsample.samples(many, maxPoints: 100)
        #expect(ds.count <= 100 && ds.count >= 95)
        #expect(ds.first!.value < ds.last!.value)
        #expect(Downsample.samples(Array(many.prefix(10)), maxPoints: 100).count == 10)
    }
}

@Suite struct ResetSemanticsTests {
    let now = Date(timeIntervalSince1970: 1_792_120_000)

    @Test func claudeExpiredWindowAwaitsFirstUse() {
        // Reset passed 10 minutes ago: quota is fresh, no countdown, no forecast, utilization reads 0.
        let w = UsageWindow(id: "five_hour", title: "5-hour", utilization: 87, resetsAt: now.addingTimeInterval(-600), duration: 5 * 3600, resetSemantics: .rollingFromFirstUse)
        #expect(w.effectiveResetsAt(now: now) == nil)
        #expect(w.phase(now: now) == .awaitingFirstUse)
        #expect(w.currentUtilization(now: now) == 0)
        var samples: [Sample] = []
        for i in 0..<6 {
            let offset: TimeInterval = -3600 + Double(i) * 500
            samples.append(Sample(provider: .claude, window: "five_hour", at: now.addingTimeInterval(offset), value: 60 + Double(i) * 5))
        }
        #expect(ForecastEngine.forecast(window: w, samples: samples, now: now).confidence == .insufficient)
        // The API also drops the reset time once the window is cleared.
        let cleared = UsageWindow(id: "five_hour", title: "5-hour", utilization: 0, resetsAt: nil, duration: 5 * 3600, resetSemantics: .rollingFromFirstUse)
        #expect(cleared.phase(now: now) == .awaitingFirstUse)
        let inUseUnknown = UsageWindow(id: "five_hour", title: "5-hour", utilization: 12, resetsAt: nil, duration: 5 * 3600, resetSemantics: .rollingFromFirstUse)
        #expect(inUseUnknown.phase(now: now) == .unknown)
    }

    @Test func codexExpiredWindowRollsForward() {
        // Reset passed 2h10m ago on a 5-hour cadence → next reset is 2h50m from now, utilization unchanged.
        let w = UsageWindow(id: "primary", title: "5-hour", utilization: 20, resetsAt: now.addingTimeInterval(-(2 * 3600 + 600)), duration: 5 * 3600, resetSemantics: .fixedCadence)
        let next = w.effectiveResetsAt(now: now)
        #expect(next == now.addingTimeInterval(2 * 3600 + 3000))
        #expect(w.phase(now: now) == .active(resetsAt: next!))
        #expect(w.cycleStart(now: now) == next!.addingTimeInterval(-5 * 3600))
        #expect(w.currentUtilization(now: now) == 20)
        // Two cycles behind still lands in the current one.
        let old = UsageWindow(id: "primary", title: "5-hour", utilization: 20, resetsAt: now.addingTimeInterval(-(11 * 3600)), duration: 5 * 3600, resetSemantics: .fixedCadence)
        #expect(old.effectiveResetsAt(now: now) == now.addingTimeInterval(4 * 3600))
        // Pace uses the rolled cycle: 2h10m into a 5h cycle → linear budget 43.3 %, at 20 % we're ~23 under.
        let samples = [Sample(provider: .codex, window: "primary", at: now.addingTimeInterval(-1800), value: 15), Sample(provider: .codex, window: "primary", at: now, value: 20)]
        let f = ForecastEngine.forecast(window: w, samples: samples, now: now)
        let elapsed: Double = 2 * 3600 + 600
        let expectedPace: Double = 20 - elapsed / 18000 * 100
        #expect(abs((f.paceDelta ?? 0) - expectedPace) < 0.01)
        let hoursToReset: Double = 2 + 3000 / 3600
        let expectedProjected: Double = 20 + 10 * hoursToReset
        #expect(abs((f.projectedAtReset ?? 0) - expectedProjected) < 0.01)
    }

    @Test func aFixedWindowThatResetAfterItsReadingIsUnread() throws {
        // Read on Friday at 95 %, the weekly reset passed an hour ago, and nothing has been read since (Mac asleep).
        let readAt = now.addingTimeInterval(-2 * 86400), reset = now.addingTimeInterval(-3600)
        let weekly = UsageWindow(id: "secondary", title: "Weekly", utilization: 95, resetsAt: reset, duration: 7 * 86400, resetSemantics: .fixedCadence)
        let snap = ProviderSnapshot(id: .codex, fetchedAt: readAt, windows: [weekly])
        // The phone sees it decoded, and may see a later failed fetch that kept the windows.
        let decoded = try JSON.decoder.decode(ProviderSnapshot.self, from: try JSON.encoder.encode(snap))
        var failed = ProviderSnapshot(id: .codex, fetchedAt: now, status: .network("offline"))
        failed.windows = snap.windows
        failed.lastSuccessAt = snap.lastSuccessAt
        let failedDecoded = try JSON.decoder.decode(ProviderSnapshot.self, from: try JSON.encoder.encode(failed))
        for p in [snap, decoded, failed, failedDecoded] {
            let w = try #require(p.windows.first)
            #expect(!w.isUnread(now: reset.addingTimeInterval(-60)), "still the running cycle")
            #expect(p.headlinePercent(now: reset.addingTimeInterval(-60)) == 95)
            #expect(w.isUnread(now: now))
            #expect(w.effectiveResetsAt(now: now) == reset.addingTimeInterval(7 * 86400))
            #expect(p.headlinePercent(now: now) == nil, "unknown, neither 95 nor 0")
            let samples = (0..<12).map { Sample(provider: .codex, window: "secondary", at: readAt.addingTimeInterval(Double($0 - 12) * 1800), value: 80 + Double($0), resetsAt: reset) }
            #expect(ForecastEngine.forecast(window: w, samples: samples, now: now).confidence == .insufficient)
        }
    }

    @Test func aReadWindowOutranksAnUnreadOne() {
        // The 5-hour window reset since the reading; the weekly one is still in its cycle, at 0 %.
        let read = UsageWindow(id: "weekly", title: "Weekly", utilization: 0, resetsAt: now.addingTimeInterval(86400), duration: 7 * 86400)
        let unread = UsageWindow(id: "five", title: "5-hour", utilization: 90, resetsAt: now.addingTimeInterval(-60), duration: 5 * 3600)
        for windows in [[read, unread], [unread, read]] {
            let p = ProviderSnapshot(id: .codex, fetchedAt: now.addingTimeInterval(-3600), windows: windows)
            #expect(p.primaryWindow(now: now)?.id == "weekly")
            #expect(p.headlinePercent(now: now) == 0)
        }
    }

    @Test func aClearedRollingWindowIsFreshNotUnread() {
        let w = UsageWindow(id: "five_hour", title: "5-hour", utilization: 90, resetsAt: now.addingTimeInterval(-60), duration: 5 * 3600, resetSemantics: .rollingFromFirstUse)
        let p = ProviderSnapshot(id: .claude, fetchedAt: now.addingTimeInterval(-3600), windows: [w])
        #expect(!p.windows[0].isUnread(now: now))
        #expect(p.headlinePercent(now: now) == 0)
    }

    @Test func aFreshReadingWithAPastResetKeepsItsPercent() throws {
        // Codex can still send the old `reset_at` right after a reset; the percent beside it is current.
        let w = UsageWindow(id: "primary", title: "5-hour", utilization: 20, resetsAt: now.addingTimeInterval(-600), duration: 5 * 3600, resetSemantics: .fixedCadence)
        let snap = ProviderSnapshot(id: .codex, fetchedAt: now, windows: [w])
        #expect(snap.windows[0].currentUtilization(now: now) == 20)
        #expect(!snap.windows[0].isUnread(now: now))
        #expect(try JSON.decoder.decode(ProviderSnapshot.self, from: try JSON.encoder.encode(snap)).windows[0].currentUtilization(now: now) == 20)
    }

    @Test func claudeNewWindowResetsSampleSeries() {
        // Old window climbed to 90 %, was cleared, and a new window started 40 min ago at a new reset time.
        let oldReset = now.addingTimeInterval(-3000)
        let newReset = now.addingTimeInterval(5 * 3600 - 2400)
        var samples: [Sample] = []
        for i in 0..<5 {
            let offset: TimeInterval = -7200 + Double(i) * 600
            samples.append(Sample(provider: .claude, window: "five_hour", at: now.addingTimeInterval(offset), value: 50 + Double(i) * 10, resetsAt: oldReset))
        }
        samples += [
            Sample(provider: .claude, window: "five_hour", at: now.addingTimeInterval(-2400), value: 3, resetsAt: newReset),
            Sample(provider: .claude, window: "five_hour", at: now.addingTimeInterval(-1200), value: 8, resetsAt: newReset),
            Sample(provider: .claude, window: "five_hour", at: now, value: 13, resetsAt: newReset),
        ]
        let w = UsageWindow(id: "five_hour", title: "5-hour", utilization: 13, resetsAt: newReset, duration: 5 * 3600, resetSemantics: .rollingFromFirstUse)
        let cycle = ForecastEngine.currentCycle(samples: samples, window: w, now: now)
        #expect(cycle.count == 3)
        let f = ForecastEngine.forecast(window: w, samples: samples, now: now)
        #expect(abs(f.rate - 15) < 0.01)
        #expect(f.exhaustionAt == nil)
    }

    @Test func windowCodableDefaultsSemantics() throws {
        let json = Data("{\"id\":\"w\",\"title\":\"W\",\"utilization\":5}".utf8)
        let w = try JSON.decoder.decode(UsageWindow.self, from: json)
        #expect(w.resetSemantics == .fixedCadence)
        let claude = UsageWindow(id: "x", title: "X", utilization: 1, resetsAt: nil, duration: nil, resetSemantics: .rollingFromFirstUse)
        let back = try JSON.decoder.decode(UsageWindow.self, from: try JSON.encoder.encode(claude))
        #expect(back == claude)
    }

    @Test func codexCreditsAndSingleWindow() throws {
        let json = """
        {"plan_type":"plus","rate_limit":{"primary_window":{"used_percent":1,"limit_window_seconds":604800,"reset_at":1792649646},"secondary_window":null},
         "credits":{"has_credits":true,"unlimited":false,"balance":"62484.4310550000"}}
        """
        let snap = try CodexProvider.parse(Data(json.utf8), now: now)
        // secondary_window: null (Codex API bug) → the 5-hour row stays as a .notReported placeholder.
        #expect(snap.windows.map { $0.title } == ["5-hour", "Weekly"])
        #expect(snap.windows[0].availability == .notReported)
        #expect(snap.windows[0].duration == TimeInterval(18000))
        #expect(snap.windows[1].availability == .reported)
        #expect(snap.windows[1].note == nil)
        #expect(snap.primaryWindow(now: now)?.title == "Weekly")
        #expect(snap.reportedWindows.count == 1)
        #expect(snap.windows[1].resetSemantics == .fixedCadence)
        #expect(snap.balance?.isCredits == true)
        #expect(snap.balance?.formatted == "62,484 credits")
        // Both windows present → no placeholder, normal display.
        let full = try CodexProvider.parse(try fixture("codex_usage"), now: now)
        #expect(full.windows.allSatisfy { $0.isReported })
        let roundTrip = try JSON.decoder.decode(ProviderSnapshot.self, from: try JSON.encoder.encode(snap))
        #expect(roundTrip.windows[0].availability == .notReported)
        #expect(snap.displayWindows.count == 2)
        // Codex Pro has no 5-hour window at all: placeholder is .notApplicable and hidden from display.
        let pro = try CodexProvider.parse(Data(json.replacingOccurrences(of: "\"plus\"", with: "\"pro\"").utf8), now: now)
        #expect(pro.windows.first?.availability == .notApplicable)
        #expect(pro.displayWindows.map { $0.title } == ["Weekly"])
        #expect(pro.reportedWindows.count == 1)
        // Pro Lite (`prolite`) is a Pro tier too: no 5-hour window, plan shown as "Pro Lite".
        let proLite = try CodexProvider.parse(Data(json.replacingOccurrences(of: "\"plus\"", with: "\"prolite\"").utf8), now: now)
        #expect(proLite.windows.first?.availability == .notApplicable)
        #expect(proLite.displayWindows.map { $0.title } == ["Weekly"])
        #expect(proLite.account?.plan == "Pro Lite")
        // A stale reader snapshot that still says `.notReported` on a Pro-tier plan is hidden too.
        var stale = snap
        stale.account = AccountInfo(plan: "Prolite")
        #expect(stale.displayWindows.map { $0.title } == ["Weekly"])
    }

    @Test func claudeLimitsKindsAreNotDuplicated() throws {
        let json = """
        {"five_hour":{"utilization":43,"resets_at":"2026-10-16T15:29:59.890327+00:00"},"seven_day":{"utilization":28,"resets_at":"2026-10-22T14:59:59.890352+00:00"},
         "limits":[{"kind":"session","group":"session","percent":43,"resets_at":"2026-10-16T15:29:59.890327+00:00"},
                   {"kind":"weekly_all","group":"weekly","percent":28,"resets_at":"2026-10-22T14:59:59.890352+00:00"},
                   {"kind":"weekly_scoped","group":"weekly","percent":15,"resets_at":"2026-10-22T14:59:59.890572+00:00"}]}
        """
        let snap = try ClaudeProvider.parse(Data(json.utf8), now: now)
        #expect(snap.windows.map(\.id) == ["five_hour", "seven_day", "limit_weekly_weekly_scoped"])
        #expect(snap.windows[2].title == "Weekly · Model-scoped")
        #expect(snap.windows.allSatisfy { $0.resetSemantics == .rollingFromFirstUse })
    }
}
