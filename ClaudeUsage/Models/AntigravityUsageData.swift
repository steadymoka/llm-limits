import Foundation

/// `agy usage --json` 응답. 쿼터는 모델 묶음(그룹)마다 따로 돌고,
/// 그룹 안의 모델끼리 5시간·주간 한도를 함께 쓴다.
struct AntigravityUsageEnvelope: Decodable, Equatable {
    let status: String?
    let response: String?
    let error: String?
    let command: Command?

    struct Command: Decodable, Equatable {
        let data: AntigravityUsageData?
    }
}

struct AntigravityUsageData: Decodable, Equatable {
    let groups: [AntigravityQuotaGroup]
}

struct AntigravityQuotaGroup: Decodable, Equatable {
    let name: String
    let description: String?
    let buckets: [AntigravityQuotaBucket]

    /// 메뉴바 툴팁처럼 좁은 자리에 쓰는 이름. "Gemini Models" → "Gemini".
    var shortName: String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        for suffix in [" models", " model"] where trimmed.lowercased().hasSuffix(suffix) {
            return String(trimmed.dropLast(suffix.count))
        }
        return trimmed
    }

    /// 계정 키로 쓸 안정적인 id. 버킷 id가 "gemini-5h"처럼 그룹 접두어를 공유한다.
    var id: String {
        if let bucketId = buckets.first?.id, let dash = bucketId.lastIndex(of: "-") {
            return String(bucketId[..<dash])
        }
        return name.lowercased()
    }

    /// CLI는 주간을 먼저 주지만, 다른 제공자처럼 짧은 창부터 보여야 세로로 같은 줄끼리 읽힌다.
    var rows: [UsageRow] {
        buckets
            .sorted { ($0.windowMinutes ?? .max) < ($1.windowMinutes ?? .max) }
            .map { bucket in
                UsageRow(
                    id: "antigravity:\(bucket.id)",
                    title: bucket.title,
                    metric: bucket.metric,
                    windowMinutes: bucket.windowMinutes
                )
            }
    }
}

struct AntigravityQuotaBucket: Decodable, Equatable {
    let id: String
    let name: String?
    let window: String?
    let remainingFraction: Double
    let resetTime: String?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case window
        case remainingFraction = "remaining_fraction"
        case resetTime = "reset_time"
    }

    var windowMinutes: Int? {
        switch window {
        case "5h": return 300
        case "weekly": return 10_080
        case "daily": return 1_440
        default: return nil
        }
    }

    var title: String {
        switch windowMinutes {
        case 300: return "5시간 세션"
        case 10_080: return "주간"
        case 1_440: return "일간"
        default: return name ?? id
        }
    }

    /// 남은 비율로 오므로 쓴 비율로 뒤집는다. 다른 제공자와 같은 축으로 읽혀야 한다.
    var metric: UsageMetric {
        let remaining = min(max(remainingFraction, 0), 1)
        let used = ((1 - remaining) * 1000).rounded() / 10
        return UsageMetric(utilization: used, resetsAt: resetDate)
    }

    /// 아직 한 번도 쓰지 않은 그룹은 창이 열리지 않아 리셋 시각이 epoch 0으로 온다.
    /// 그 값을 그대로 쓰면 "1970년에 리셋"이 되므로 모르는 것으로 둔다.
    private var resetDate: Date? {
        guard let resetTime, let date = UsageMetric.parseTimestamp(resetTime),
              date.timeIntervalSince1970 > 0 else { return nil }
        return date
    }
}
