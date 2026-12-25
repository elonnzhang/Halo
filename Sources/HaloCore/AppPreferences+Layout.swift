import Foundation
import CoreGraphics

extension AppPreferences {
    // MARK: - Layout defaults

    public static let defaultHaloDiameter: CGFloat = 380
    public static let defaultIconSize: CGFloat = 48
    /// Default deadzone (centre hub) diameter — not user-tunable yet but
    /// referenced from the icon-radius bounds math.
    public static let layoutDeadzoneDiameter: CGFloat = 112
    /// Fraction of `haloDiameter / 2` where the soft-edge alpha mask
    /// starts fading. Icons should sit inside this; the default
    /// `iconRadius` centres them between the hub edge and this value.
    public static let visibleOuterFactor: CGFloat = 0.84

    // MARK: - Layout (user-tunable wheel sizing)

    /// Outer diameter of the radial Halo, in points. Clamped to a usable
    /// range so users can't shrink the wheel below sector legibility or
    /// blow it past a small display.
    public var haloDiameter: CGFloat {
        get {
            let raw = CGFloat(defaults.double(forKey: Keys.haloDiameter))
            let value = raw == 0 ? Self.defaultHaloDiameter : raw
            return max(280, min(440, value))
        }
        set {
            objectWillChange.send()
            let clamped = max(280, min(440, newValue))
            defaults.set(Double(clamped), forKey: Keys.haloDiameter)
        }
    }

    /// Slot icon dimension, in points.
    public var iconSize: CGFloat {
        get {
            let raw = CGFloat(defaults.double(forKey: Keys.iconSize))
            let value = raw == 0 ? Self.defaultIconSize : raw
            return max(36, min(64, value))
        }
        set {
            objectWillChange.send()
            let clamped = max(36, min(64, newValue))
            defaults.set(Double(clamped), forKey: Keys.iconSize)
        }
    }

    /// Distance from the wheel centre to each slot icon's centre, in
    /// points. Bounds depend on `haloDiameter` and `iconSize` — icons
    /// must clear the hub on the inside and the feathered rim on the
    /// outside. Stored value is auto-clamped on read so a stored value
    /// from a larger Halo configuration won't render off-screen if the
    /// user shrinks the wheel later.
    public var iconRadius: CGFloat {
        get {
            let raw = CGFloat(defaults.double(forKey: Keys.iconRadius))
            let value = raw == 0 ? defaultIconRadius : raw
            let bounds = iconRadiusBounds
            return max(bounds.min, min(bounds.max, value))
        }
        set {
            objectWillChange.send()
            let bounds = iconRadiusBounds
            let clamped = max(bounds.min, min(bounds.max, newValue))
            defaults.set(Double(clamped), forKey: Keys.iconRadius)
        }
    }

    /// What `iconRadius` would compute to from the current `haloDiameter`
    /// + the layout deadzone, mid-balanced between hub edge and the
    /// soft-mask fade-start. Used as the auto value when the user
    /// hasn't set an override yet, and as the target of `resetLayout()`.
    public var defaultIconRadius: CGFloat {
        let visibleOuter = haloDiameter / 2 * Self.visibleOuterFactor
        let hubR = Self.layoutDeadzoneDiameter / 2
        return (visibleOuter + hubR) / 2
    }

    /// Allowed range for `iconRadius` given current `haloDiameter` /
    /// `iconSize`. The 4 pt padding on each end keeps the icon glyph
    /// from kissing the hub or the fade.
    public var iconRadiusBounds: (min: CGFloat, max: CGFloat) {
        let hubR = Self.layoutDeadzoneDiameter / 2
        let visibleOuter = haloDiameter / 2 * Self.visibleOuterFactor
        let halfIcon = iconSize / 2
        let lower = hubR + halfIcon + 4
        let upper = max(lower, visibleOuter - halfIcon - 4)
        return (lower, upper)
    }

    /// Renderer-time uniform multiplier applied at the Halo panel root —
    /// scales every layout dimension together so visually-impaired users
    /// can enlarge the wheel without re-tuning the three base sliders.
    /// Clamped to 0.80–1.50: smaller breaks sector hit-test precision;
    /// larger overflows a 13" display.
    public var panelScale: CGFloat {
        get {
            let raw = CGFloat(defaults.double(forKey: Keys.panelScale))
            let value = raw == 0 ? 1.0 : raw
            return max(0.80, min(1.50, value))
        }
        set {
            objectWillChange.send()
            let clamped = max(0.80, min(1.50, newValue))
            defaults.set(Double(clamped), forKey: Keys.panelScale)
        }
    }

    /// Restore all layout values (including panelScale) to their defaults.
    public func resetLayout() {
        objectWillChange.send()
        defaults.removeObject(forKey: Keys.haloDiameter)
        defaults.removeObject(forKey: Keys.iconSize)
        defaults.removeObject(forKey: Keys.iconRadius)
        defaults.removeObject(forKey: Keys.panelScale)
        HaloLog.settings.info("Reset wheel layout to defaults")
    }

    /// Default translucency for full-screen theme backdrops and the ALL grid
    /// backdrop (78% lets the desktop softly breathe through while keeping
    /// icons and widgets sharp).
    public static let backdropOpacityDefault: Double = 0.78
    public static let backdropOpacityRange: ClosedRange<Double> = 0.20...1.00

    /// User-configurable opacity for Halo's full-screen theme backdrops and
    /// the ALL Launchpad background (0.20...1.00, default 0.78).
    public var backdropOpacity: Double {
        get {
            guard defaults.object(forKey: Keys.backdropOpacity) != nil else {
                return Self.backdropOpacityDefault
            }
            let raw = defaults.double(forKey: Keys.backdropOpacity)
            return min(max(raw, Self.backdropOpacityRange.lowerBound), Self.backdropOpacityRange.upperBound)
        }
        set {
            objectWillChange.send()
            let clamped = min(max(newValue, Self.backdropOpacityRange.lowerBound), Self.backdropOpacityRange.upperBound)
            defaults.set(clamped, forKey: Keys.backdropOpacity)
        }
    }

    // MARK: - ALL grid lens

    public static let lensTiltDefault: CGFloat = 27
    public static let lensTiltRange: ClosedRange<CGFloat> = 0...60
    public static let lensEllipseDefault: CGFloat = 1.6
    public static let lensEllipseRange: ClosedRange<CGFloat> = 1...2.2
    /// Matches the flat sheet's rim dimming (edge icons at 64 % opacity).
    public static let lensRimFadeDefault: CGFloat = 0.36
    public static let lensRimFadeRange: ClosedRange<CGFloat> = 0...0.8

    /// How much the ALL lens dims icons away from the middle: 0 keeps every icon
    /// opaque, 0.36 matches the flat sheet.
    public var lensRimFade: CGFloat {
        get { Self.clamp(CGFloat(defaults.double(forKey: Keys.lensRimFade)), Self.lensRimFadeRange) }
        set {
            objectWillChange.send()
            defaults.set(Double(Self.clamp(newValue, Self.lensRimFadeRange)), forKey: Keys.lensRimFade)
        }
    }

    /// Degrees an ALL icon turns away from the viewer at the screen edge.
    public var lensTilt: CGFloat {
        get { Self.clamp(CGFloat(defaults.double(forKey: Keys.lensTilt)), Self.lensTiltRange) }
        set {
            objectWillChange.send()
            defaults.set(Double(Self.clamp(newValue, Self.lensTiltRange)), forKey: Keys.lensTilt)
        }
    }

    /// When true, the ALL lens takes the screen's aspect ratio.
    public var lensEllipseAuto: Bool {
        get { defaults.bool(forKey: Keys.lensEllipseAuto) }
        set {
            objectWillChange.send()
            defaults.set(newValue, forKey: Keys.lensEllipseAuto)
        }
    }

    /// Long-axis : short-axis ratio of the ALL lens when not automatic.
    public var lensEllipseRatio: CGFloat {
        get { Self.clamp(CGFloat(defaults.double(forKey: Keys.lensEllipse)), Self.lensEllipseRange) }
        set {
            objectWillChange.send()
            defaults.set(Double(Self.clamp(newValue, Self.lensEllipseRange)), forKey: Keys.lensEllipse)
        }
    }

    /// Restore the ALL lens to its default tilt, ellipse and rim fade.
    public func resetLens() {
        objectWillChange.send()
        defaults.removeObject(forKey: Keys.lensTilt)
        defaults.removeObject(forKey: Keys.lensEllipseAuto)
        defaults.removeObject(forKey: Keys.lensEllipse)
        defaults.removeObject(forKey: Keys.lensRimFade)
    }

    private static func clamp(_ value: CGFloat, _ range: ClosedRange<CGFloat>) -> CGFloat {
        min(max(value, range.lowerBound), range.upperBound)
    }
}
