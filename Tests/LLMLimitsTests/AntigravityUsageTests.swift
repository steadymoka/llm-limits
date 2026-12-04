import SwiftUI
import XCTest
@testable import LLMLimits

final class AntigravityUsageTests: XCTestCase {
    /// `agy usage --json` 1.5.24의 실제 응답 모양. 3p 그룹은 아직 안 써서 리셋이 epoch 0이다.
    static let fixture = #"""
    {"conversation_id":"","status":"SUCCESS","response":"Gemini Models\tWeekly Limit Remaining\t75%\t2026-12-11T09:53:18Z\n","duration_seconds":0,"num_turns":0,"usage":{"input_tokens":0},"command":{"name":"usage","data":{"description":"Within each group, models share a weekly limit and a 5-hour limit.","groups":[{"name":"Gemini Models","description":"Models within this group: Gemini 4 Neon","buckets":[{"id":"gemini-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.75,"reset_time":"2026-12-11T09:53:18Z"},{"id":"gemini-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":0.1,"reset_time":"2026-12-04T14:53:18Z"}]},{"name":"Claude and GPT models","description":"Models within this group: Claude Opus 5.5","buckets":[{"id":"3p-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"},{"id":"3p-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"}]}]}}}
    """#

    static func usage() throws -> AntigravityUsageData {
        try AntigravityUsageClient.decode(Data(fixture.utf8))
    }

    func testTurnsRemainingFractionIntoUsedPercentPerGroup() throws {
        let usage = try Self.usage()

        XCTAssertEqual(usage.groups.map(\.shortName), ["Gemini", "Claude and GPT"])
        XCTAssertEqual(usage.groups.map(\.id), ["gemini", "3p"])

        let gemini = usage.groups[0].rows
        XCTAssertEqual(gemini.map(\.title), ["5시간 세션", "주간"])
        XCTAssertEqual(gemini.map(\.metric.utilization), [90, 25])
        XCTAssertEqual(gemini.map(\.menuBarWindow), [.session, .weekly])
        XCTAssertNotNil(gemini[1].metric.resetsAt)
    }

    func testUnstartedWindowHasNoResetTimeInsteadOf1970() throws {
        let thirdParty = try Self.usage().groups[1].rows
        XCTAssertEqual(thirdParty.map(\.metric.utilization), [0, 0])
        XCTAssertEqual(thirdParty.map(\.metric.resetsAt), [nil, nil])
    }

    func testFailedStatusBecomesAnError() {
        let json = #"{"status":"ERROR","error":"Please login first"}"#
        XCTAssertThrowsError(try AntigravityUsageClient.decode(Data(json.utf8))) { error in
            XCTAssertEqual(error.localizedDescription, "Antigravity에 로그인이 필요합니다")
        }
    }

    func testPlainTextOutputIsReportedNotSilentlyDropped() {
        XCTAssertThrowsError(try AntigravityUsageClient.decode(Data("something broke\n".utf8))) { error in
            XCTAssertEqual(error.localizedDescription, "something broke")
        }
    }

    func testClientRunsUsageJSONSubcommand() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("llm-limits-fake-agy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fixtureURL = dir.appendingPathComponent("usage.json")
        try Data(Self.fixture.utf8).write(to: fixtureURL)
        let executable = dir.appendingPathComponent("agy")
        let script = """
        #!/bin/sh
        [ "$1" = "usage" ] && [ "$2" = "--json" ] || exit 2
        cat '\(fixtureURL.path)'
        """
        try Data(script.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)

        let usage = try await AntigravityUsageClient.fetchUsage(using: executable)
        XCTAssertEqual(usage.groups.count, 2)
    }

    @MainActor
    func testGroupsShareOneMenuBarSlotAndCountAsOneAccount() throws {
        let service = UsageService.seeded(
            antigravityUsage: try Self.usage(),
            isAntigravityInstalled: true,
            defaults: UserDefaults(suiteName: "llm-limits-agy-\(UUID().uuidString)")!
        )

        let cards = service.antigravityAccounts
        XCTAssertEqual(cards.map(\.label), ["Gemini", "Claude and GPT"])
        XCTAssertEqual(cards.map { $0.sourceBadge() }, [nil, nil])
        XCTAssertEqual(service.activeAccountCount, 1)

        // 그룹마다 막대 묶음을 세우면 계정 둘처럼 읽힌다. 한 칸에 모은다.
        let entry = try XCTUnwrap(service.menuBarEntries.first { $0.provider == .antigravity })
        XCTAssertEqual(entry.accounts.count, 1)
        XCTAssertEqual(entry.accounts[0].bars.map(\.window), [.session, .weekly, .modelWeekly])
        XCTAssertEqual(
            MenuBarContent(entries: [entry]).accessibilityText,
            "Antigravity 5시간 90% · 주간 25% · Claude and GPT 0%"
        )
    }

    func testSecondaryGroupRowShowsItsTighterLimit() {
        let gemini = AccountCard(
            key: .antigravity(group: "gemini"), label: "Gemini",
            rows: [UsageRow(id: "g5", title: "5시간 세션", metric: UsageMetric(utilization: 10), windowMinutes: 300)]
        )
        let thirdParty = AccountCard(
            key: .antigravity(group: "3p"), label: "Claude and GPT",
            rows: [
                UsageRow(id: "c5", title: "5시간 세션", metric: UsageMetric(utilization: 30), windowMinutes: 300),
                UsageRow(id: "cw", title: "주간", metric: UsageMetric(utilization: 70), windowMinutes: 10_080),
            ]
        )

        let entry = AccountRegistry.antigravityMenuBarEntry(cards: [gemini, thirdParty])
        XCTAssertEqual(entry?.accounts.first?.summary, "5시간 10% · Claude and GPT 70%")
    }

    func testCompactLineTooltipCarriesResetTimes() throws {
        let usage = try Self.usage()
        let gemini = AccountCard(
            key: .antigravity(group: "gemini"), label: "Gemini", rows: usage.groups[0].rows
        )
        let thirdParty = AccountCard(
            key: .antigravity(group: "3p"), label: "Claude and GPT", rows: usage.groups[1].rows
        )

        let geminiHelp = AntigravityGroupLine(card: gemini).tooltipForTesting
        XCTAssertTrue(geminiHelp.hasPrefix("Gemini — 5시간 세션 90% · "), geminiHelp)
        XCTAssertTrue(geminiHelp.contains("주간 25% · "), geminiHelp)
        XCTAssertEqual(
            AntigravityGroupLine(card: thirdParty).tooltipForTesting,
            "Claude and GPT — 5시간 세션 0% (아직 시작 전), 주간 0% (아직 시작 전)"
        )
    }

    @MainActor
    func testErrorBeforeFirstResponseStillShowsASection() {
        let service = UsageService.seeded(
            antigravityError: "Antigravity에 로그인이 필요합니다",
            isAntigravityInstalled: true,
            defaults: UserDefaults(suiteName: "llm-limits-agy-\(UUID().uuidString)")!
        )

        XCTAssertEqual(service.antigravityAccounts.map(\.error), ["Antigravity에 로그인이 필요합니다"])
        XCTAssertTrue(service.menuBarEntries.isEmpty)
        XCTAssertEqual(service.activeAccountCount, 0)
    }

    @MainActor
    func testNotInstalledShowsNothing() {
        let service = UsageService.seeded(
            defaults: UserDefaults(suiteName: "llm-limits-agy-\(UUID().uuidString)")!
        )
        XCTAssertTrue(service.antigravityAccounts.isEmpty)
    }

    @MainActor
    func testRendersCompactAntigravitySection() throws {
        let service = UsageService.seeded(
            antigravityUsage: try Self.usage(),
            isAntigravityInstalled: true,
            defaults: UserDefaults(suiteName: "llm-limits-agy-\(UUID().uuidString)")!
        )

        let popover = try render(UsagePopoverView(service: service), named: "popover-antigravity")
        XCTAssertEqual(popover.size.width, 308)
        // Gemini는 카드, Claude and GPT는 한 줄이라 둘 다 카드로 그리던 때(약 210pt)보다 낮다.
        XCTAssertLessThan(popover.size.height, 200)

        _ = try render(
            UsagePopoverView(service: service)
                .background(Color(white: 0.13))
                .environment(\.colorScheme, .dark),
            named: "popover-antigravity-dark"
        )

        let menuBar = try XCTUnwrap(MenuBarContent(entries: service.menuBarEntries).renderImage())
        saveIfRequested(menuBar, named: "menubar-antigravity")
    }

    @MainActor
    private func render(_ view: some View, named name: String) throws -> NSImage {
        let renderer = ImageRenderer(content: view.background(Color.white))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.nsImage, "\(name) 렌더 실패")
        saveIfRequested(image, named: name)
        return image
    }

    private func saveIfRequested(_ image: NSImage, named name: String) {
        guard let dir = ProcessInfo.processInfo.environment["LLM_LIMITS_RENDER_DIR"],
              let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        else { return }
        try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }
}
