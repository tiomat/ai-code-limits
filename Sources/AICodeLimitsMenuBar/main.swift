import AppKit
import Foundation

func runSynchronously(_ body: @escaping @Sendable () async -> Int32) -> Never {
  let semaphore = DispatchSemaphore(value: 0)
  nonisolated(unsafe) var code: Int32 = 0
  Task.detached {
    code = await body()
    semaphore.signal()
  }
  semaphore.wait()
  exit(code)
}

func snapshotText(_ snapshot: ProviderSnapshot) -> String {
  let windows = snapshot.usage.windows.map { window in
    let budget = window.dailyBudget.map {
      ", day=\(String(format: "%.1f", $0.percentPerDay))% (work=\($0.workingDays)/\($0.calendarDays) days)"
    } ?? ""
    return "\(window.title): \(window.remainingPercent)% left (used=\(window.usedPercent), reset=\(window.resetsAt?.ISO8601Format() ?? "—")\(budget)"
  }.joined(separator: "; ")
  return "\(snapshot.provider.rawValue): \(windows)"
}

let arguments = CommandLine.arguments
if arguments.contains("--raw") {
  runSynchronously {
    for provider in Provider.allCases {
      let raw = try? await provider.raw()
      print("--- \(provider.heading) ---\n\(raw ?? "unavailable")")
    }
    return 0
  }
} else if arguments.contains("--snapshot") {
  runSynchronously {
    var failed = false
    for provider in Provider.allCases {
      do {
        let snapshot = try await provider.fetch()
        print(snapshotText(snapshot))
      } catch {
        failed = true
        print("\(provider.rawValue): error=\((error as? UsageError)?.errorDescription ?? error.localizedDescription)")
      }
    }
    return failed ? 1 : 0
  }
} else {
  let app = NSApplication.shared
  app.setActivationPolicy(.accessory)
  let delegate = AppDelegate()
  app.delegate = delegate
  app.run()
}
