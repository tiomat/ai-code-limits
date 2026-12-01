import AppKit
import Foundation

func result<T>(_ operation: () async throws -> T) async -> Result<T, Error> {
  do { return .success(try await operation()) } catch { return .failure(error) }
}

/// Приглушённая, адаптивная к теме палитра. Яркие systemRed/systemOrange плохо
/// читаются в строке меню (особенно на светлой теме), поэтому здесь глубокий
/// кирпичный / янтарный для светлой и мягкий коралл / янтарь для тёмной.
enum StatusPalette {
  nonisolated(unsafe) static let critical = NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
      ? NSColor(srgbRed: 1.00, green: 0.56, blue: 0.52, alpha: 1)
      : NSColor(srgbRed: 0.72, green: 0.17, blue: 0.14, alpha: 1)
  }
  nonisolated(unsafe) static let warning = NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
      ? NSColor(srgbRed: 0.98, green: 0.75, blue: 0.33, alpha: 1)
      : NSColor(srgbRed: 0.70, green: 0.33, blue: 0.05, alpha: 1)
  }
  // Непрозрачный приглушённый серый: secondaryLabelColor полупрозрачный и
  // исчезает на полупрозрачной строке меню, а mild должен читаться.
  nonisolated(unsafe) static let mild = NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
      ? NSColor(srgbRed: 0.62, green: 0.62, blue: 0.67, alpha: 1)
      : NSColor(srgbRed: 0.42, green: 0.42, blue: 0.45, alpha: 1)
  }

  static func color(_ level: LimitLevel) -> NSColor {
    switch level {
    case .ok: return .labelColor
    case .mild: return mild
    case .warning: return warning
    case .critical: return critical
    }
  }
}

/// Иконка SF Symbol, окрашенная в цвет текста: шаблонные изображения в
/// NSImage.draw не наследуют цвет, поэтому тонируем через sourceAtop.
enum RowGlyph {
  static func tinted(_ name: String, pointSize: CGFloat = 9, _ color: NSColor) -> NSImage? {
    let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
    guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
      .withSymbolConfiguration(configuration) else { return nil }
    symbol.isTemplate = true
    return NSImage(size: symbol.size, flipped: false) { rect in
      symbol.draw(in: rect)
      color.set()
      rect.fill(using: .sourceAtop)
      return true
    }
  }
}

/// Компактная строка окна: одна линия «название — остаток — дневной бюджет —
/// сброс» и тонкая шкала под ней. Подробности (рабочие дни, формула) — в
/// tooltip, чтобы не растягивать меню.
final class LimitRowView: NSView {
  private static let width: CGFloat = 310
  private static let height: CGFloat = 46
  private static let horizontalInset: CGFloat = 12

  private let limit: UsageWindow
  private let budget: DailyBudget?

  init(limit: UsageWindow) {
    self.limit = limit
    let budget = limit.dailyBudget
    self.budget = budget
    super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: Self.height))
    toolTip = Self.tooltip(limit, budget)
  }

  required init?(coder: NSCoder) { nil }
  override var isFlipped: Bool { true }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    let remaining = limit.remainingPercent
    let valueAttributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .semibold),
      .foregroundColor: NSColor.labelColor,
    ]
    let detailAttributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
      .foregroundColor: NSColor.secondaryLabelColor,
    ]
    let textY: CGFloat = 9
    let percentX: CGFloat = 112
    limit.title.draw(at: NSPoint(x: Self.horizontalInset, y: textY), withAttributes: valueAttributes)
    // Колонка процента фиксирована: строки в меню не «пляшут» от длины названия.
    let percentText = "\(remaining)%"
    percentText.draw(at: NSPoint(x: percentX, y: textY), withAttributes: valueAttributes)

    // Справа блок «дневной бюджет + сброс». Сброс прижимается к правому краю,
    // бюджет — левее него; если места до процента не хватает, бюджет теряет
    // хвост «/день» (он остаётся в tooltip), но никогда не наезжает на процент.
    var rightEdge = bounds.width - Self.horizontalInset
    if let resetsAt = limit.resetsAt {
      rightEdge = drawRight(Self.resetDescription(resetsAt), icon: "arrow.clockwise",
                            right: rightEdge, y: textY + 1, attributes: detailAttributes) - 12
    }
    if let budget {
      let value = String(format: "≤%.1f%%", budget.percentPerDay)
      let budgetAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
        .foregroundColor: StatusPalette.color(limit.level),
      ]
      let percentEnd = percentX + percentText.size(withAttributes: valueAttributes).width
      let full = value + "/день"
      let width = groupWidth(full, icon: "calendar", attributes: budgetAttributes)
      let text = rightEdge - width >= percentEnd + 10 ? full : value
      drawRight(text, icon: "calendar", right: rightEdge, y: textY + 1, attributes: budgetAttributes)
    }

    let bar = NSRect(x: Self.horizontalInset, y: 32, width: bounds.width - 2 * Self.horizontalInset, height: 6)
    NSColor.tertiaryLabelColor.withAlphaComponent(0.34).setFill()
    NSBezierPath(roundedRect: bar, xRadius: 3, yRadius: 3).fill()
    let width = bar.width * CGFloat(remaining) / 100
    guard width > 0 else { return }
    let colors: [NSColor]
    switch limit.level {
    case .ok: colors = [.systemTeal, .systemCyan]
    case .mild: colors = [StatusPalette.mild, StatusPalette.mild.blended(withFraction: 0.35, of: .white) ?? StatusPalette.mild]
    case .warning: colors = [StatusPalette.warning, StatusPalette.warning.blended(withFraction: 0.35, of: .white) ?? StatusPalette.warning]
    case .critical: colors = [StatusPalette.critical, StatusPalette.critical.blended(withFraction: 0.35, of: .white) ?? StatusPalette.critical]
    }
    NSGradient(colors: colors)!.draw(
      in: NSBezierPath(roundedRect: NSRect(x: bar.minX, y: bar.minY, width: width, height: bar.height),
                       xRadius: 3, yRadius: 3), angle: 0
    )
  }

  /// Рисует «иконка + текст», прижав группу к правому краю. Возвращает левую
  /// границу группы, чтобы следующая надпись встала с отступом от неё.
  private func groupWidth(_ text: String, icon: String,
                          attributes: [NSAttributedString.Key: Any]) -> CGFloat {
    let color = attributes[.foregroundColor] as? NSColor ?? .secondaryLabelColor
    let glyphWidth = (RowGlyph.tinted(icon, color)?.size.width ?? 0) + 3
    return glyphWidth + text.size(withAttributes: attributes).width
  }

  @discardableResult
  private func drawRight(_ text: String, icon: String, right: CGFloat, y: CGFloat,
                         attributes: [NSAttributedString.Key: Any]) -> CGFloat {
    let color = attributes[.foregroundColor] as? NSColor ?? .secondaryLabelColor
    let textSize = text.size(withAttributes: attributes)
    let glyph = RowGlyph.tinted(icon, color)
    let glyphWidth = (glyph?.size.width ?? 0) + (glyph == nil ? 0 : 3)
    let left = right - glyphWidth - textSize.width
    let textLeft = left + glyphWidth
    if let glyph {
      let glyphY = y + (textSize.height - glyph.size.height) / 2
      glyph.draw(in: NSRect(x: left, y: glyphY, width: glyph.size.width, height: glyph.size.height))
    }
    text.draw(at: NSPoint(x: textLeft, y: y), withAttributes: attributes)
    return left
  }

  private static func resetDescription(_ date: Date) -> String {
    let interval = max(0, date.timeIntervalSinceNow)
    let formatter = DateComponentsFormatter()
    // Часы не нужны, когда до сброса дни: «19 д.» короче и не мешает бюджету.
    formatter.allowedUnits = interval >= 2 * 86_400 ? [.day] : interval >= 86_400 ? [.day, .hour] : [.hour, .minute]
    formatter.unitsStyle = .abbreviated
    formatter.maximumUnitCount = 2
    return formatter.string(from: interval) ?? "now"
  }

  private static func tooltip(_ limit: UsageWindow, _ budget: DailyBudget?) -> String {
    var parts = ["\(limit.title): осталось \(limit.remainingPercent)%"]
    if let budget {
      parts.append(String(format: "можно тратить ≤%.1f%% в день", budget.percentPerDay))
      parts.append(budget.workingDays > 0
        ? "рабочих дней до сброса: \(budget.workingDays) из \(budget.calendarDays)"
        : "рабочих дней до сброса не осталось, счёт по \(budget.calendarDays) дн.")
    }
    if let resetsAt = limit.resetsAt {
      parts.append("сброс через \(resetDescription(resetsAt))")
    }
    return parts.joined(separator: " · ")
  }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private var snapshots: [Provider: ProviderSnapshot] = [:]
  private var errors: [Provider: Error] = [:]
  private var fetching = false
  private var refreshTimer: Timer?

  func applicationDidFinishLaunching(_ notification: Notification) {
    statusItem.button?.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
    statusItem.button?.title = "A …  G …  Q …"
    rebuildMenu()
    refresh()
    refreshTimer = Timer.scheduledTimer(
      timeInterval: 120, target: self, selector: #selector(refresh), userInfo: nil, repeats: true
    )
  }

  func applicationWillTerminate(_ notification: Notification) { refreshTimer?.invalidate() }

  @objc private func refresh() {
    guard !fetching else { return }
    fetching = true
    Task { [weak self] in
      async let modelark = result { try await ModelArkReader.fetch() }
      async let go = result { try await OpenCodeReader.fetch() }
      async let qwen = result { try await QwenReader.fetch() }
      let results = await [Provider.modelark: modelark, Provider.go: go, Provider.qwen: qwen]
      await MainActor.run {
        guard let self else { return }
        for (provider, result) in results {
          switch result {
          case let .success(snapshot):
            self.snapshots[provider] = snapshot
            self.errors.removeValue(forKey: provider)
          case let .failure(error): self.errors[provider] = error
          }
        }
        self.fetching = false
        self.rebuildMenu()
      }
    }
  }

  private func rebuildMenu() {
    updateTitle()
    let menu = NSMenu()
    statusItem.menu = menu
    for provider in Provider.allCases {
      let heading = provider.heading
      menu.addItem(withTitle: heading, action: nil, keyEquivalent: "")
      if let snapshot = snapshots[provider] {
        if let workspace = snapshot.usage.workspace, !workspace.isEmpty {
          menu.addItem(withTitle: workspace, action: nil, keyEquivalent: "")
        }
        for limit in snapshot.usage.windows {
          let item = NSMenuItem()
          item.view = LimitRowView(limit: limit)
          menu.addItem(item)
        }
        menu.addItem(withTitle: "Обновлено \(freshness(snapshot.timestamp))", action: nil, keyEquivalent: "")
      } else {
        menu.addItem(withTitle: "Нет данных", action: nil, keyEquivalent: "")
      }
      if let error = errors[provider] {
        let item = menu.addItem(withTitle: message(error), action: nil, keyEquivalent: "")
        item.isEnabled = false
      } else if snapshots[provider] == nil {
        menu.addItem(withTitle: "Загрузка…", action: nil, keyEquivalent: "")
      }
      let openItem = menu.addItem(withTitle: "Открыть \(heading)", action: #selector(openDashboard(_:)), keyEquivalent: "")
      openItem.target = self
      openItem.representedObject = provider
      menu.addItem(.separator())
    }
    menu.addItem(withTitle: "Обновить", action: #selector(refresh), keyEquivalent: "r").target = self
    menu.addItem(withTitle: "Закрыть AI Code Limits", action: #selector(quit), keyEquivalent: "q").target = self
  }

  private func updateTitle() {
    let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
    let title = NSMutableAttributedString()
    func append(_ text: String, _ color: NSColor) {
      title.append(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]))
    }
    for (index, provider) in Provider.allCases.enumerated() {
      if index > 0 { append("  ", .labelColor) }
      guard let snapshot = snapshots[provider] else {
        append("\(provider.shortTitle) —", .labelColor)
        continue
      }
      let windows = snapshot.usage.windows
      // Буква провайдера — по «бюджетным» окнам (не 5h): временный rate-limit
      // не должен красить весь сервис. Если есть только rolling — по нему.
      let durable = windows.filter { $0.kind != .rolling }
      let letterLevel = (durable.isEmpty ? windows : durable).map(\.level).max() ?? .ok
      append(provider.shortTitle, StatusPalette.color(letterLevel))
      append(" ", .labelColor)
      for (windowIndex, window) in windows.enumerated() {
        if windowIndex > 0 { append("·", StatusPalette.mild) }
        append("\(window.remainingPercent)", StatusPalette.color(window.level))
      }
    }
    if !errors.isEmpty { append(" ·!", StatusPalette.warning) }
    statusItem.button?.attributedTitle = title
    statusItem.button?.toolTip = "ModelArk Coding Plan · OpenCode Go · Qwen Token Plan — остаток лимитов, %"
  }

  private func freshness(_ timestamp: Date) -> String {
    Date().timeIntervalSince(timestamp) < 60 ? "только что"
      : RelativeDateTimeFormatter().localizedString(for: timestamp, relativeTo: Date())
  }

  private func message(_ error: Error) -> String {
    (error as? UsageError)?.errorDescription ?? error.localizedDescription
  }

  @objc private func openDashboard(_ sender: NSMenuItem) {
    guard let provider = sender.representedObject as? Provider else { return }
    NSWorkspace.shared.open(provider.dashboard)
  }
  @objc private func quit() { NSApplication.shared.terminate(nil) }
}
