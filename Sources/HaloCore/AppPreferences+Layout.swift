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

    internal static func canonicalDoubleBitPattern(_ value: Double) -> UInt64 {
        if value.isNaN { return Double.nan.bitPattern }
        if value == 0 { return 0.0.bitPattern }
        return value.bitPattern
    }

    internal func readLayoutRaw(forKey key: String) -> (snapshot: LayoutRawValueSnapshot, value: Double) {
        guard defaults.object(forKey: key) != nil else {
            return (.absent, 0)
        }
        let value = defaults.double(forKey: key)
        return (.number(Self.canonicalDoubleBitPattern(value)), value)
    }

    private func writeLayoutDefault(_ value: Double, forKey key: String) {
        withInternalDefaultsWrite {
            defaults.set(value, forKey: key)
        }
    }

    /// Outer diameter of the radial Halo, in points. Clamped to a usable
    /// range so users can't shrink the wheel below sector legibility or
    /// blow it past a small display.
    public var haloDiameter: CGFloat {
        get {
            if let cached = _haloDiameterCache {
                return cached
            }
            let rawRead = readLayoutRaw(forKey: Keys.haloDiameter)
            let raw = CGFloat(rawRead.value)
            let value = raw == 0 ? Self.defaultHaloDiameter : raw
            let clamped = Self.sanitized(value, default: Self.defaultHaloDiameter, range: 280...440)
            _haloDiameterCache = clamped
            _haloDiameterSnapshot = rawRead.snapshot
            return clamped
        }
        set {
            objectWillChange.send()
            let clamped = Self.sanitized(newValue, default: Self.defaultHaloDiameter, range: 280...440)
            _haloDiameterCache = clamped
            writeLayoutDefault(Double(clamped), forKey: Keys.haloDiameter)
            _haloDiameterSnapshot = .number(Self.canonicalDoubleBitPattern(Double(clamped)))
        }
    }

    /// Slot icon dimension, in points.
    public var iconSize: CGFloat {
        get {
            if let cached = _iconSizeCache {
                return cached
            }
            let rawRead = readLayoutRaw(forKey: Keys.iconSize)
            let raw = CGFloat(rawRead.value)
            let value = raw == 0 ? Self.defaultIconSize : raw
            let clamped = Self.sanitized(value, default: Self.defaultIconSize, range: 36...64)
            _iconSizeCache = clamped
            _iconSizeSnapshot = rawRead.snapshot
            return clamped
        }
        set {
            objectWillChange.send()
            let clamped = Self.sanitized(newValue, default: Self.defaultIconSize, range: 36...64)
            _iconSizeCache = clamped
            writeLayoutDefault(Double(clamped), forKey: Keys.iconSize)
            _iconSizeSnapshot = .number(Self.canonicalDoubleBitPattern(Double(clamped)))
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
            let raw: CGFloat
            if let cached = _iconRadiusRawCache {
                raw = cached
            } else {
                let rawRead = readLayoutRaw(forKey: Keys.iconRadius)
                let loaded = CGFloat(rawRead.value)
                _iconRadiusRawCache = loaded
                _iconRadiusSnapshot = rawRead.snapshot
                raw = loaded
            }
            let fallback = defaultIconRadius
            let value = raw == 0 ? fallback : raw
            let bounds = iconRadiusBounds
            return Self.sanitized(value, default: fallback, range: bounds.min...bounds.max)
        }
        set {
            objectWillChange.send()
            let bounds = iconRadiusBounds
            let clamped = Self.sanitized(newValue, default: defaultIconRadius, range: bounds.min...bounds.max)
            _iconRadiusRawCache = clamped
            writeLayoutDefault(Double(clamped), forKey: Keys.iconRadius)
            _iconRadiusSnapshot = .number(Self.canonicalDoubleBitPattern(Double(clamped)))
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
            if let cached = _panelScaleCache {
                return cached
            }
            let rawRead = readLayoutRaw(forKey: Keys.panelScale)
            let raw = CGFloat(rawRead.value)
            let value = raw == 0 ? 1.0 : raw
            let clamped = Self.sanitized(value, default: 1.0, range: 0.80...1.50)
            _panelScaleCache = clamped
            _panelScaleSnapshot = rawRead.snapshot
            return clamped
        }
        set {
            objectWillChange.send()
            let clamped = Self.sanitized(newValue, default: 1.0, range: 0.80...1.50)
            _panelScaleCache = clamped
            writeLayoutDefault(Double(clamped), forKey: Keys.panelScale)
            _panelScaleSnapshot = .number(Self.canonicalDoubleBitPattern(Double(clamped)))
        }
    }

    /// Restore all layout values (including panelScale) to their defaults.
    public func resetLayout() {
        objectWillChange.send()
        invalidateLayoutCaches()
        withInternalDefaultsWrite {
            defaults.removeObject(forKey: Keys.haloDiameter)
            defaults.removeObject(forKey: Keys.iconSize)
            defaults.removeObject(forKey: Keys.iconRadius)
            defaults.removeObject(forKey: Keys.panelScale)
        }
        invalidateLayoutCaches()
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
            return Self.sanitized(raw, default: Self.backdropOpacityDefault, range: Self.backdropOpacityRange)
        }
        set {
            objectWillChange.send()
            let clamped = Self.sanitized(newValue, default: Self.backdropOpacityDefault, range: Self.backdropOpacityRange)
            withInternalDefaultsWrite {
                defaults.set(clamped, forKey: Keys.backdropOpacity)
            }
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
        get {
            guard defaults.object(forKey: Keys.lensRimFade) != nil else {
                return Self.lensRimFadeDefault
            }
            return Self.sanitized(
                CGFloat(defaults.double(forKey: Keys.lensRimFade)),
                default: Self.lensRimFadeDefault,
                range: Self.lensRimFadeRange
            )
        }
        set {
            objectWillChange.send()
            let clamped = Self.sanitized(newValue, default: Self.lensRimFadeDefault, range: Self.lensRimFadeRange)
            withInternalDefaultsWrite {
                defaults.set(Double(clamped), forKey: Keys.lensRimFade)
            }
        }
    }

    /// Degrees an ALL icon turns away from the viewer at the screen edge.
    public var lensTilt: CGFloat {
        get {
            guard defaults.object(forKey: Keys.lensTilt) != nil else {
                return Self.lensTiltDefault
            }
            return Self.sanitized(
                CGFloat(defaults.double(forKey: Keys.lensTilt)),
                default: Self.lensTiltDefault,
                range: Self.lensTiltRange
            )
        }
        set {
            objectWillChange.send()
            let clamped = Self.sanitized(newValue, default: Self.lensTiltDefault, range: Self.lensTiltRange)
            withInternalDefaultsWrite {
                defaults.set(Double(clamped), forKey: Keys.lensTilt)
            }
        }
    }

    /// When true, the ALL lens takes the screen's aspect ratio.
    public var lensEllipseAuto: Bool {
        get { defaults.bool(forKey: Keys.lensEllipseAuto) }
        set {
            objectWillChange.send()
            withInternalDefaultsWrite {
                defaults.set(newValue, forKey: Keys.lensEllipseAuto)
            }
        }
    }

    /// Long-axis : short-axis ratio of the ALL lens when not automatic.
    public var lensEllipseRatio: CGFloat {
        get {
            guard defaults.object(forKey: Keys.lensEllipse) != nil else {
                return Self.lensEllipseDefault
            }
            return Self.sanitized(
                CGFloat(defaults.double(forKey: Keys.lensEllipse)),
                default: Self.lensEllipseDefault,
                range: Self.lensEllipseRange
            )
        }
        set {
            objectWillChange.send()
            let clamped = Self.sanitized(newValue, default: Self.lensEllipseDefault, range: Self.lensEllipseRange)
            withInternalDefaultsWrite {
                defaults.set(Double(clamped), forKey: Keys.lensEllipse)
            }
        }
    }

    /// Restore the ALL lens to its default tilt, ellipse and rim fade.
    public func resetLens() {
        objectWillChange.send()
        withInternalDefaultsWrite {
            defaults.removeObject(forKey: Keys.lensTilt)
            defaults.removeObject(forKey: Keys.lensEllipseAuto)
            defaults.removeObject(forKey: Keys.lensEllipse)
            defaults.removeObject(forKey: Keys.lensRimFade)
        }
    }

    internal static func sanitized<T: FloatingPoint>(
        _ value: T,
        default fallback: T,
        range: ClosedRange<T>
    ) -> T {
        if value.isNaN {
            return min(max(fallback, range.lowerBound), range.upperBound)
        }
        if value == .infinity {
            return range.upperBound
        }
        if value == -.infinity {
            return range.lowerBound
        }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}
