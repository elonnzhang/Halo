import AppKit
import SwiftUI
import HaloCore
import HaloUI

/// Grouped row section inside Settings → Apps for managing which apps
/// automatically switch Halo to the active profile when they gain focus.
struct AutoSwitchRulesSection: View {
    @ObservedObject var prefs: AppPreferences
    var isWindowOpen: Bool = true
    var isWindowMiniaturized: Bool = false
    var isSystemSuspended: Bool = false

    @State private var pickerTarget: AutoSwitchPickerTarget?
    @State private var reassignmentToastTask: Task<Void, Never>?
    @State private var reassignmentToastID = UUID()
    @State private var isHostInteractive = true

    private var canDeliverInteractiveTasks: Bool {
        SettingsWindowVisibilityPolicy.shouldDeliverInteractiveTabTaskResult(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended
        )
    }

    private var triggerBundleIDs: [String] {
        prefs.triggerBundleIDs(for: prefs.activeProfileID)
    }

    private var hasAnyAutoSwitchRule: Bool {
        !triggerBundleIDs.isEmpty || prefs.displayTrigger(for: prefs.activeProfileID) != .any
    }

    var body: some View {
        let activeProfileID = prefs.activeProfileID

        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto-switch on app focus")
                            .font(HaloFont.body)
                            .foregroundStyle(.primary)
                        if triggerBundleIDs.isEmpty {
                            Text("Automatically switch to this profile when any chosen app becomes active. Manual Tab switches stay sticky until you switch apps.")
                                .font(HaloFont.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !prefs.autoSwitchProfileEnabled && hasAnyAutoSwitchRule {
                            Text("Auto-switch is currently turned off for all profiles.")
                                .font(HaloFont.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, triggerBundleIDs.isEmpty ? 4 : 0)
                        }
                    }
                    Spacer(minLength: 10)
                    Button {
                        guard pickerTarget == nil,
                              ProfileTransferUI.canPresentSettingsModal else { return }
                        pickerTarget = AutoSwitchPickerTarget(profileID: activeProfileID)
                    } label: {
                        Label("Add app…", systemImage: "plus")
                    }
                    .compatGlassButtonStyle()
                    .controlSize(.small)

                    Toggle(
                        isOn: Binding(
                            get: { prefs.autoSwitchProfileEnabled },
                            set: { prefs.autoSwitchProfileEnabled = $0 }
                        )
                    ) {
                        EmptyView()
                    }
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.regular)
                    .help("Enable automatic profile switching when bound apps gain focus")
                    .accessibilityLabel(Text("Enable automatic profile switching when bound apps gain focus"))
                }

                if !triggerBundleIDs.isEmpty {
                    FlowLayout(spacing: 8, lineSpacing: 8) {
                        ForEach(triggerBundleIDs, id: \.self) { bundleID in
                            TriggerAppChip(
                                bundleID: bundleID,
                                isDimmed: !prefs.autoSwitchProfileEnabled,
                                isWindowOpen: isWindowOpen,
                                isWindowMiniaturized: isWindowMiniaturized,
                                isSystemSuspended: isSystemSuspended,
                                onRemove: {
                                    prefs.removeTriggerApp(bundleID, from: activeProfileID)
                                }
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, SettingsLayout.cardHorizontalPadding)
            .padding(.vertical, SettingsLayout.rowVerticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)

            SettingsRowDivider()

            SettingsCardRow(
                "Display trigger",
                subtitle: "Automatically switch to this profile when your display setup changes."
            ) {
                Picker(
                    "Display trigger",
                    selection: Binding(
                        get: { prefs.displayTrigger(for: activeProfileID) },
                        set: { newValue in
                            guard prefs.profiles.contains(where: { $0.id == activeProfileID }) else { return }
                            let previousOwners = prefs.otherProfileNamesOwningDisplayTrigger(
                                newValue,
                                excluding: activeProfileID
                            )
                            prefs.setDisplayTrigger(newValue, for: activeProfileID)
                            if !previousOwners.isEmpty && prefs.activeProfileID == activeProfileID {
                                cancelReassignmentToast()
                                let triggerLabel = Self.displayTriggerLabel(for: newValue)
                                let ownersText = ListFormatter.localizedString(byJoining: previousOwners)
                                let notice = String(
                                    format: NSLocalizedString(
                                        "Moved \"%@\" trigger from \"%@\" to this profile.",
                                        comment: "Display trigger reassignment notice"
                                    ),
                                    triggerLabel,
                                    ownersText
                                )
                                SettingsToastCenter.shared.show(
                                    notice,
                                    systemImage: "arrow.triangle.2.circlepath",
                                    tone: .neutral,
                                    duration: 4.5
                                )
                            }
                        }
                    )
                ) {
                    Text("Any display").tag(ProfileDisplayTrigger.any)
                    Text("Built-in display only").tag(ProfileDisplayTrigger.builtInOnly)
                    Text("External display connected").tag(ProfileDisplayTrigger.externalDisplay)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .opacity(prefs.autoSwitchProfileEnabled ? 1 : 0.55)
                .accessibilityLabel(Text("Display trigger"))
            }
        }
        .sheet(item: $pickerTarget) { target in
            AppPickerSheet { picked in
                guard SettingsModalPresentationPolicy.canFinishSheet(
                    isMatchingSheetActive: pickerTarget?.id == target.id,
                    hasFinished: false
                ) else { return }
                pickerTarget = nil
                guard let bundleID = picked else { return }
                let targetProfileID = target.profileID
                guard prefs.profiles.contains(where: { $0.id == targetProfileID }) else { return }
                let previousOwners = prefs.otherProfileNamesOwningTriggerApp(
                    bundleID,
                    excluding: targetProfileID
                )
                prefs.addTriggerApp(bundleID, to: targetProfileID)
                if !previousOwners.isEmpty {
                    let isHostLiveBeforeSpawn = SettingsToastCenter.shared.isHostVisible
                        && !SettingsToastCenter.shared.isHostMiniaturized
                        && !SettingsToastCenter.shared.isHostSystemSuspended
                    guard canDeliverInteractiveTasks,
                          isHostInteractive,
                          isHostLiveBeforeSpawn,
                          prefs.activeProfileID == targetProfileID
                    else {
                        cancelReassignmentToast()
                        return
                    }
                    let ownersText = ListFormatter.localizedString(byJoining: previousOwners)
                    let taskID = UUID()
                    reassignmentToastID = taskID
                    reassignmentToastTask?.cancel()
                    reassignmentToastTask = Task { @MainActor in
                        defer {
                            if reassignmentToastID == taskID {
                                reassignmentToastTask = nil
                            }
                        }
                        let worker = Task.detached(priority: .userInitiated) { () -> String in
                            guard !Task.isCancelled else { return bundleID }
                            return ProfileTransferUI.displayName(for: bundleID)
                        }
                        let appName = await withTaskCancellationHandler {
                            await worker.value
                        } onCancel: {
                            worker.cancel()
                        }
                        let isHostLive = SettingsToastCenter.shared.isHostVisible
                            && !SettingsToastCenter.shared.isHostMiniaturized
                            && !SettingsToastCenter.shared.isHostSystemSuspended
                        guard SettingsWindowVisibilityPolicy.shouldDeliverReassignmentToast(
                            isTaskCancelled: Task.isCancelled,
                            isMatchingTaskID: reassignmentToastID == taskID,
                            isHostInteractive: isHostInteractive,
                            isHostVisible: isHostLive,
                            isMatchingActiveProfile: prefs.activeProfileID == targetProfileID
                        ) else { return }
                        let notice = String(
                            format: NSLocalizedString(
                                "Reassigned %@ from \"%@\" to this profile.",
                                comment: "Auto-switch trigger reassignment notice"
                            ),
                            appName,
                            ownersText
                        )
                        SettingsToastCenter.shared.show(
                            notice,
                            systemImage: "arrow.triangle.2.circlepath",
                            tone: .neutral,
                            duration: 4.5
                        )
                    }
                }
            }
        }
        .onAppear {
            isHostInteractive = canDeliverInteractiveTasks
        }
        .compatOnChange(of: prefs.activeProfileID) { _ in
            pickerTarget = nil
            cancelReassignmentToast()
        }
        .compatOnChange(of: prefs.profiles) { newProfiles in
            if let target = pickerTarget,
               !newProfiles.contains(where: { $0.id == target.profileID }) {
                pickerTarget = nil
            }
        }
        .compatOnChange(of: isWindowOpen) { open in
            if SettingsWindowVisibilityPolicy.shouldTeardownTransientState(
                wasWindowOpen: !open,
                isWindowOpen: open
            ) {
                isHostInteractive = false
                teardownTransientState()
            }
        }
        .compatOnChange(of: canDeliverInteractiveTasks) { canDeliver in
            isHostInteractive = canDeliver
            if !canDeliver {
                cancelReassignmentToast()
            }
        }
        .onDisappear {
            isHostInteractive = false
            teardownTransientState()
        }
    }

    private func teardownTransientState() {
        pickerTarget = nil
        cancelReassignmentToast()
    }

    private func cancelReassignmentToast() {
        reassignmentToastID = UUID()
        reassignmentToastTask?.cancel()
        reassignmentToastTask = nil
    }

    private static func displayTriggerLabel(for trigger: ProfileDisplayTrigger) -> String {
        switch trigger {
        case .any:
            return NSLocalizedString("Any display", comment: "")
        case .builtInOnly:
            return NSLocalizedString("Built-in display only", comment: "")
        case .externalDisplay:
            return NSLocalizedString("External display connected", comment: "")
        }
    }
}

/// Captures the profile that opened the trigger app picker sheet so a
/// concurrent profile switch cannot redirect the pick onto another profile.
private struct AutoSwitchPickerTarget: Identifiable {
    let id = UUID()
    let profileID: UUID
}

/// Compact chip representing a single bound trigger app with its icon,
/// display name, and an inline remove button.
private struct TriggerAppChip: View {
    private struct WarmupKey: Equatable {
        let isWindowOpen: Bool
        let isWindowMiniaturized: Bool
        let isSystemSuspended: Bool
        let bundleID: String
    }

    let bundleID: String
    let isDimmed: Bool
    var isWindowOpen: Bool = true
    var isWindowMiniaturized: Bool = false
    var isSystemSuspended: Bool = false
    let onRemove: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var icon: NSImage?
    @State private var resolvedName: String?
    @State private var resolvedBundleID: String?
    @State private var probedMissing = false

    private var canRunWarmup: Bool {
        SettingsWindowVisibilityPolicy.shouldRunWarmup(
            isWindowOpen: isWindowOpen,
            isMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended
        )
    }

    var body: some View {
        let isDark = colorScheme == .dark
        let isIncreasedContrast = colorSchemeContrast == .increased
        let pill = SettingsSecondaryChromePolicy.resolve(
            isDark: isDark,
            highContrast: isIncreasedContrast,
            reduceTransparency: reduceTransparency
        ).compactPill
        let capsule = Capsule(style: .circular)
        let borderColor: Color = (pill.usesOpaqueBase || isIncreasedContrast)
            ? (isDark ? Color.white : Color.black).opacity(pill.borderOpacity)
            : SettingsLayout.groupStroke
        let trimmedBundleID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let isCurrent = resolvedBundleID == trimmedBundleID
        let label = SettingsAppMetadataPolicy.normalizedEditorDisplayName(
            candidate: isCurrent ? resolvedName : nil,
            forBundleID: trimmedBundleID
        ) ?? (trimmedBundleID.isEmpty ? bundleID : trimmedBundleID)
        let displayIcon = (isCurrent ? icon : nil) ?? AppIconResolver.cachedIcon(for: trimmedBundleID)
        let removeLabel = String(
            format: NSLocalizedString(
                "Remove %@ from auto-switch",
                comment: "Remove auto-switch trigger app"
            ),
            label
        )

        HStack(spacing: 6) {
            Group {
                if let displayIcon {
                    Image(nsImage: displayIcon)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: "app.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 16, height: 16)
            .clipShape(RoundedRectangle(cornerRadius: SettingsRadius.micro, style: .continuous))
            .accessibilityHidden(true)

            Text(label)
                .font(HaloFont.captionMedium)
                .lineLimit(1)

            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(removeLabel)
            .accessibilityLabel(Text(removeLabel))
        }
        .padding(.leading, 8)
        .padding(.trailing, 5)
        .padding(.vertical, 5)
        .background {
            if pill.usesOpaqueBase {
                ZStack {
                    capsule
                        .fill(Color(.sRGB, white: pill.opaqueBaseWhite, opacity: 1.0))
                        .allowsHitTesting(false)
                    capsule
                        .fill(Color.primary.opacity(pill.neutralFillOpacity))
                        .allowsHitTesting(false)
                }
            } else {
                capsule.fill(SettingsLayout.controlFill)
            }
        }
        .overlay(
            capsule
                .strokeBorder(borderColor, lineWidth: pill.chipBorderWidth)
                .allowsHitTesting(false)
        )
        .opacity(isDimmed ? 0.55 : 1)
        .compatOnChange(of: canRunWarmup) { active in
            if !active {
                probedMissing = false
            }
        }
        .onDisappear {
            probedMissing = false
        }
        .task(id: WarmupKey(
            isWindowOpen: isWindowOpen,
            isWindowMiniaturized: isWindowMiniaturized,
            isSystemSuspended: isSystemSuspended,
            bundleID: trimmedBundleID
        )) {
            guard canRunWarmup else {
                probedMissing = false
                return
            }
            let target = trimmedBundleID
            let cachedIcon = AppIconResolver.cachedIcon(for: target)
            if resolvedBundleID == target, icon == nil, let cachedIcon {
                icon = cachedIcon
            }
            let hasCachedIcon = (resolvedBundleID == target ? (icon ?? cachedIcon) : cachedIcon) != nil
            guard SettingsAppMetadataPolicy.shouldProbeSingleAppChip(
                targetBundleID: target,
                resolvedBundleID: resolvedBundleID,
                resolvedName: resolvedName,
                hasCachedIcon: hasCachedIcon,
                isProbedMissing: probedMissing
            ) else { return }

            if resolvedBundleID != target {
                icon = cachedIcon
                resolvedName = nil
                resolvedBundleID = nil
                probedMissing = false
            }
            let needsIconPrefetch = cachedIcon == nil
            let fetchTask = Task.detached(priority: .userInitiated) { () -> (name: String?, foundApp: Bool) in
                guard !Task.isCancelled else { return (nil, false) }
                guard let url = AppIconResolver.applicationURL(for: target) else {
                    return (nil, false)
                }
                let validName = SettingsAppMetadataPolicy.normalizedEditorDisplayName(
                    candidate: AppIconResolver.localizedAppName(for: url),
                    forBundleID: target
                )
                if needsIconPrefetch, !Task.isCancelled {
                    AppIconResolver.prefetchIcon(bundleID: target, url: url)
                }
                return (validName, true)
            }
            let outcome = await withTaskCancellationHandler {
                await fetchTask.value
            } onCancel: {
                fetchTask.cancel()
            }
            guard !Task.isCancelled,
                  canRunWarmup,
                  bundleID.trimmingCharacters(in: .whitespacesAndNewlines) == target
            else { return }
            let nextIcon = cachedIcon ?? AppIconResolver.cachedIcon(for: target)
            resolvedName = outcome.name
            icon = nextIcon
            resolvedBundleID = target
            probedMissing = !outcome.foundApp || outcome.name == nil || nextIcon == nil
        }
    }
}
