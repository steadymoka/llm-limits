import SwiftUI

/// Antigravity의 보조 모델 그룹(Claude and GPT). 계정 카드처럼 그리면 계정이
/// 하나 더 있는 듯 읽혀, 그룹 하나를 한 줄로 압축하고 5시간·주간을 작은 막대
/// 두 개로 나란히 둔다. 리셋 시각은 줄에 올리지 않고 툴팁으로 넘긴다.
struct AntigravityCompactView: View {
    let cards: [AccountCard]

    var body: some View {
        let groups = cards.filter { !$0.rows.isEmpty }

        VStack(alignment: .leading, spacing: 3) {
            if groups.isEmpty {
                if cards.contains(where: \.isLoading) {
                    InlineLoading()
                } else if let error = cards.compactMap(\.error).first {
                    InlineStatus(message: error, color: .red)
                }
            } else {
                ForEach(groups) { card in
                    AntigravityGroupLine(card: card)
                }
                // 지난 값 위에 얹힌 갱신 실패. 숫자는 남기고 사정만 알린다.
                if let error = cards.compactMap(\.error).first {
                    InlineStatus(message: error, color: .red)
                        .padding(.top, 2)
                }
            }
        }
    }
}

struct AntigravityGroupLine: View {
    let card: AccountCard

    private static let windows: [MenuBarWindow] = [.session, .weekly]

    var body: some View {
        HStack(spacing: 10) {
            Text(card.label)
                .font(.system(size: 10.5, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            ForEach(Self.windows, id: \.self) { window in
                AntigravityWindowCell(
                    name: window == .session ? "5H" : "주간",
                    row: card.rows.first { $0.menuBarWindow == window }
                )
            }
        }
        .padding(.horizontal, 7)
        .frame(height: 18)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .help(tooltip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tooltip)
    }

    private var tooltip: String {
        let parts = card.rows.map { row -> String in
            let percent = Int(row.metric.utilization.rounded())
            let reset = row.metric.resetsAtFormatted
            return reset.isEmpty
                ? "\(row.title) \(percent)% (아직 시작 전)"
                : "\(row.title) \(percent)% · \(reset) 리셋"
        }
        return "\(card.label) — " + parts.joined(separator: ", ")
    }

    #if DEBUG
    var tooltipForTesting: String { tooltip }
    #endif
}

private struct AntigravityWindowCell: View {
    let name: String
    let row: UsageRow?

    private static let barWidth: CGFloat = 26

    private var utilization: Double {
        min(max(row?.metric.utilization ?? 0, 0), 100)
    }

    var body: some View {
        let color = UsageRowView.color(for: utilization)

        HStack(spacing: 4) {
            Text(name)
                .font(.system(size: 8, weight: .semibold, design: .monospaced))
                .foregroundStyle(.tertiary)

            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.18))
                if utilization > 0 {
                    // 1%도 흔적은 남겨야 "쓴 적 없음"과 구분된다.
                    Capsule()
                        .fill(color)
                        .frame(width: max(Self.barWidth * utilization / 100, 2))
                }
            }
            .frame(width: Self.barWidth, height: 3)

            Text(row == nil ? "–" : "\(Int(utilization.rounded()))%")
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(row == nil ? Color.secondary : color)
                .frame(width: 28, alignment: .trailing)
        }
    }
}
