// Headless benchmark of the main-thread work Halo does on every app
// activation anywhere on the system (AppDelegate's didActivateApplication
// observer): UsageStore.recordActivation, UsageStore.allRecords,
// WheelSlotResolver.resolve and the runningApplications scan.
//
// Build and run with scripts/bench/activation.sh. It compiles this file
// together with Sources/HaloCore into one optimized binary and uses a
// throwaway UserDefaults suite seeded with a synthetic usage history, so it
// never touches com.halo.launcher.
//
//   activation [stamps] [runs] [activations-per-run]
//
// Prints per-phase medians and one `metric` line: the median over runs of the
// per-activation median, in microseconds.
import AppKit
import Foundation

struct SplitMix {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}

let args = CommandLine.arguments
let stampCount = args.count > 1 ? Int(args[1])! : 5200
let runs = args.count > 2 ? Int(args[2])! : 7
let perRun = args.count > 3 ? Int(args[3])! : 100
let appCount = 42

let apps = (0..<appCount).map { AppRef(bundleID: "com.bench.app\($0)", name: "App \($0)") }

/// Zipf-like weights: the top few apps take most activations, as in real use.
func seedBlob(now: Date) -> Data {
    var rng = SplitMix(state: 42)
    let weights = (1...appCount).map { 1.0 / Double($0) }
    let total = weights.reduce(0, +)
    var stamps = Array(repeating: [Double](), count: appCount)
    for i in 0..<stampCount {
        var r = rng.unit() * total
        var pick = appCount - 1
        for (j, w) in weights.enumerated() {
            r -= w
            if r <= 0 { pick = j; break }
        }
        // Every app gets at least one stamp so the record count is stable.
        if i < appCount { pick = i }
        let age = rng.unit() * 6.5 * 86_400 + 3_600
        stamps[pick].append(now.addingTimeInterval(-age).timeIntervalSinceReferenceDate)
    }
    let entries: [[String: Any]] = (0..<appCount).map { j in
        ["app": ["bundleID": apps[j].bundleID, "name": apps[j].name],
         "stamps": stamps[j].sorted()]
    }
    let names = Dictionary(uniqueKeysWithValues: apps.map { ($0.bundleID, $0.name) })
    return try! JSONSerialization.data(withJSONObject: ["entries": entries, "names": names])
}

let pins: [String?] = ["com.bench.app0", nil, "com.bench.app2", nil, "com.bench.app5", nil, nil, nil]
var colors: [String: IdentityColor] = [:]
for (i, app) in apps.enumerated() {
    colors[app.bundleID] = IdentityColor(lightness: 0.6, chroma: 0.15, hue: Double(i * 37 % 360))
}
let resolver = IdentityConflictResolver()

func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
func median(_ xs: [Double]) -> Double { xs.sorted()[xs.count / 2] }

var errors = 0
var work = 0
var runMedians: [Double] = []
var phase: [String: [Double]] = ["record": [], "allRecords": [], "resolve": [], "running": []]

for run in 0..<runs {
    let suite = "halo.bench.activation.\(getpid()).\(run)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.set(seedBlob(now: Date()), forKey: UsageStore.storageKey)
    let store = UsageStore(defaults: defaults)
    if store.allRecords().count != appCount { errors += 1 }
    let before = store.allRecords().reduce(0) { $0 + $1.activations }

    var totals: [Double] = []
    var rng = SplitMix(state: UInt64(run) + 7)
    for i in 0..<(perRun + 5) {
        let app = apps[Int(rng.next() % 8)]
        // Halo handles each activation after a run-loop turn. A turn drops
        // AppKit's cached NSRunningApplication state, so skipping it would
        // under-count runningApplications ~10x.
        RunLoop.main.run(until: Date().addingTimeInterval(0.002))
        let t0 = now()
        store.recordActivation(of: app)
        let t1 = now()
        let records = store.allRecords()
        let t2 = now()
        let snapshot = WheelSlotResolver.resolve(
            slotCount: 8,
            frequencyProfile: .balanced,
            pinnedBundleIDs: pins,
            usageRecords: records,
            identityOverride: { _ in nil },
            appRef: { id in AppRef(bundleID: id, name: id) },
            extractColor: { colors[$0] },
            resolver: resolver
        )
        let t3 = now()
        // Mirrors AppDelegate.refreshSlotsBody's run-state lookup.
        let running = snapshot.slots.compactMap(\.app).filter {
            !NSRunningApplication.runningApplications(withBundleIdentifier: $0.bundleID).isEmpty
        }
        let t4 = now()
        if snapshot.displaySlotCount != 8 || !running.isEmpty { errors += 1 }
        guard i >= 5 else { continue }  // warm-up
        work += 1
        totals.append(Double(t4 - t0) / 1_000)
        phase["record"]!.append(Double(t1 - t0) / 1_000)
        phase["allRecords"]!.append(Double(t2 - t1) / 1_000)
        phase["resolve"]!.append(Double(t3 - t2) / 1_000)
        phase["running"]!.append(Double(t4 - t3) / 1_000)
    }
    // Every recorded activation must be visible to the next read.
    let after = store.allRecords().reduce(0) { $0 + $1.activations }
    if after - before != perRun + 5 { errors += 1 }
    runMedians.append(median(totals))
    defaults.removePersistentDomain(forName: suite)
}

for key in ["record", "allRecords", "resolve", "running"] {
    print(String(format: "phase %-10@ median %8.1f us", key as NSString, median(phase[key]!)))
}
let sorted = runMedians.sorted()
print(String(format: "metric activation_us median %.1f range %.1f-%.1f runs %d activations %d errors %d stamps %d",
             median(runMedians), sorted.first!, sorted.last!, runs, work, errors, stampCount))
