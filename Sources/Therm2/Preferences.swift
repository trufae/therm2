import AppKit

@MainActor
final class Preferences {
    static let shared = Preferences(enableMetalAtLaunch: ProcessInfo.processInfo.environment["THERM2_METAL"] == "1")
    enum Change {
        case background, glass, glassOpacity, accent, font, fontSize, margin, scrollback
        case dimming, notch, fullscreen, directory, shell, title, tabHeight, tabBarVisibility, metalRendering, updates
    }
    enum DirectoryMode: String { case inherit, home }
    static let maximumBorderMargin: CGFloat = 100
    static let maximumScrollbackLimit = 1_000_000
    private static let defaultScrollbackLimit = 1_000
    static let defaultGlassOpacity = 0.18
    static let tabHeightRange = 14...32
    static let defaultTabHeight = 14
    private let defaults: UserDefaults
    var onChange: ((Change) -> Void)?

    private var scrollback: (unlimited: Bool, limit: Int) {
        didSet {
            guard scrollback != oldValue else { return }
            if scrollback.limit != oldValue.limit {
                defaults.set(scrollback.limit, forKey: "scrollbackLimit")
            }
            if scrollback.unlimited != oldValue.unlimited {
                defaults.set(scrollback.unlimited, forKey: "unlimitedScrollback")
            }
            onChange?(.scrollback)
        }
    }

    var scrollbackSize: Int { unlimitedScrollback ? -1 : scrollbackLimit }
    var unlimitedScrollback: Bool {
        get { scrollback.unlimited }
        set { scrollback.unlimited = newValue }
    }
    var scrollbackLimit: Int {
        get { scrollback.limit }
        set { scrollback.limit = min(Self.maximumScrollbackLimit, max(0, newValue)) }
    }

    /// Opacity of app-drawn backgrounds: the glass tint when glassy, otherwise solid.
    var backgroundAlpha: CGFloat { glassyWindow ? CGFloat(glassOpacity) : 1 }
    var terminalBackgroundColor: NSColor {
        backgroundColor.withAlphaComponent(backgroundAlpha)
    }

    func backgroundColor(brightness: CGFloat) -> NSColor {
        guard brightness < 1, let color = backgroundColor.usingColorSpace(.sRGB) else { return backgroundColor }
        return NSColor(srgbRed: color.redComponent * brightness,
                       green: color.greenComponent * brightness,
                       blue: color.blueComponent * brightness, alpha: 1)
    }

    var glassyWindow: Bool {
        didSet {
            guard glassyWindow != oldValue else { return }
            defaults.set(glassyWindow, forKey: "glassyWindow")
            onChange?(.glass)
        }
    }
    /// Keep the glass blurred while the window is focused, instead of clear.
    var glassBlur: Bool {
        didSet {
            guard glassBlur != oldValue else { return }
            defaults.set(glassBlur, forKey: "glassBlur")
            onChange?(.glass)
        }
    }
    var glassOpacity: Double {
        didSet {
            glassOpacity = glassOpacity.isFinite ? min(1, max(0, glassOpacity)) : oldValue
            guard glassOpacity != oldValue else { return }
            defaults.set(glassOpacity, forKey: "glassOpacity")
            onChange?(.glassOpacity)
        }
    }

    var backgroundColor: NSColor {
        didSet {
            backgroundColor = Self.opaque(backgroundColor) ?? oldValue
            guard backgroundColor != oldValue else { return }
            save(backgroundColor, key: "backgroundColor", change: .background)
        }
    }
    var accentColor: NSColor {
        didSet {
            accentColor = Self.opaque(accentColor) ?? oldValue
            guard accentColor != oldValue else { return }
            // Keep the stored key to preserve existing split separator preferences.
            save(accentColor, key: "separatorColor", change: .accent)
        }
    }
    var fontFamily: String? {
        didSet {
            guard fontFamily != oldValue else { return }
            defaults.set(fontFamily, forKey: "fontFamily")
            onChange?(.font)
        }
    }
    var defaultFontSize: CGFloat {
        didSet {
            defaultFontSize = defaultFontSize.isFinite
                ? min(TerminalPane.maximumFontSize, max(TerminalPane.minimumFontSize, defaultFontSize.rounded())) : oldValue
            guard defaultFontSize != oldValue else { return }
            defaults.set(Double(defaultFontSize), forKey: "defaultFontSize")
            onChange?(.fontSize)
        }
    }
    var inactiveTextDimming: Double {
        didSet {
            inactiveTextDimming = inactiveTextDimming.isFinite ? min(0.75, max(0, inactiveTextDimming)) : oldValue
            guard inactiveTextDimming != oldValue else { return }
            defaults.set(inactiveTextDimming, forKey: "inactiveTextDimming")
            onChange?(.dimming)
        }
    }
    var dimBackground: Bool {
        didSet {
            guard dimBackground != oldValue else { return }
            defaults.set(dimBackground, forKey: "dimBackground")
            onChange?(.dimming)
        }
    }
    var borderMargin: CGFloat {
        didSet {
            borderMargin = borderMargin.isFinite
                ? min(Self.maximumBorderMargin, max(0, borderMargin.rounded())) : oldValue
            guard borderMargin != oldValue else { return }
            defaults.set(Double(borderMargin), forKey: "borderMargin")
            onChange?(.margin)
        }
    }
    var tabHeight: Int {
        didSet {
            tabHeight = min(Self.tabHeightRange.upperBound, max(Self.tabHeightRange.lowerBound, tabHeight))
            guard tabHeight != oldValue else { return }
            defaults.set(tabHeight, forKey: "tabHeight")
            onChange?(.tabHeight)
        }
    }
    var showTabBar: Bool {
        didSet {
            guard showTabBar != oldValue else { return }
            defaults.set(showTabBar, forKey: "showTabBar")
            onChange?(.tabBarVisibility)
        }
    }
    var visibleTabBarHeight: CGFloat { showTabBar ? CGFloat(tabHeight) : 0 }
    var ignoreNotch: Bool {
        didSet {
            guard ignoreNotch != oldValue else { return }
            defaults.set(ignoreNotch, forKey: "ignoreNotch")
            onChange?(.notch)
        }
    }
    var useNativeFullscreen: Bool {
        didSet {
            guard useNativeFullscreen != oldValue else { return }
            defaults.set(useNativeFullscreen, forKey: "useNativeFullscreen")
            onChange?(.fullscreen)
        }
    }
    var directoryMode: DirectoryMode {
        didSet {
            guard directoryMode != oldValue else { return }
            defaults.set(directoryMode.rawValue, forKey: "directoryMode")
            onChange?(.directory)
        }
    }
    /// Command line for new sessions: a shell or any program with arguments.
    /// Nil uses the login shell from the user database.
    var startCommand: String? {
        didSet {
            if let line = startCommand?.trimmingCharacters(in: .whitespacesAndNewlines) {
                // Empty restores the login shell; anything that cannot run keeps the old choice.
                startCommand = line.isEmpty ? nil : (StartCommand(line) == nil ? oldValue : line)
            }
            guard startCommand != oldValue else { return }
            defaults.set(startCommand, forKey: "startCommand")
            onChange?(.shell)
        }
    }
    /// What to start now: the chosen command while it still resolves, otherwise the login shell.
    var session: StartCommand {
        startCommand.flatMap { StartCommand($0) } ?? StartCommand(executable: StartCommand.loginShell, arguments: [])
    }
    var emptyWindowTitle: Bool {
        didSet {
            guard emptyWindowTitle != oldValue else { return }
            defaults.set(emptyWindowTitle, forKey: "emptyWindowTitle")
            onChange?(.title)
        }
    }
    var useMetalRendering: Bool {
        didSet {
            defaults.set(useMetalRendering, forKey: "useMetalRendering")
            guard useMetalRendering != oldValue else { return }
            onChange?(.metalRendering)
        }
    }
    var checkForUpdatesOnStartup: Bool {
        didSet {
            guard checkForUpdatesOnStartup != oldValue else { return }
            defaults.set(checkForUpdatesOnStartup, forKey: "checkForUpdatesOnStartup")
            onChange?(.updates)
        }
    }

    init(defaults: UserDefaults = .standard, enableMetalAtLaunch: Bool = false) {
        self.defaults = defaults
        let storedLimit = defaults.object(forKey: "scrollbackLimit") as? Int ?? Self.defaultScrollbackLimit
        let limit = (0...Self.maximumScrollbackLimit).contains(storedLimit) ? storedLimit : Self.defaultScrollbackLimit
        scrollback = (unlimited: defaults.bool(forKey: "unlimitedScrollback"), limit: limit)
        glassyWindow = defaults.bool(forKey: "glassyWindow")
        glassBlur = defaults.bool(forKey: "glassBlur")
        let opacity = defaults.object(forKey: "glassOpacity") as? Double ?? Self.defaultGlassOpacity
        glassOpacity = opacity.isFinite && (0...1).contains(opacity) ? opacity : Self.defaultGlassOpacity
        backgroundColor = Self.color(defaults, key: "backgroundColor") ?? .black
        accentColor = Self.color(defaults, key: "separatorColor") ?? NSColor(white: 0.22, alpha: 1)
        fontFamily = defaults.string(forKey: "fontFamily").flatMap { $0.isEmpty ? nil : $0 }
        let size = defaults.object(forKey: "defaultFontSize") as? Double ?? 13
        defaultFontSize = size.isFinite && (TerminalPane.minimumFontSize...TerminalPane.maximumFontSize).contains(CGFloat(size))
            ? CGFloat(size.rounded()) : 13
        let dimming = defaults.object(forKey: "inactiveTextDimming") as? Double ?? 0.3
        inactiveTextDimming = dimming.isFinite && (0...0.75).contains(dimming) ? dimming : 0.3
        dimBackground = defaults.object(forKey: "dimBackground") as? Bool ?? true
        let margin = defaults.object(forKey: "borderMargin") as? Double ?? 0
        borderMargin = margin.isFinite && (0...Double(Self.maximumBorderMargin)).contains(margin)
            ? CGFloat(margin.rounded()) : 0
        let height = defaults.object(forKey: "tabHeight") as? Int ?? Self.defaultTabHeight
        tabHeight = Self.tabHeightRange.contains(height) ? height : Self.defaultTabHeight
        showTabBar = defaults.object(forKey: "showTabBar") as? Bool ?? true
        ignoreNotch = defaults.bool(forKey: "ignoreNotch")
        useNativeFullscreen = defaults.bool(forKey: "useNativeFullscreen")
        directoryMode = DirectoryMode(rawValue: defaults.string(forKey: "directoryMode") ?? "") ?? .inherit
        startCommand = defaults.string(forKey: "startCommand").flatMap { $0.isEmpty ? nil : $0 }
        emptyWindowTitle = defaults.bool(forKey: "emptyWindowTitle")
        useMetalRendering = enableMetalAtLaunch || defaults.object(forKey: "useMetalRendering") == nil
            || defaults.bool(forKey: "useMetalRendering")
        checkForUpdatesOnStartup = defaults.object(forKey: "checkForUpdatesOnStartup") as? Bool ?? true
    }

    func font(size: CGFloat) -> NSFont {
        if let fontFamily, let font = NSFontManager.shared.font(withFamily: fontFamily, traits: [], weight: 5, size: size) {
            return font
        }
        return .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    func reset() {
        scrollback = (unlimited: false, limit: Self.defaultScrollbackLimit)
        glassyWindow = false
        glassBlur = false
        glassOpacity = Self.defaultGlassOpacity
        backgroundColor = .black
        accentColor = NSColor(white: 0.22, alpha: 1)
        fontFamily = nil
        defaultFontSize = 13
        inactiveTextDimming = 0.3
        dimBackground = true
        borderMargin = 0
        tabHeight = Self.defaultTabHeight
        showTabBar = true
        ignoreNotch = false
        useNativeFullscreen = false
        directoryMode = .inherit
        startCommand = nil
        emptyWindowTitle = false
        useMetalRendering = true
        checkForUpdatesOnStartup = true
    }

    private func save(_ color: NSColor, key: String, change: Change) {
        defaults.set([Double(color.redComponent), Double(color.greenComponent), Double(color.blueComponent)], forKey: key)
        onChange?(change)
    }

    private static func opaque(_ color: NSColor) -> NSColor? {
        color.usingColorSpace(.sRGB)?.withAlphaComponent(1)
    }

    private static func color(_ defaults: UserDefaults, key: String) -> NSColor? {
        guard let rgb = defaults.array(forKey: key) as? [Double], rgb.count == 3,
              rgb.allSatisfy({ $0.isFinite && (0...1).contains($0) }) else { return nil }
        return NSColor(srgbRed: rgb[0], green: rgb[1], blue: rgb[2], alpha: 1)
    }
}
