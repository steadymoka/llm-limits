import Foundation

enum AntigravityUsageClientError: LocalizedError, Equatable {
    case launchFailed
    case timedOut
    case unavailable
    case server(String?)

    var errorDescription: String? {
        switch self {
        case .launchFailed:
            return "Antigravity CLI를 실행할 수 없습니다"
        case .timedOut:
            return "Antigravity 응답 시간이 초과되었습니다"
        case .unavailable:
            return "Antigravity 사용량 응답을 확인할 수 없습니다"
        case .server(let message):
            let normalized = (message ?? "").lowercased()
            if normalized.contains("login") || normalized.contains("sign in")
                || normalized.contains("unauthenticated") || normalized.contains("not authenticated") {
                return "Antigravity에 로그인이 필요합니다"
            }
            guard let message, !message.isEmpty else {
                return "Antigravity 사용량을 불러오지 못했습니다"
            }
            return String(message.prefix(140))
        }
    }
}

enum AntigravityUsageClient {
    /// `agy usage`는 서버에 물어보느라 몇 초 걸린다. 넉넉히 기다린다.
    static let defaultTimeoutSeconds: UInt64 = 20

    static func executableURL() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ExecutableLocator.find("agy", extraPaths: [
            "\(home)/.local/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
        ])
    }

    static func fetchUsage(
        using executableURL: URL,
        timeoutSeconds: UInt64 = defaultTimeoutSeconds
    ) async throws -> AntigravityUsageData {
        let process = Process()
        let outputPipe = Pipe()

        process.executableURL = executableURL
        process.arguments = ["usage", "--json"]
        // stdin을 막아두지 않으면 CLI가 입력을 기다릴 수 있다.
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outputPipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            throw AntigravityUsageClientError.launchFailed
        }

        let controller = ManagedProcess(process: process)

        return try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: AntigravityUsageData.self) { group in
                group.addTask {
                    let data = try await readAll(from: outputPipe.fileHandleForReading)
                    return try decode(data)
                }
                group.addTask {
                    try await Task.sleep(nanoseconds: timeoutSeconds * 1_000_000_000)
                    controller.stop()
                    throw AntigravityUsageClientError.timedOut
                }

                do {
                    guard let usage = try await group.next() else {
                        throw AntigravityUsageClientError.unavailable
                    }
                    controller.stop()
                    group.cancelAll()
                    return usage
                } catch {
                    controller.stop()
                    group.cancelAll()
                    throw error
                }
            }
        } onCancel: {
            controller.stop()
        }
    }

    static func decode(_ data: Data) throws -> AntigravityUsageData {
        guard !data.isEmpty else { throw AntigravityUsageClientError.unavailable }
        guard let envelope = try? JSONDecoder().decode(AntigravityUsageEnvelope.self, from: data) else {
            // --json을 줬어도 로그인 안내 같은 평문이 올 수 있다.
            throw AntigravityUsageClientError.server(firstMeaningfulLine(in: data))
        }
        if let status = envelope.status, status.uppercased() != "SUCCESS" {
            throw AntigravityUsageClientError.server(envelope.error ?? envelope.response)
        }
        guard let usage = envelope.command?.data, !usage.groups.isEmpty else {
            throw AntigravityUsageClientError.unavailable
        }
        return usage
    }

    private static func readAll(from handle: FileHandle) async throws -> Data {
        var data = Data()
        for try await byte in handle.bytes {
            try Task.checkCancellation()
            data.append(byte)
        }
        return data
    }

    private static func firstMeaningfulLine(in data: Data) -> String? {
        let text = String(decoding: data, as: UTF8.self)
        guard let line = text
            .split(separator: "\n")
            .map({ $0.trimmingCharacters(in: .whitespaces) })
            .first(where: { !$0.isEmpty })
        else { return nil }
        return String(line.prefix(140))
    }
}
