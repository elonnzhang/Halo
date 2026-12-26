import Foundation

/// Recommended bundle IDs for the Settings → Whitelist "Apply recommended"
/// button. The list is intentionally tilted toward apps where ⌥-chords are
/// load-bearing (IDEs, design, 3D, remote desktop). Sourced from
/// docs/SETTING.md §4.4.
public enum WhitelistSuggestions {
    public static let curated: [String] = [
        // Apple IDE
        "com.apple.dt.Xcode",
        // VS Code family
        "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92",  // Cursor
        "com.vscodium",
        // JetBrains
        "com.jetbrains.intellij",
        "com.jetbrains.pycharm",
        "com.jetbrains.WebStorm",
        "com.jetbrains.goland",
        "com.jetbrains.rider",
        "com.jetbrains.AppCode",
        // Design
        "com.figma.Desktop",
        "com.bohemiancoding.sketch3",
        "com.adobe.illustrator",
        "com.adobe.Photoshop",
        // 3D / game engines
        "org.blenderfoundation.blender",
        "com.unity3d.UnityEditor5.x",
        "com.Roblox.RobloxStudio",
        // Remote desktop / virtualization
        "com.parallels.desktop.console",
        "com.vmware.fusion",
        "com.microsoft.rdc.macos",
    ]

    /// Subset of `curated` for which `isInstalled` returns true, in curated
    /// order. Platform-free so the filter is unit-testable; the AppKit
    /// `installedSubset()` in HaloUI supplies the Launch Services lookup.
    public static func filtered(isInstalled: (String) -> Bool) -> [String] {
        curated.filter(isInstalled)
    }

    /// Merges `recommended` bundle IDs into `existing` non-destructively.
    /// Preserves `existing` in order (deduplicating any existing duplicates),
    /// then appends elements from `recommended` not already present,
    /// preserving `recommended` order.
    public static func merging(_ recommended: [String], into existing: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        result.reserveCapacity(existing.count + recommended.count)
        for raw in existing {
            let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, seen.insert(id).inserted else { continue }
            result.append(id)
        }
        for raw in recommended {
            let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, seen.insert(id).inserted else { continue }
            result.append(id)
        }
        return result
    }
}
