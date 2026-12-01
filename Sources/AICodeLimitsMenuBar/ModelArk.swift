import Foundation

/// BytePlus ModelArk Coding Plan (Lite / Pro).
///
/// Квоты (5h / неделя / месяц) отдаёт только консольный API
/// `POST https://console.byteplus.com/api/top/ark/<region>/2024-01-01/GetCodingPlanUsage` —
/// тот же, которым живёт страница `ai.byteplus.com/.../subscription/coding-plan`.
/// Публичный OpenAPI `GetCodingPlanUsage` требует подписи AK/SK (Signature V4),
/// а инференс-ключ `ark-...` консоль не принимает. Поэтому авторизация — как у
/// Qwen: cookie сессии консоли и заголовок `X-Csrf-Token`, значение которого
/// равно cookie `csrfToken`. Cookie берётся из `BYTEPLUS_COOKIE` или файла
/// `~/.config/ai-code-limits/byteplus-cookie` (одна строка Cookie-заголовка).
enum ModelArkReader {
  /// Регион консоли: у международного аккаунта BytePlus это `ap-southeast-1`.
  private static let region = ProcessInfo.processInfo.environment["BYTEPLUS_ARK_REGION"]
    .flatMap { $0.isEmpty ? nil : $0 } ?? "ap-southeast-1"
  private static let usageURL = URL(
    string: "https://console.byteplus.com/api/top/ark/\(region)/2024-01-01/GetCodingPlanUsage"
  )!
  private static let dashboard = URL(
    string: "https://ai.byteplus.com/ark/region:\(region)/subscription/coding-plan"
  )!
  // Консоль отвечает только браузерному User-Agent и проверяет Referer/Origin.
  private static let userAgent =
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36"

  private static let session: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    return URLSession(configuration: configuration)
  }()

  static func fetch() async throws -> ProviderSnapshot {
    let cookie = try cookieHeader()
    let csrf = try csrfToken(in: cookie)
    let root = try envelope(try await call(cookie: cookie, csrf: csrf))
    var windows = [UsageWindow]()
    for quota in quotas(in: root) {
      let percent = number(quota["Percent"]) ?? number(quota["percent"])
      guard let percent else { continue }
      let level = (quota["Level"] as? String) ?? (quota["level"] as? String) ?? ""
      windows.append(UsageWindow(
        title: windowTitle(level),
        usedPercent: min(max(percent, 0), 100),
        resetsAt: reset(quota["ResetTimestamp"] ?? quota["resetTimestamp"] ?? quota["ResetTime"])
      ))
    }
    guard !windows.isEmpty else { throw UsageError.malformed(.modelark, "нет QuotaUsage") }
    windows.sort { windowOrder($0.title) < windowOrder($1.title) }
    return ProviderSnapshot(provider: .modelark, usage: ProviderUsage(windows: windows, workspace: nil))
  }

  static func raw() async throws -> String {
    let cookie = try cookieHeader()
    let csrf = try csrfToken(in: cookie)
    return String(decoding: try await call(cookie: cookie, csrf: csrf), as: UTF8.self)
  }

  // MARK: - Credentials

  private static func cookieFile() -> URL {
    let base = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"]
      .flatMap { $0.isEmpty ? nil : $0 }
      .map(URL.init(fileURLWithPath:))
      ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config")
    return base.appending(path: "ai-code-limits/byteplus-cookie")
  }

  private static func cookieHeader() throws -> String {
    var raw = ProcessInfo.processInfo.environment["BYTEPLUS_COOKIE"] ?? ""
    if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      raw = (try? String(contentsOf: cookieFile(), encoding: .utf8)) ?? ""
    }
    var header = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if header.lowercased().hasPrefix("cookie:") {
      header = String(header.dropFirst("cookie:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    guard !header.isEmpty, header.contains("=") else {
      throw UsageError.noCredentials(
        "BytePlus ModelArk: нет cookie сессии. Войдите на ai.byteplus.com, скопируйте заголовок Cookie "
          + "(DevTools → Network → любой запрос к console.byteplus.com → Request Headers) в "
          + "\(cookieFile().path()) или задайте BYTEPLUS_COOKIE."
      )
    }
    return header
  }

  private static func cookieValue(_ name: String, in header: String) -> String? {
    for pair in header.split(separator: ";") {
      let parts = pair.split(separator: "=", maxSplits: 1)
      guard parts.count == 2 else { continue }
      if parts[0].trimmingCharacters(in: .whitespaces).lowercased() == name.lowercased() {
        return String(parts[1]).trimmingCharacters(in: .whitespaces)
      }
    }
    return nil
  }

  /// Без `csrfToken` из cookie консоль отвечает `InvalidCSRFToken` даже с живой сессией.
  private static func csrfToken(in cookie: String) throws -> String {
    for name in ["csrfToken", "csrf_token", "csrf"] {
      if let token = cookieValue(name, in: cookie), !token.isEmpty { return token }
    }
    throw UsageError.noCredentials(
      "BytePlus ModelArk: в cookie нет csrfToken. Скопируйте заголовок Cookie целиком с console.byteplus.com "
        + "(страница Coding Plan → DevTools → Network) и сохраните заново."
    )
  }

  // MARK: - Console API

  private static func call(cookie: String, csrf: String) async throws -> Data {
    var request = URLRequest(url: usageURL)
    request.httpMethod = "POST"
    request.timeoutInterval = 30
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
    request.setValue(cookie, forHTTPHeaderField: "Cookie")
    request.setValue(csrf, forHTTPHeaderField: "X-Csrf-Token")
    request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
    request.setValue("https://console.byteplus.com", forHTTPHeaderField: "Origin")
    request.setValue(dashboard.absoluteString, forHTTPHeaderField: "Referer")
    request.httpBody = Data("{}".utf8)
    let (data, response) = try await session.data(for: request)
    switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
    case 200: return data
    case 301, 302, 303, 307, 308, 401, 403: throw UsageError.unauthorized(.modelark)
    case let code: throw UsageError.http(.modelark, code)
    }
  }

  // MARK: - Parsing

  private static func envelope(_ data: Data) throws -> [String: Any] {
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      let text = String(decoding: data, as: UTF8.self)
      // Консоль может отдать HTML страницы входа вместо JSON.
      if text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<") {
        throw UsageError.unauthorized(.modelark)
      }
      throw UsageError.malformed(.modelark, "ожидался JSON")
    }
    if let error = (root["ResponseMetadata"] as? [String: Any])?["Error"] as? [String: Any] {
      let code = (error["Code"] as? String) ?? ""
      if code == "InvalidCSRFToken" {
        throw UsageError.noCredentials(
          "BytePlus ModelArk: консоль отклонила CSRF-токен — cookie протух или csrfToken не тот. "
            + "Скопируйте заголовок Cookie заново с console.byteplus.com."
        )
      }
      throw UsageError.unauthorized(.modelark)
    }
    return root
  }

  /// `Result.QuotaUsage[]`: три записи с `Level` ∈ `session` / `weekly` / `monthly`.
  private static func quotas(in root: [String: Any]) -> [[String: Any]] {
    let result = (root["Result"] as? [String: Any]) ?? root
    if let list = result["QuotaUsage"] as? [[String: Any]] { return list }
    for value in result.values {
      if let list = value as? [[String: Any]], list.contains(where: { $0["Level"] != nil || $0["Percent"] != nil }) {
        return list
      }
    }
    return []
  }

  private static func windowTitle(_ level: String) -> String {
    let lowered = level.lowercased()
    if lowered.contains("session") || lowered.contains("5h") || lowered.contains("hour") { return "5h" }
    if lowered.contains("week") { return "Week" }
    if lowered.contains("month") { return "Month" }
    return level.isEmpty ? "Limit" : level.capitalized
  }

  private static func windowOrder(_ title: String) -> Int {
    let lowered = title.lowercased()
    if lowered.contains("5h") { return 0 }
    if lowered.contains("week") { return 1 }
    if lowered.contains("month") { return 2 }
    return 3
  }

  /// `ResetTimestamp` — epoch в секундах; `-1` (сброс неизвестен) даёт nil.
  private static func reset(_ value: Any?) -> Date? {
    if let number = number(value) {
      guard number > 0 else { return nil }
      return Date(timeIntervalSince1970: number > 1_000_000_000_000 ? number / 1000 : number)
    }
    if let text = value as? String { return parseDate(text) }
    return nil
  }

  private static func number(_ value: Any?) -> Double? {
    if let number = value as? NSNumber { return number.doubleValue }
    if let text = value as? String { return Double(text) }
    return nil
  }
}
