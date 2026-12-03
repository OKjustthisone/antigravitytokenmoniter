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
    public var selectedModelName: String = "Gemini Models"
    public var usagePercentage: Double = 0.0
    public var remainingPercentage: Double = 100.0
    public var resetTimeString: String = "未知"
    public var resetCountdownString: String = "未知"
    public var resetDate: Date?

    public var userTierName: String = ""
    public var sourceName: String = "agy CLI"
    public var todayTokenCount: Int = 0
    public var todayStepCount: Int = 0

    // These values come from `agy usage --json` or RetrieveUserQuotaSummary.
    public var quotaGroups: [QuotaGroup] = []

    // Kept as compatibility values for callers that used the previous model.
    public var weeklyRemainingPercentage: Double = 100.0
    public var weeklyResetCountdownString: String = "未知"
    public var allModels: [ModelConfig] = []
}

private struct AgyUsageCLIResponse: Codable {
    let status: String?
    let response: String?
    let error: String?
    let command: AgyUsageCommand?
}

private struct AgyUsageCommand: Codable {
    let name: String?
    let data: AgyUsageData?
}

private struct AgyUsageData: Codable {
    let description: String?
    let groups: [AgyUsageGroup]?
}

private struct AgyUsageGroup: Codable {
    let name: String?
    let description: String?
    let buckets: [AgyUsageBucket]?
}

private struct AgyUsageBucket: Codable {
    let id: String?
    let name: String?
    let description: String?
    let window: String?
    let remainingFraction: Double?
    let resetTime: String?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case description
        case window
        case remainingFraction = "remaining_fraction"
        case resetTime = "reset_time"
    }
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
            return "未找到 agy CLI 或 Antigravity Language Server"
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

    private func findAgyExecutable() -> String? {
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.local/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
            "/usr/bin/agy"
        ]
        for path in candidates where fileManager.isExecutableFile(atPath: path) {
            return path
        }
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = "\(dir)/agy"
                if fileManager.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }
        return nil
    }

    private func runAgyUsage(executablePath: String, timeoutSeconds: TimeInterval = 20) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = ["--log-file", "/dev/null", "usage", "--json"]

        var env = ProcessInfo.processInfo.environment
        if env["HOME"] == nil {
            env["HOME"] = FileManager.default.homeDirectoryForCurrentUser.path
        }
        process.environment = env

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let stdoutLock = NSLock()
        let stderrLock = NSLock()
        var stdoutData = Data()
        var stderrData = Data()

        stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            stdoutLock.lock()
            stdoutData.append(chunk)
            stdoutLock.unlock()
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            stderrLock.lock()
            stderrData.append(chunk)
            stderrLock.unlock()
        }

        let exitSemaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            exitSemaphore.signal()
        }

        do {
            try process.run()
        } catch {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            throw FetchUsageError.requestFailed("无法启动 agy CLI：\(error.localizedDescription)")
        }

        let waitResult = exitSemaphore.wait(timeout: .now() + timeoutSeconds)
        if waitResult == .timedOut {
            if process.isRunning {
                process.terminate()
            }
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            throw FetchUsageError.requestFailed("agy usage 请求超时（\(Int(timeoutSeconds))s）")
        }

        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil
        let remainingOut = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let remainingErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()

        stdoutLock.lock()
        stdoutData.append(remainingOut)
        let finalOut = stdoutData
        stdoutLock.unlock()

        stderrLock.lock()
        stderrData.append(remainingErr)
        let finalErr = stderrData
        stderrLock.unlock()

        guard process.terminationStatus == 0 else {
            let errText = String(data: finalErr, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let outText = String(data: finalOut, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let detail = !errText.isEmpty ? errText : (!outText.isEmpty ? outText : "退出码 \(process.terminationStatus)")
            throw FetchUsageError.requestFailed("agy usage 执行失败：\(detail)")
        }

        return finalOut
    }

    private func decodeAgyUsageResponse(from data: Data) throws -> AgyUsageCLIResponse {
        let decoder = JSONDecoder()
        if let decoded = try? decoder.decode(AgyUsageCLIResponse.self, from: data) {
            return decoded
        }
        if let text = String(data: data, encoding: .utf8),
           let firstBrace = text.firstIndex(of: "{"),
           let lastBrace = text.lastIndex(of: "}"),
           firstBrace <= lastBrace {
            let slice = String(text[firstBrace...lastBrace])
            if let slicedData = slice.data(using: .utf8) {
                return try decoder.decode(AgyUsageCLIResponse.self, from: slicedData)
            }
        }
        throw FetchUsageError.invalidResponse("agy usage 未返回有效 JSON")
    }

    private func fetchUsageViaAgyCLI(executablePath: String) throws -> ParsedUsageData {
        let outputData = try runAgyUsage(executablePath: executablePath)
        let cliResponse = try decodeAgyUsageResponse(from: outputData)

        if let status = cliResponse.status, !status.isEmpty, status.uppercased() != "SUCCESS" {
            let detail = cliResponse.error ?? cliResponse.response ?? status
            throw FetchUsageError.requestFailed("agy usage 返回错误：\(detail)")
        }

        let rawGroups = cliResponse.command?.data?.groups ?? []
        let mappedGroups: [QuotaGroup] = rawGroups.map { group in
            let buckets = (group.buckets ?? []).map { bucket in
                QuotaBucket(
                    bucketId: bucket.id,
                    displayName: bucket.name,
                    description: bucket.description,
                    window: bucket.window,
                    remainingFraction: bucket.remainingFraction,
                    resetTime: bucket.resetTime
                )
            }
            return QuotaGroup(
                displayName: group.name,
                description: group.description,
                buckets: buckets
            )
        }

        let preferredGroups = mappedGroups.filter { group in
            let name = (group.displayName ?? "").lowercased()
            return name.contains("gemini") || name.contains("claude") || name.contains("gpt")
        }
        let quotaGroups = preferredGroups.isEmpty ? mappedGroups : preferredGroups
        guard !quotaGroups.isEmpty else {
            throw FetchUsageError.noQuotaGroups
        }

        var parsed = ParsedUsageData()
        parsed.sourceName = "agy CLI"
        let (todayTokens, todaySteps) = calculateTodayTokensFast()
        parsed.todayTokenCount = todayTokens
        parsed.todayStepCount = todaySteps
        parsed.quotaGroups = quotaGroups

        let geminiGroup = quotaGroups.first { ($0.displayName ?? "").lowercased().contains("gemini") } ?? quotaGroups.first
        parsed.selectedModelName = geminiGroup?.displayName ?? "Gemini Models"

        if let fiveHourBucket = geminiGroup?.buckets?.first(where: { $0.window == "5h" }) ?? geminiGroup?.buckets?.first,
           let remaining = fiveHourBucket.remainingPercentage {
            parsed.remainingPercentage = remaining
            parsed.usagePercentage = 100 - remaining
            parsed.resetTimeString = fiveHourBucket.resetTime ?? "未知"
            let resetDate = Self.parseISODate(fiveHourBucket.resetTime)
            parsed.resetDate = Self.isValidResetDate(resetDate) ? resetDate : nil
            parsed.resetCountdownString = Self.countdown(to: parsed.resetDate)
        }

        if let weeklyBucket = geminiGroup?.buckets?.first(where: { $0.window == "weekly" }) {
            parsed.weeklyRemainingPercentage = weeklyBucket.remainingPercentage ?? 100
            parsed.weeklyResetCountdownString = Self.countdown(to: Self.parseISODate(weeklyBucket.resetTime))
        }

        return parsed
    }

    public func fetchUsage(completion: @escaping (Result<ParsedUsageData, FetchUsageError>) -> Void) {
        Task.detached(priority: .utility) { [self] in
            var cliError: FetchUsageError?

            if let agyPath = self.findAgyExecutable() {
                do {
                    let parsed = try self.fetchUsageViaAgyCLI(executablePath: agyPath)
                    completion(.success(parsed))
                    return
                } catch let error as FetchUsageError {
                    cliError = error
                } catch {
                    cliError = .invalidResponse(error.localizedDescription)
                }
            }

            let servers = self.getLanguageServerServers()
            guard !servers.isEmpty else {
                completion(.failure(cliError ?? .noLanguageServer))
                return
            }

            var userStatusData: Data?
            var quotaSummaryData: Data?
            var lastError: FetchUsageError?

            serverLoop: for server in servers {
                for port in server.ports {
                    do {
                        let (statusData, statusResponse) = try await self.request(
                            path: "/exa.language_server_pb.LanguageServerService/GetUserStatus",
                            port: port,
                            csrfToken: server.csrfToken
                        )
                        guard statusResponse.statusCode == 200 else {
                            lastError = .unexpectedHTTPStatus(statusResponse.statusCode, port)
                            continue
                        }

                        let (summaryData, summaryResponse) = try await self.request(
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
                completion(.failure(cliError ?? lastError ?? .requestFailed("没有可用的额度接口")))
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
                parsed.sourceName = "Antigravity Language Server"
                let (todayTokens, todaySteps) = self.calculateTodayTokensFast()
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

    public static func isValidResetDate(_ date: Date?) -> Bool {
        guard let date else { return false }
        return date.timeIntervalSince1970 > 86_400
    }

    public static func parseISODate(_ value: String?) -> Date? {
        guard let value else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    public static func countdown(to date: Date?) -> String {
        guard isValidResetDate(date), let date else { return "未知" }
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
        let date = parseISODate(value)
        guard isValidResetDate(date), let date else { return "重置时间未知" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter.string(from: date)
    }

    private func calculateTodayTokensFast() -> (tokens: Int, steps: Int) {
        let fileManager = FileManager.default
        let brainDirectories = [
            fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/antigravity/brain", isDirectory: true),
            fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/antigravity-cli/brain", isDirectory: true)
        ]

        let calendar = Calendar.current
        let today = calendar.dateComponents([.year, .month, .day], from: Date())
        var promptCharacters = 0
        var responseCharacters = 0
        var steps = 0

        for brainDirectory in brainDirectories {
            guard let folders = try? fileManager.contentsOfDirectory(atPath: brainDirectory.path) else {
                continue
            }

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
        }

        let estimatedTokens = Int(Double(promptCharacters + responseCharacters) / 3.5)
        return (estimatedTokens, steps)
    }
}
