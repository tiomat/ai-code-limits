import Foundation

func result<T>(_ operation: () async throws -> T) async -> Result<T, Error> {
  do { return .success(try await operation()) } catch { return .failure(error) }
}

/// Один параллельный опрос всех провайдеров. Возвращает и успешные снапшоты,
/// и ошибки: провайдер, который не ответил, не должен прятать остальные.
func fetchAllProviders() async -> (
  snapshots: [Provider: ProviderSnapshot], errors: [Provider: Error]
) {
  async let modelark = result { try await ModelArkReader.fetch() }
  async let go = result { try await OpenCodeReader.fetch() }
  async let qwen = result { try await QwenReader.fetch() }
  let results = await [Provider.modelark: modelark, Provider.go: go, Provider.qwen: qwen]

  var snapshots: [Provider: ProviderSnapshot] = [:]
  var errors: [Provider: Error] = [:]
  for (provider, outcome) in results {
    switch outcome {
    case let .success(snapshot): snapshots[provider] = snapshot
    case let .failure(error): errors[provider] = error
    }
  }
  return (snapshots, errors)
}

func usageMessage(_ error: Error) -> String {
  (error as? UsageError)?.errorDescription ?? error.localizedDescription
}

/// То же, что видно в меню, но в стабильном JSON для страницы на телефоне.
/// Никаких cookie и токенов здесь нет — только проценты, окна и время сброса.
func webSnapshotData(
  snapshots: [Provider: ProviderSnapshot],
  errors: [Provider: Error],
  now: Date = Date()
) throws -> Data {
  let formatter = ISO8601DateFormatter()
  formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

  let providers: [[String: Any]] = Provider.allCases.map { provider in
    var item: [String: Any] = [
      "id": provider.webID,
      "name": provider.heading,
      "short": provider.shortTitle,
      "dashboard": provider.dashboard.absoluteString,
    ]

    if let snapshot = snapshots[provider] {
      item["updated_at"] = formatter.string(from: snapshot.timestamp)
      if let workspace = snapshot.usage.workspace, !workspace.isEmpty {
        item["workspace"] = workspace
      }
      item["windows"] = snapshot.usage.windows.map { window in
        let used = window.usedPercent.isFinite ? window.usedPercent : 0
        var entry: [String: Any] = [
          "title": window.title,
          "used_percent": NSDecimalNumber(value: (used * 10).rounded() / 10),
          "remaining_percent": window.remainingPercent,
          "kind": window.kind.webName,
          "level": window.level.webName,
        ]
        if let resetsAt = window.resetsAt {
          entry["resets_at"] = formatter.string(from: resetsAt)
        }
        if let budget = window.dailyBudget, budget.percentPerDay.isFinite {
          entry["daily_budget"] = [
            "percent_per_day": NSDecimalNumber(value: budget.percentPerDay),
            "working_days": budget.workingDays,
            "calendar_days": budget.calendarDays,
          ]
        }
        return entry
      }
    } else {
      item["windows"] = []
    }

    if let error = errors[provider] {
      item["error"] = usageMessage(error)
    }
    return item
  }

  let root: [String: Any] = [
    "schema": 1,
    "generated_at": formatter.string(from: now),
    "providers": providers,
  ]
  // JSONSerialization не принимает NaN/Infinity; проценты выше уже проверены.
  return try JSONSerialization.data(
    withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
  )
}

enum WebSnapshotStore {
  /// Куда приложение кладёт limits.json и откуда его читает Caddy.
  /// Переопределяется AI_CODE_LIMITS_WEB_DIR — удобно для проверки без установки.
  static var directory: URL {
    if let override = ProcessInfo.processInfo.environment["AI_CODE_LIMITS_WEB_DIR"],
       !override.isEmpty {
      return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
    }
    return FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".machine/limits", isDirectory: true)
  }

  @discardableResult
  static func write(
    snapshots: [Provider: ProviderSnapshot], errors: [Provider: Error]
  ) throws -> URL {
    let directory = directory
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appendingPathComponent("limits.json")
    let data = try webSnapshotData(snapshots: snapshots, errors: errors)
    try data.write(to: url, options: .atomic)
    return url
  }
}

extension Provider {
  var webID: String {
    switch self {
    case .modelark: "modelark"
    case .go: "opencode-go"
    case .qwen: "qwen"
    }
  }
}

extension WindowKind {
  var webName: String {
    switch self {
    case .rolling: "rolling"
    case .weekly: "weekly"
    case .monthly: "monthly"
    }
  }
}

extension LimitLevel {
  var webName: String {
    switch self {
    case .ok: "ok"
    case .mild: "mild"
    case .warning: "warning"
    case .critical: "critical"
    }
  }
}
