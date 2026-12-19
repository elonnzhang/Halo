import AppKit
import CoreGraphics

// Window and activation probe for scripts/smoke.sh. Reading window bounds and
// activating an app need no privacy permission.
//
//   probe windows <pid>            on-screen windows once: "<number> <w>x<h>"
//   probe watch <pid> <seconds>    "ready" once the baseline is taken, then
//                                  "<unix time> + #n WxH" / "<unix time> - #n" on change
//   probe activate <bundle id>     bring a running app back to the front

setvbuf(stdout, nil, _IONBF, 0)
let args = CommandLine.arguments

func snapshot(_ pid: Int32) -> [Int: String] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    var out: [Int: String] = [:]
    for w in list where (w[kCGWindowOwnerPID as String] as? Int32) == pid {
        guard (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
              let n = w[kCGWindowNumber as String] as? Int,
              let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
        out[n] = "\(Int(b["Width"] ?? 0))x\(Int(b["Height"] ?? 0))"
    }
    return out
}

switch (args.count > 1 ? args[1] : "", args.count) {
case ("windows", 3):
    for (n, s) in snapshot(Int32(args[2])!).sorted(by: { $0.key < $1.key }) { print(n, s) }
case ("watch", 4):
    let pid = Int32(args[2])!
    let end = Date().addingTimeInterval(Double(args[3])!)
    var last = snapshot(pid)
    print("ready")
    while Date() < end {
        let now = snapshot(pid)
        let t = String(format: "%.3f", Date().timeIntervalSince1970)
        for (n, s) in now where last[n] == nil { print(t, "+", "#\(n)", s) }
        for n in last.keys where now[n] == nil { print(t, "-", "#\(n)") }
        last = now
        Thread.sleep(forTimeInterval: 0.008)
    }
case ("activate", 3):
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: args[2]).first else { exit(1) }
    exit(app.activate(options: []) ? 0 : 1)
default:
    FileHandle.standardError.write("usage: probe windows <pid> | watch <pid> <s> | activate <bundle id>\n".data(using: .utf8)!)
    exit(2)
}
