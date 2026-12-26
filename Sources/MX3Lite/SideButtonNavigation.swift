import AppKit

/// How the app in front expects to be told to go back or forward.
enum SideButtonNavigation: Equatable {
    /// Command + [ and Command + ].
    case commandBracket
    /// Control + Command + Left and Right.
    case controlCommandArrow
    /// The standard mouse back and forward buttons.
    case mouseButton

    /// CGEvent numbers of the standard back and forward mouse buttons.
    static let backButton: Int64 = 3
    static let forwardButton: Int64 = 4

    // Apps that navigate with Command + [ and ]. Elsewhere that shortcut can
    // mean something else: code editors use it to change indentation.
    private static let bracketApps: Set<String> = [
        "com.apple.AppStore",
        "com.apple.Dictionary",
        "com.apple.finder",
        "com.apple.helpviewer",
        "com.apple.iBooksX",
        "com.apple.Maps",
        "com.apple.Music",
        "com.apple.news",
        "com.apple.Passwords",
        "com.apple.podcasts",
        "com.apple.Safari",
        "com.apple.SafariTechnologyPreview",
        "com.apple.systempreferences",
        "com.apple.TV",
        "com.hnc.Discord",
        "com.tinyspeck.slackmacgap",
        "notion.id"
    ]

    static func method(for bundleID: String?) -> SideButtonNavigation {
        guard let bundleID else { return .mouseButton }
        if bundleID == "com.apple.dt.Xcode" { return .controlCommandArrow }
        return bracketApps.contains(bundleID) ? .commandBracket : .mouseButton
    }

    static func frontAppID() -> String? {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }
}
