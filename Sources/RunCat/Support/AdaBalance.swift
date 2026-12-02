import Combine
import Foundation

struct AdaBalanceSnapshot: Codable, Equatable {
    var planName: String?
    var usedUSD: Double?
    var limitUSD: Double?
    var remainingUSD: Double?
    var todayUsedUSD: Double?
    var fiveHourEnabled: Bool?
    var fiveHourUsedUSD: Double?
    var fiveHourLimitUSD: Double?
    var updatedAt: Date
    var isStale: Bool

    var remainingDisplay: String {
        guard let remainingUSD else { return "—" }
        let value = USDollars.string(max(0, remainingUSD))
        return isStale ? "~\(value)" : value
    }

    var footerText: String {
        var parts = ["ADA"]
        if let usedUSD, let limitUSD {
            parts.append("已用：\(USDollars.compact(usedUSD)) / \(USDollars.compact(limitUSD))")
        }
        if let todayUsedUSD {
            parts.append("今日：\(USDollars.string(todayUsedUSD))")
        }
        return parts.joined(separator: "    ")
    }

    var footerHelp: String {
        var parts = [footerText]
        if fiveHourEnabled != false,
           let fiveHourUsedUSD,
           let fiveHourLimitUSD {
            parts.append("5h：\(USDollars.compact(fiveHourUsedUSD)) / \(USDollars.compact(fiveHourLimitUSD))")
        }
        return parts.joined(separator: "    ")
    }
}

struct AdaBalanceConfiguration {
    let url: URL
    let token: String?
    let tokenFile: URL?
    let tokenKey: String
    let refreshInterval: TimeInterval
}

enum AdaBalanceConfigurationLoader {
    private struct FileConfig: Decodable {
        struct Section: Decodable {
            let url: String?
            let token: String?
            let tokenFile: String?
            let tokenKey: String?
            let refreshIntervalSeconds: Double?
        }

        let adaBalance: Section?
    }

    static func load(environment: [String: String] = ProcessInfo.processInfo.environment) -> AdaBalanceConfiguration? {
        let file = loadConfigFile(environment: environment)
        let section = file?.section

        let urlString = nonEmpty(environment["RUNCAT_ADA_BALANCE_URL"]) ?? nonEmpty(section?.url)
        guard let urlString,
              let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              url.host != nil else {
            return nil
        }

        let token = nonEmpty(environment["RUNCAT_ADA_BALANCE_TOKEN"]) ?? nonEmpty(section?.token)
        let tokenFileValue = nonEmpty(environment["RUNCAT_ADA_BALANCE_TOKEN_FILE"])
            ?? nonEmpty(section?.tokenFile)
        let tokenFile = resolveTokenFile(
            tokenFileValue,
            relativeTo: file?.url.deletingLastPathComponent()
        ) ?? defaultTokenFile
        let tokenKey = nonEmpty(environment["RUNCAT_ADA_BALANCE_TOKEN_KEY"])
            ?? nonEmpty(section?.tokenKey)
            ?? "apiToken"
        let interval = environment["RUNCAT_ADA_BALANCE_REFRESH_SECONDS"].flatMap(Double.init)
            ?? section?.refreshIntervalSeconds
            ?? 300

        return AdaBalanceConfiguration(
            url: url,
            token: token,
            tokenFile: tokenFile,
            tokenKey: tokenKey,
            refreshInterval: min(max(interval, 30), 3600)
        )
    }

    private static func loadConfigFile(
        environment: [String: String]
    ) -> (section: FileConfig.Section, url: URL)? {
        let candidates: [URL]
        if let path = nonEmpty(environment["RUNCAT_CONFIG"]) {
            candidates = [URL(fileURLWithPath: NSString(string: path).expandingTildeInPath)]
        } else {
            candidates = defaultConfigURLs
        }

        for url in candidates {
            guard let data = try? Data(contentsOf: url),
                  let config = try? JSONDecoder().decode(FileConfig.self, from: data),
                  let section = config.adaBalance else {
                continue
            }
            return (section, url)
        }
        return nil
    }

    private static var defaultConfigURLs: [URL] {
        let fileManager = FileManager.default
        let support = (fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser)
            .appendingPathComponent("RunCat", isDirectory: true)
            .appendingPathComponent("config.json")
        let home = fileManager.homeDirectoryForCurrentUser
        return [
            support,
            home.appendingPathComponent(".config", isDirectory: true)
                .appendingPathComponent("runcat", isDirectory: true)
                .appendingPathComponent("config.json"),
            home.appendingPathComponent(".runcat.json")
        ]
    }

    private static var defaultTokenFile: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".ada-cli", isDirectory: true)
            .appendingPathComponent("config.json")
    }

    private static func resolveTokenFile(_ value: String?, relativeTo directory: URL?) -> URL? {
        guard let value = nonEmpty(value) else { return nil }
        let expanded = NSString(string: value).expandingTildeInPath
        if expanded.hasPrefix("/") {
            return URL(fileURLWithPath: expanded)
        }
        if let directory {
            return directory.appendingPathComponent(expanded)
        }
        return URL(fileURLWithPath: expanded)
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

@MainActor
final class AdaBalanceStore: ObservableObject {
    let configuration: AdaBalanceConfiguration

    @Published private(set) var balance: AdaBalanceSnapshot?
    @Published private(set) var lastError: String?

    private let session: URLSession
    private var timer: Timer?
    private var isRefreshing = false

    init(configuration: AdaBalanceConfiguration) {
        self.configuration = configuration

        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.timeoutIntervalForRequest = 8
        sessionConfiguration.timeoutIntervalForResource = 10
        sessionConfiguration.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: sessionConfiguration)

        loadCache()
    }

    func start() {
        guard timer == nil else { return }
        Task { await refresh() }

        let timer = Timer(timeInterval: configuration.refreshInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.refresh()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func refreshIfNeeded() {
        if let balance, Date().timeIntervalSince(balance.updatedAt) < 60 {
            return
        }
        Task { await refresh() }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        guard let token = readToken() else {
            lastError = "未找到 Ada token"
            markStale()
            return
        }

        var request = URLRequest(url: configuration.url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        do {
            let (data, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                lastError = "非 HTTP 响应"
                markStale()
                return
            }
            guard (200..<300).contains(httpResponse.statusCode) else {
                lastError = "HTTP \(httpResponse.statusCode)"
                markStale()
                return
            }

            let payload = try JSONDecoder().decode(QuotaResponse.self, from: data)
            guard payload.success != false,
                  let quota = payload.data,
                  let snapshot = quota.snapshot(now: Date()) else {
                lastError = "响应缺少额度字段"
                markStale()
                return
            }

            balance = snapshot
            lastError = nil
            saveCache(snapshot)
        } catch {
            lastError = (error as? URLError)?.localizedDescription ?? error.localizedDescription
            markStale()
        }
    }

    var diagnosticSummary: String {
        let host = configuration.url.host ?? "-"
        let value = balance?.remainingDisplay ?? "nil"
        let error = lastError ?? "-"
        return "enabled host=\(host) value=\(value) error=\(error)"
    }

    var statusText: String {
        guard balance == nil else { return "" }
        guard let lastError else { return "同步中…" }
        return lastError.contains("token") ? "未找到 token" : "同步失败"
    }

    private func markStale() {
        guard var cached = balance else { return }
        cached.isStale = true
        balance = cached
    }

    private func readToken() -> String? {
        if let token = configuration.token, !token.isEmpty {
            return token
        }
        guard let tokenFile = configuration.tokenFile,
              let data = try? Data(contentsOf: tokenFile),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let value = Self.value(at: configuration.tokenKey, in: object) as? String else {
            return nil
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func value(at keyPath: String, in object: [String: Any]) -> Any? {
        var current: Any = object
        for part in keyPath.split(separator: ".") {
            guard let dictionary = current as? [String: Any],
                  let next = dictionary[String(part)] else {
                return nil
            }
            current = next
        }
        return current
    }

    private var cacheURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        return base
            .appendingPathComponent("RunCat", isDirectory: true)
            .appendingPathComponent("ada-balance-cache.json")
    }

    private func loadCache() {
        guard let data = try? Data(contentsOf: cacheURL),
              let record = try? JSONDecoder().decode(CacheRecord.self, from: data),
              Date().timeIntervalSince(record.savedAt) < 24 * 60 * 60 else {
            return
        }
        var snapshot = record.snapshot
        snapshot.isStale = true
        balance = snapshot
    }

    private func saveCache(_ snapshot: AdaBalanceSnapshot) {
        guard let data = try? JSONEncoder().encode(CacheRecord(savedAt: Date(), snapshot: snapshot)) else {
            return
        }
        let directory = cacheURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: cacheURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cacheURL.path)
    }

    private struct CacheRecord: Codable {
        let savedAt: Date
        let snapshot: AdaBalanceSnapshot
    }

    private struct QuotaResponse: Decodable {
        let success: Bool?
        let data: Quota?
    }

    private struct Quota: Decodable {
        let planName: String?
        let usedUsd: Double?
        let remainingUsd: Double?
        let limitUsd: Double?
        let todayUsedUsd: Double?
        let fiveHourEnabled: Bool?
        let fiveHourUsedUsd: Double?
        let fiveHourLimitUsd: Double?

        func snapshot(now: Date) -> AdaBalanceSnapshot? {
            let remaining = remainingUsd ?? {
                guard let usedUsd, let limitUsd else { return nil }
                return max(0, limitUsd - usedUsd)
            }()

            guard usedUsd != nil || remaining != nil || limitUsd != nil else {
                return nil
            }

            return AdaBalanceSnapshot(
                planName: planName,
                usedUSD: usedUsd,
                limitUSD: limitUsd,
                remainingUSD: remaining,
                todayUsedUSD: todayUsedUsd,
                fiveHourEnabled: fiveHourEnabled,
                fiveHourUsedUSD: fiveHourUsedUsd,
                fiveHourLimitUSD: fiveHourLimitUsd,
                updatedAt: now,
                isStale: false
            )
        }
    }
}

private enum USDollars {
    private static let formatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .currency
        formatter.currencyCode = "USD"
        formatter.currencySymbol = "$"
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter
    }()

    static func string(_ value: Double) -> String {
        formatter.string(from: NSNumber(value: value)) ?? String(format: "$%.2f", value)
    }

    static func compact(_ value: Double) -> String {
        if abs(value.rounded() - value) < 0.005 {
            return String(format: "$%.0f", value)
        }
        return string(value)
    }
}
