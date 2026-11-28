import XCTest
@testable import LLMLimits

/// 2026-11 bootstrap 응답 모양: `lastActiveOrgId`가 없고 API 조직과 채팅 조직이 함께 온다.
final class CookieIdentityTests: XCTestCase {
    private func membership(_ uuid: String, _ capabilities: [String]) -> [String: Any] {
        ["organization": ["uuid": uuid, "capabilities": capabilities]]
    }

    private var apiOrg: [String: Any] { membership("api-org", ["api", "api_individual"]) }

    func testPicksTheOnlyChatOrganizationWhenLastActiveIsGone() {
        let account: [String: Any] = ["memberships": [apiOrg, membership("max-org", ["chat", "claude_max"])]]
        XCTAssertEqual(
            ClaudeUsageClient.organizationId(account: account, cookieOrgId: nil, preferredOrgId: nil),
            "max-org"
        )
    }

    func testRefusesToGuessBetweenSeveralChatOrganizations() {
        let account: [String: Any] = ["memberships": [
            membership("personal", ["chat", "claude_pro"]), membership("team", ["chat", "claude_team"]),
        ]]
        XCTAssertNil(ClaudeUsageClient.organizationId(account: account, cookieOrgId: nil, preferredOrgId: nil))
        XCTAssertEqual(
            ClaudeUsageClient.organizationId(account: account, cookieOrgId: nil, preferredOrgId: "team"),
            "team"
        )
        XCTAssertEqual(
            ClaudeUsageClient.organizationId(account: account, cookieOrgId: "personal", preferredOrgId: nil),
            "personal"
        )
    }

    func testPreferredOrganizationMustBelongToTheCookie() {
        let account: [String: Any] = ["memberships": [apiOrg, membership("max-org", ["chat"])]]
        // 다른 계정의 조직을 원해도 이 쿠키의 조직을 돌려줘야 불일치 경고가 뜬다.
        XCTAssertEqual(
            ClaudeUsageClient.organizationId(account: account, cookieOrgId: nil, preferredOrgId: "someone-else"),
            "max-org"
        )
        // API 조직은 사용량이 없으므로 원해도 고르지 않는다.
        XCTAssertEqual(
            ClaudeUsageClient.organizationId(account: account, cookieOrgId: nil, preferredOrgId: "api-org"),
            "max-org"
        )
    }

    func testOlderResponseShapeStillWorks() {
        XCTAssertEqual(
            ClaudeUsageClient.organizationId(
                account: ["lastActiveOrgId": "old-org"], cookieOrgId: "cookie-org", preferredOrgId: nil
            ),
            "old-org"
        )
        XCTAssertEqual(
            ClaudeUsageClient.organizationId(account: nil, cookieOrgId: "cookie-org", preferredOrgId: nil),
            "cookie-org"
        )
    }

    func testLoggedOutCookieResolvesToNothing() {
        XCTAssertNil(ClaudeUsageClient.organizationId(account: nil, cookieOrgId: nil, preferredOrgId: nil))
    }

    func testBareSessionKeyBecomesACookieHeader() {
        XCTAssertEqual(UsageService.normalizedCookie("  sk-ant-sid02-abc\n"), "sessionKey=sk-ant-sid02-abc")
        XCTAssertEqual(UsageService.normalizedCookie("sessionKey=sk-ant-sid02-abc"), "sessionKey=sk-ant-sid02-abc")
        XCTAssertEqual(UsageService.normalizedCookie("a=1; sessionKey=x"), "a=1; sessionKey=x")
    }
}
