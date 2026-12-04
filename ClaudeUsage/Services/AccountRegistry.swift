import Foundation

/// 소스별 결과를 계정 단위로 합친다. orgId가 같으면 한 계정이고,
/// 더 상세하고 신선한 쿠키 데이터가 Orca 스냅샷을 덮는다.
enum AccountRegistry {
    struct CookieState: Equatable {
        var usage: UsageData?
        var error: String?
        var fetchedAt: Date?
        var isLoading: Bool

        init(usage: UsageData? = nil, error: String? = nil, fetchedAt: Date? = nil, isLoading: Bool = false) {
            self.usage = usage
            self.error = error
            self.fetchedAt = fetchedAt
            self.isLoading = isLoading
        }
    }

    static func claudeCards(
        credentials: [ClaudeCredential],
        cookieStates: [String: CookieState],
        orca: OrcaSnapshot?,
        labelOverrides: [String: String] = [:]
    ) -> [AccountCard] {
        // Orca가 아는 계정이 기준. 이메일 라벨과 활성 표시가 여기서 온다.
        var cards = (orca?.claude ?? []).map { entry in
            AccountCard(
                key: entry.claudeKey,
                label: entry.label,
                isActive: entry.isActive,
                rows: entry.rows,
                source: entry.rows.isEmpty ? nil : .orca,
                fetchedAt: entry.updatedAt,
                isLoading: entry.isFetching,
                error: entry.error
            )
        }

        for credential in credentials {
            let key = AccountKey.claude(orgId: credential.orgId)
            let state = cookieStates[credential.orgId] ?? CookieState()

            if let index = cards.firstIndex(where: { $0.key == key }) {
                cards[index] = applying(state, to: cards[index])
            } else {
                var card = AccountCard(
                    key: key,
                    label: credential.label ?? "조직 \(credential.orgId.prefix(8))"
                )
                card = applying(state, to: card)
                cards.append(card)
            }
        }

        // 별칭은 소스가 갱신되거나 쿠키를 다시 저장해도 유지한다.
        for index in cards.indices {
            if let label = labelOverrides[cards[index].key.storageID],
               !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                cards[index].label = label
            }
        }
        return sorted(cards)
    }

    static func codexCards(
        usage: CodexUsageData?,
        error: String?,
        fetchedAt: Date?,
        isLoading: Bool,
        isInstalled: Bool,
        orcaLabel: String?
    ) -> [AccountCard] {
        guard isInstalled || usage != nil else { return [] }
        return [
            AccountCard(
                key: .localCodex,
                label: orcaLabel ?? "Codex 로그인",
                isActive: true,
                rows: usage?.displayLimits ?? [],
                planLabel: usage?.planLabel,
                source: usage == nil ? nil : .codexCLI,
                fetchedAt: fetchedAt,
                isLoading: isLoading,
                error: error,
                isUnlimited: usage?.isUnlimited ?? false
            ),
        ]
    }

    /// 모델 그룹마다 카드 하나. 그룹끼리는 쿼터가 독립이라 한 카드로 합치면
    /// 한쪽이 바닥나도 다른 쪽 숫자에 묻힌다. 순서는 CLI가 준 그대로 둔다.
    static func antigravityCards(
        usage: AntigravityUsageData?,
        error: String?,
        fetchedAt: Date?,
        isLoading: Bool,
        isInstalled: Bool
    ) -> [AccountCard] {
        guard isInstalled || usage != nil else { return [] }
        guard let usage else {
            // 아직 응답이 없으면 상태(로딩·오류)를 보여줄 자리 하나만 둔다.
            return [
                AccountCard(
                    key: .antigravity(group: "pending"),
                    label: "Antigravity 로그인",
                    isActive: true,
                    isLoading: isLoading,
                    error: error
                ),
            ]
        }
        return usage.groups.enumerated().map { index, group in
            AccountCard(
                key: .antigravity(group: group.id),
                label: group.shortName,
                isActive: true,
                rows: group.rows,
                source: .antigravityCLI,
                fetchedAt: fetchedAt,
                isLoading: isLoading,
                // 실패해도 지난 값은 남긴다. 오류는 한 번만 보이면 된다.
                error: index == 0 ? error : nil
            )
        }
    }

    /// Antigravity는 메뉴바에서 한 칸만 쓴다. 그룹마다 막대 묶음을 세우면 계정이
    /// 둘인 것처럼 읽히기 때문이다. 첫 그룹(Gemini)이 5시간·주간 줄을 차지하고,
    /// 나머지 그룹은 비어 있던 셋째 줄에 가장 높은 한도 하나로 들어간다.
    static func antigravityMenuBarEntry(cards: [AccountCard]) -> MenuBarEntry? {
        guard let primary = cards.first(where: { !$0.rows.isEmpty }) else { return nil }

        var bars = primary.menuBarBars.filter { $0.window != .modelWeekly }
        let secondary = cards
            .filter { $0.key != primary.key }
            .compactMap { card -> MenuBarBar? in
                guard let binding = card.rows.max(by: { $0.metric.utilization < $1.metric.utilization }) else {
                    return nil
                }
                return MenuBarBar(
                    window: .modelWeekly,
                    name: card.label,
                    percent: Int(binding.metric.utilization.rounded())
                )
            }
            .max { $0.percent < $1.percent }
        if let secondary { bars.append(secondary) }

        return MenuBarEntry(
            provider: .antigravity,
            accounts: [MenuBarAccount(label: primary.label, bars: bars)]
        )
    }

    /// 쿠키 결과가 있으면 그 계정의 표시 데이터를 승격한다.
    /// 쿠키 호출이 실패하면 Orca 행을 남겨두고 오류만 덧붙인다.
    private static func applying(_ state: CookieState, to card: AccountCard) -> AccountCard {
        var card = card
        if let usage = state.usage {
            card.rows = usage.rows
            card.source = .cookie
            card.fetchedAt = state.fetchedAt
        }
        if let error = state.error {
            card.error = error
        }
        card.isLoading = card.isLoading || state.isLoading
        return card
    }

    /// 활성 계정이 앞, 나머지는 라벨 순. 순서가 흔들리면 메뉴바 숫자 위치가 바뀐다.
    private static func sorted(_ cards: [AccountCard]) -> [AccountCard] {
        cards.sorted { lhs, rhs in
            if lhs.isActive != rhs.isActive { return lhs.isActive }
            return lhs.label.localizedCaseInsensitiveCompare(rhs.label) == .orderedAscending
        }
    }
}
