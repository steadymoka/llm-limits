import Foundation

enum ClaudeUsageClientError: LocalizedError {
    case invalidURL
    case badResponse
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "잘못된 URL"
        case .badResponse:
            return "응답 오류"
        case .http(let code):
            if code == 401 || code == 403 {
                return "쿠키가 만료되었습니다 — 설정에서 다시 저장하세요"
            }
            return "HTTP \(code) - 쿠키가 만료되었을 수 있습니다"
        }
    }
}

struct ClaudeIdentity: Equatable {
    let orgId: String
    let email: String?
}

enum ClaudeUsageClient {
    static func fetchUsage(cookie: String, organizationId: String) async throws -> UsageData {
        guard let url = URL(string: "https://claude.ai/api/organizations/\(organizationId)/usage") else {
            throw ClaudeUsageClientError.invalidURL
        }

        let (data, response) = try await URLSession.shared.data(for: request(url: url, cookie: cookie))

        guard let httpResponse = response as? HTTPURLResponse else {
            throw ClaudeUsageClientError.badResponse
        }
        guard httpResponse.statusCode == 200 else {
            throw ClaudeUsageClientError.http(httpResponse.statusCode)
        }
        return try JSONDecoder().decode(UsageData.self, from: data)
    }

    /// 쿠키가 어느 조직·계정의 것인지 알아낸다. 계정을 orgId로 합치기 때문에
    /// 저장 전에 반드시 해석해야 한다. `preferredOrgId`는 쿠키를 붙이려는 계정의 조직이다.
    static func resolveIdentity(cookie: String, preferredOrgId: String? = nil) async -> ClaudeIdentity? {
        guard !cookie.isEmpty else { return nil }

        var account: [String: Any]?
        if let url = URL(string: "https://claude.ai/api/bootstrap"),
           let (data, _) = try? await URLSession.shared.data(for: request(url: url, cookie: cookie)),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            account = json["account"] as? [String: Any]
        }

        guard let orgId = organizationId(
            account: account,
            cookieOrgId: orgIdFromCookie(cookie),
            preferredOrgId: preferredOrgId
        ) else { return nil }
        let email = (account?["email_address"] as? String) ?? (account?["email"] as? String)
        return ClaudeIdentity(orgId: orgId, email: email)
    }

    /// bootstrap 응답에서 사용량을 볼 조직을 고른다. 2026-11 기준 응답에는
    /// `lastActiveOrgId`가 없고, `memberships`에 채팅 조직과 API 조직이 함께 온다.
    /// 사용량은 `chat` 권한이 있는 조직에만 있다(API 조직은 403).
    /// 다른 계정에 잘못 묶지 않도록, 고를 근거가 없으면 추측하지 않고 nil을 돌려준다.
    static func organizationId(
        account: [String: Any]?,
        cookieOrgId: String?,
        preferredOrgId: String?
    ) -> String? {
        let chatOrgIds = ((account?["memberships"] as? [[String: Any]]) ?? []).compactMap { membership -> String? in
            guard let org = membership["organization"] as? [String: Any],
                  let capabilities = org["capabilities"] as? [String],
                  capabilities.contains("chat"),
                  let uuid = org["uuid"] as? String, !uuid.isEmpty
            else { return nil }
            return uuid
        }

        // 이 쿠키로 접근할 수 있는 조직이면, 사용자가 고른 계정을 그대로 쓴다.
        if let preferredOrgId, chatOrgIds.contains(preferredOrgId) {
            return preferredOrgId
        }
        if let active = account?["lastActiveOrgId"] as? String, !active.isEmpty {
            return active
        }
        if let cookieOrgId, !cookieOrgId.isEmpty {
            return cookieOrgId
        }
        return chatOrgIds.count == 1 ? chatOrgIds[0] : nil
    }

    private static func orgIdFromCookie(_ cookie: String) -> String? {
        for part in cookie.components(separatedBy: ";") {
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("lastActiveOrg=") else { continue }
            let orgId = String(trimmed.dropFirst("lastActiveOrg=".count))
            if !orgId.isEmpty { return orgId }
        }
        return nil
    }

    private static func request(url: URL, cookie: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.setValue("https://claude.ai", forHTTPHeaderField: "Origin")
        request.setValue("https://claude.ai", forHTTPHeaderField: "Referer")
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko)",
            forHTTPHeaderField: "User-Agent"
        )
        return request
    }
}
