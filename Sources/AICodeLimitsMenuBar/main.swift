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
let wantsJSON = arguments.contains("--json")
let writesWeb = arguments.contains("--write-web")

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
    let fetched = await fetchAllProviders()
    for provider in Provider.allCases {
      if let snapshot = fetched.snapshots[provider] {
        print(snapshotText(snapshot))
      }
      if let error = fetched.errors[provider] {
        print("\(provider.rawValue): error=\(usageMessage(error))")
      }
    }
    return fetched.errors.isEmpty ? 0 : 1
  }
} else if wantsJSON || writesWeb {
  runSynchronously {
    let fetched = await fetchAllProviders()
    if wantsJSON {
      do {
        let data = try webSnapshotData(snapshots: fetched.snapshots, errors: fetched.errors)
        FileHandle.standardOutput.write(data)
        print()
      } catch {
        FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
        return 1
      }
    }
    if writesWeb {
      do {
        let url = try WebSnapshotStore.write(
          snapshots: fetched.snapshots, errors: fetched.errors
        )
        print(url.path)
      } catch {
        FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
        return 1
      }
    }
    return fetched.errors.isEmpty ? 0 : 1
  }
} else {
  let app = NSApplication.shared
  app.setActivationPolicy(.accessory)
  let delegate = AppDelegate()
  app.delegate = delegate
  app.run()
}
