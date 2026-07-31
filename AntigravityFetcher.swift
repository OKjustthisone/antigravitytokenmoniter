import Foundation

public struct QuotaInfo: Codable {
    public let remainingFraction: Double?
    public let resetTime: String?
}

public struct ModelOrAlias: Codable {
    public let model: String?
}

public struct ModelConfig: Codable {
    public let label: String?
    public let modelOrAlias: ModelOrAlias?
    public let quotaInfo: QuotaInfo?
    public let modelId: String?
}

public struct DefaultOverrideModelConfig: Codable {
    public let modelOrAlias: ModelOrAlias?
}

public struct UserTier: Codable {
    public let id: String?
    public let name: String?
    public let description: String?
}

public struct CascadeModelConfigData: Codable {
    public let clientModelConfigs: [ModelConfig]?
    public let defaultOverrideModelConfig: DefaultOverrideModelConfig?
}

public struct UserStatusData: Codable {
    // Kept for older Antigravity versions.
    public let modelConfigs: [ModelConfig]?
    public let defaultOverrideModelConfig: DefaultOverrideModelConfig?
    // Current versions put model configuration under this field.
    public let cascadeModelConfigData: CascadeModelConfigData?
    public let userTier: UserTier?
}

public struct GetUserStatusResponse: Codable {
    public let userStatus: UserStatusData?
}

public struct QuotaBucket: Codable {
    public let bucketId: String?
    public let displayName: String?
    public let description: String?
    public let window: String?
    public let remainingFraction: Double?
    public let resetTime: String?

    public var remainingPercentage: Double? {
        guard let fraction = remainingFraction, fraction.isFinite else { return nil }
        return max(0, min(100, fraction * 100))
    }
}

public struct QuotaGroup: Codable {
    public let displayName: String?
    public let description: String?
    public let buckets: [QuotaBucket]?
}

private struct QuotaSummaryData: Codable {
    let groups: [QuotaGroup]?
}

private struct QuotaSummaryResponse: Codable {
    let response: QuotaSummaryData?
}

public struct ParsedUsageData {
    public var selectedModelName: String = "Gemini 3.6 Flash (High)"
    public var usagePercentage: Double = 0.0
    public var remainingPercentage: Double = 100.0
    public var resetTimeString: String = "未知"
    public var resetCountdownString: String = "未知"
    public var resetDate: Date?

    public var userTierName: String = "Google AI Pro"
    public var todayTokenCount: Int = 0
    public var todayStepCount: Int = 0

    // These values now come from RetrieveUserQuotaSummary, not calendar math.
    public var quotaGroups: [QuotaGroup] = []

    // Kept as compatibility values for callers that used the previous model.
    public var weeklyRemainingPercentage: Double = 100.0
    public var weeklyResetCountdownString: String = "未知"
    public var allModels: [ModelConfig] = []
}

public enum FetchUsageError: Error, CustomStringConvertible {
    case noLanguageServer
    case requestFailed(String)
    case unexpectedHTTPStatus(Int, Int)
    case invalidResponse(String)
    case noQuotaModels
    case noQuotaGroups

    public var description: String {
        switch self {
        case .noLanguageServer:
            return "未找到 Antigravity Language Server"
        case .requestFailed(let message):
            return "本地接口请求失败：\(message)"
        case .unexpectedHTTPStatus(let status, let port):
            return "接口返回 HTTP \(status)（端口 \(port)）"
        case .invalidResponse(let message):
            return "接口数据解析失败：\(message)"
        case .noQuotaModels:
            return "接口返回成功，但没有找到模型额度数据"
        case .noQuotaGroups:
            return "未找到 Gemini、Claude and GPT 的周额度数据"
        }
    }
}

private final class UnsafeSSLDelegate: NSObject, URLSessionDelegate {
    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let serverTrust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: serverTrust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}

public final class AntigravityFetcher {
    private let sslDelegate = UnsafeSSLDelegate()
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 5.0
        return URLSession(configuration: config, delegate: sslDelegate, delegateQueue: OperationQueue())
    }()

    public init() {}

    private func getLanguageServerServers() -> [(pid: String, csrfToken: String, ports: [Int])] {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/ps")
        task.arguments = ["-axo", "pid=,command="]
        let pipe = Pipe()
        task.standardOutput = pipe

        do {
            try task.run()
        } catch {
            return []
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard let output = String(data: data, encoding: .utf8) else { return [] }

        var results: [(pid: String, csrfToken: String, ports: [Int])] = []
        for line in output.components(separatedBy: "\n") {
            guard line.contains("language_server"), line.contains("--csrf_token") else { continue }
            let parts = line.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            guard let pid = parts.first else { continue }
            guard let range = line.range(of: "--csrf_token\\s+([^\\s]+)", options: .regularExpression) else { continue }

            let tokenParts = String(line[range]).components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            guard tokenParts.count >= 2 else { continue }
            let csrfToken = tokenParts[1]

            var ports: [Int] = []
            let lsofTask = Process()
            lsofTask.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
            lsofTask.arguments = ["-a", "-i4", "-p", pid, "-F", "n"]
            let lsofPipe = Pipe()
            lsofTask.standardOutput = lsofPipe

            if (try? lsofTask.run()) != nil {
                let lsofData = lsofPipe.fileHandleForReading.readDataToEndOfFile()
                lsofTask.waitUntilExit()
                if let lsofOutput = String(data: lsofData, encoding: .utf8) {
                    for lsofLine in lsofOutput.components(separatedBy: "\n") {
                        guard lsofLine.hasPrefix("n"), lsofLine.contains(":") else { continue }
                        if let port = Int(lsofLine.components(separatedBy: ":").last ?? ""), !ports.contains(port) {
                            ports.append(port)
                        }
                    }
                }
            }

            // Fallbacks are only used when a version hides its listener from lsof.
            for fallback in [55950, 55951, 58421, 58422] where !ports.contains(fallback) {
                ports.append(fallback)
            }
            results.append((pid: pid, csrfToken: csrfToken, ports: ports))
        }
        return results
    }

    private func request(path: String, port: Int, csrfToken: String) async throws -> (Data, HTTPURLResponse) {
        guard let url = URL(string: "https://127.0.0.1:\(port)\(path)") else {
            throw FetchUsageError.requestFailed("无效接口地址")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(csrfToken, forHTTPHeaderField: "x-codeium-csrf-token")
        request.httpBody = Data("{}".utf8)

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw FetchUsageError.requestFailed("接口没有返回 HTTP 响应")
        }
        return (data, httpResponse)
    }

    public func fetchUsage(completion: @escaping (Result<ParsedUsageData, FetchUsageError>) -> Void) {
        Task {
            let servers = getLanguageServerServers()
            guard !servers.isEmpty else {
                completion(.failure(.noLanguageServer))
                return
            }

            var userStatusData: Data?
            var quotaSummaryData: Data?
            var lastError: FetchUsageError?

            serverLoop: for server in servers {
                for port in server.ports {
                    do {
                        let (statusData, statusResponse) = try await request(
                            path: "/exa.language_server_pb.LanguageServerService/GetUserStatus",
                            port: port,
                            csrfToken: server.csrfToken
                        )
                        guard statusResponse.statusCode == 200 else {
                            lastError = .unexpectedHTTPStatus(statusResponse.statusCode, port)
                            continue
                        }

                        let (summaryData, summaryResponse) = try await request(
                            path: "/exa.language_server_pb.LanguageServerService/RetrieveUserQuotaSummary",
                            port: port,
                            csrfToken: server.csrfToken
                        )
                        guard summaryResponse.statusCode == 200 else {
                            lastError = .unexpectedHTTPStatus(summaryResponse.statusCode, port)
                            continue
                        }

                        userStatusData = statusData
                        quotaSummaryData = summaryData
                        break serverLoop
                    } catch let error as FetchUsageError {
                        lastError = error
                    } catch let error as NSError {
                        lastError = .requestFailed("端口 \(port)：\(error.localizedDescription)")
                    }
                }
            }

            guard let userData = userStatusData, let summaryData = quotaSummaryData else {
                completion(.failure(lastError ?? .requestFailed("没有可用的额度接口")))
                return
            }

            do {
                let decoder = JSONDecoder()
                let userResponse = try decoder.decode(GetUserStatusResponse.self, from: userData)
                let quotaResponse = try decoder.decode(QuotaSummaryResponse.self, from: summaryData)
                guard let userStatus = userResponse.userStatus else {
                    completion(.failure(.invalidResponse("缺少 userStatus")))
                    return
                }

                var parsed = ParsedUsageData()
                let (todayTokens, todaySteps) = calculateTodayTokensFast()
                parsed.todayTokenCount = todayTokens
                parsed.todayStepCount = todaySteps

                if let tier = userStatus.userTier?.name, !tier.isEmpty {
                    parsed.userTierName = tier
                }

                let cascadeData = userStatus.cascadeModelConfigData
                let configs = cascadeData?.clientModelConfigs ?? userStatus.modelConfigs ?? []
                parsed.allModels = configs

                let defaultConfig = cascadeData?.defaultOverrideModelConfig ?? userStatus.defaultOverrideModelConfig
                let defaultModelCode = defaultConfig?.modelOrAlias?.model
                var targetModel = defaultModelCode.flatMap { code in
                    configs.first(where: { $0.modelOrAlias?.model == code })
                }
                if targetModel == nil {
                    targetModel = configs.first(where: { $0.quotaInfo != nil }) ?? configs.first
                }

                guard let model = targetModel else {
                    completion(.failure(.noQuotaModels))
                    return
                }
                parsed.selectedModelName = model.label ?? "Gemini"
                if let quota = model.quotaInfo, let fraction = quota.remainingFraction {
                    parsed.remainingPercentage = max(0, min(100, fraction * 100))
                    parsed.usagePercentage = 100 - parsed.remainingPercentage
                    parsed.resetTimeString = quota.resetTime ?? "未知"
                    parsed.resetDate = Self.parseISODate(quota.resetTime)
                    parsed.resetCountdownString = Self.countdown(to: parsed.resetDate)
                }

                let allGroups = quotaResponse.response?.groups ?? []
                parsed.quotaGroups = allGroups.filter { group in
                    let name = (group.displayName ?? "").lowercased()
                    return name.contains("gemini") || name.contains("claude") || name.contains("gpt")
                }
                guard !parsed.quotaGroups.isEmpty else {
                    completion(.failure(.noQuotaGroups))
                    return
                }

                if let weeklyBucket = parsed.quotaGroups
                    .first(where: { ($0.displayName ?? "").lowercased().contains("gemini") })?.buckets?
                    .first(where: { $0.window == "weekly" }) {
                    parsed.weeklyRemainingPercentage = weeklyBucket.remainingPercentage ?? 100
                    parsed.weeklyResetCountdownString = Self.countdown(to: Self.parseISODate(weeklyBucket.resetTime))
                }

                completion(.success(parsed))
            } catch {
                completion(.failure(.invalidResponse(error.localizedDescription)))
            }
        }
    }

    public static func parseISODate(_ value: String?) -> Date? {
        guard let value else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    public static func countdown(to date: Date?) -> String {
        guard let date else { return "未知" }
        let seconds = Int(date.timeIntervalSinceNow)
        guard seconds > 0 else { return "已重置" }
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3_600
        let minutes = (seconds % 3_600) / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        return "\(max(1, minutes))m"
    }

    public static func absoluteResetTime(_ value: String?) -> String {
        guard let date = parseISODate(value) else { return "重置时间未知" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter.string(from: date)
    }

    private func calculateTodayTokensFast() -> (tokens: Int, steps: Int) {
        let fileManager = FileManager.default
        let brainDirectory = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity/brain", isDirectory: true)
        guard let folders = try? fileManager.contentsOfDirectory(atPath: brainDirectory.path) else {
            return (0, 0)
        }

        let calendar = Calendar.current
        let today = calendar.dateComponents([.year, .month, .day], from: Date())
        var promptCharacters = 0
        var responseCharacters = 0
        var steps = 0

        for folder in folders {
            let path = brainDirectory
                .appendingPathComponent(folder)
                .appendingPathComponent(".system_generated/logs/transcript.jsonl")
            guard let content = try? String(contentsOf: path, encoding: .utf8) else { continue }

            for line in content.split(separator: "\n") {
                guard let lineData = line.data(using: .utf8),
                      let json = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                      let createdAt = json["created_at"] as? String,
                      let date = Self.parseISODate(createdAt) else { continue }
                let parts = calendar.dateComponents([.year, .month, .day], from: date)
                guard parts.year == today.year, parts.month == today.month, parts.day == today.day else { continue }

                steps += 1
                let contentLength = (json["content"] as? String)?.count ?? 0
                let thinkingLength = (json["thinking"] as? String)?.count ?? 0
                if (json["source"] as? String)?.contains("USER") == true {
                    promptCharacters += contentLength + thinkingLength
                } else {
                    responseCharacters += contentLength + thinkingLength
                }
            }
        }

        let estimatedTokens = Int(Double(promptCharacters + responseCharacters) / 3.5)
        return (estimatedTokens, steps)
    }
}
