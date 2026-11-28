import XCTest
@testable import LLMLimits

final class AccountLabelTests: XCTestCase {
    @MainActor
    func testDisplayNamePersistsAcrossRestartsAndCanBeReset() throws {
        let suite = "LLMLimitsTests.account-labels.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = AccountKey.claude(orgId: "ebf1bd13-test")
        let second = AccountKey.claude(orgId: "other-account")
        let service = UsageService(loadsStoredCredentials: false, defaults: defaults)

        service.setAccountLabel("  steadymoka \n", for: first)
        service.setAccountLabel("두 번째", for: second)
        let restarted = UsageService(loadsStoredCredentials: false, defaults: defaults)
        XCTAssertEqual(restarted.accountLabel(for: first), "steadymoka")
        XCTAssertEqual(restarted.accountLabel(for: second), "두 번째")

        restarted.setAccountLabel(" \n", for: first)
        let reset = UsageService(loadsStoredCredentials: false, defaults: defaults)
        XCTAssertNil(reset.accountLabel(for: first))
        XCTAssertEqual(reset.accountLabel(for: second), "두 번째")
    }

    func testCustomNameOverridesCookieAndOrcaLabelsWithoutDuplicatingAccounts() {
        let key = AccountKey.claude(orgId: "org-a")
        let cookie = ClaudeCredential(orgId: "org-a", cookie: "test-cookie", label: nil)
        let snapshot = OrcaSnapshot(claude: [OrcaSnapshot.Entry(
            accountID: "orca-a", orgID: "org-a", label: "original@example.com", isActive: true,
            rows: [], updatedAt: nil, error: nil, isFetching: false
        )], codexSystemDefaultLabel: nil)

        for orca in [nil, snapshot] {
            let cards = AccountRegistry.claudeCards(
                credentials: [cookie], cookieStates: [:], orca: orca,
                labelOverrides: [key.storageID: "steadymoka"]
            )
            XCTAssertEqual(cards.count, 1)
            XCTAssertEqual(cards.first?.label, "steadymoka")
            XCTAssertEqual(cards.first?.key, key)
        }
        let automatic = AccountRegistry.claudeCards(credentials: [cookie], cookieStates: [:], orca: snapshot)
        XCTAssertEqual(automatic.first?.label, "original@example.com")
    }

    @MainActor
    func testDisplayNameIsUsedInPopoverAndMenuBarAfterRefresh() throws {
        let suite = "LLMLimitsTests.account-labels.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = AccountKey.claude(orgId: "org-a")
        let credentials = [ClaudeCredential(orgId: "org-a", cookie: "test-cookie", label: nil)]
        let usage = try JSONDecoder().decode(UsageData.self, from: Data(
            #"{"five_hour":{"utilization":18,"resets_at":null}}"#.utf8
        ))
        let service = UsageService.seeded(
            credentials: credentials, cookieStates: ["org-a": .init(usage: usage)], defaults: defaults
        )
        service.setAccountLabel("steadymoka", for: key)
        XCTAssertEqual(service.claudeAccounts.first?.shortLabel, "steadymoka")
        XCTAssertEqual(service.menuBarEntries.first?.accounts.first?.label, "steadymoka")
        let refreshed = UsageService.seeded(
            credentials: [ClaudeCredential(orgId: "org-a", cookie: "updated-cookie", label: "new@example.com")],
            cookieStates: ["org-a": .init(usage: usage)], defaults: defaults
        )
        XCTAssertEqual(refreshed.claudeAccounts.first?.label, "steadymoka")
        XCTAssertEqual(refreshed.claudeAccounts.first?.rows.first?.metric.utilization, 18)
    }
}
