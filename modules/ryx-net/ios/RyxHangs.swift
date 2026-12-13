import Foundation
import MetricKit

/// Hang reports from iOS (MetricKit): when the main thread was blocked, iOS hands the app a report with the
/// call stack. We log only how long it hung and which libraries were on the main thread (UIKit, WebKit,
/// JavaScriptCore, Ryx…): enough to tell where a freeze comes from, with no page data.
final class RyxHangs: NSObject, MXMetricManagerSubscriber {
  static let shared = RyxHangs()

  var onLog: ((String, String) -> Void)?
  private var started = false
  private let lastKey = "ryx.hangs.lastEnd"

  func start() {
    guard !started else { return }
    started = true
    MXMetricManager.shared.add(self)
    report(MXMetricManager.shared.pastDiagnosticPayloads)
  }

  func didReceive(_ payloads: [MXDiagnosticPayload]) {
    report(payloads)
  }

  private func report(_ payloads: [MXDiagnosticPayload]) {
    let defaults = UserDefaults.standard
    let last = defaults.double(forKey: lastKey)
    var newest = last
    for p in payloads {
      let end = p.timeStampEnd.timeIntervalSince1970
      if end <= last { continue }  // already logged on an earlier launch
      newest = max(newest, end)
      for h in p.hangDiagnostics ?? [] {
        let ms = Int(h.hangDuration.converted(to: .milliseconds).value)
        let chain = Self.chain(h.callStackTree.jsonRepresentation())
        onLog?("perf", "iOS báo app treo \(ms) ms · thư viện trên luồng chính: \(chain)")
      }
    }
    if newest > last { defaults.set(newest, forKey: lastKey) }
  }

  /// Binary names along the main thread's stack, e.g. "UIKitCore → WebKit → JavaScriptCore"
  static func chain(_ data: Data) -> String {
    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let stacks = obj["callStacks"] as? [[String: Any]] else { return "?" }
    let main = stacks.first(where: { ($0["threadAttributed"] as? Bool) == true }) ?? stacks.first
    var names: [String] = []
    var frames = main?["callStackRootFrames"] as? [[String: Any]]
    var depth = 0
    while let f = frames?.first, depth < 200 {
      depth += 1
      if let n = f["binaryName"] as? String, names.last != n { names.append(n) }
      frames = f["subFrames"] as? [[String: Any]]
    }
    if names.count > 14 { names = Array(names.prefix(14)) + ["…"] }
    return names.isEmpty ? "?" : names.joined(separator: " → ")
  }
}
