enum GestureAction: String, Codable, CaseIterable {
    case desktopLeft
    case desktopRight
    case missionControl
    case appWindows
    case showDesktop
    case disabled
}

/// The action for each way of using the gesture button.
struct GestureConfig: Codable, Equatable {
    var left: GestureAction
    var right: GestureAction
    var up: GestureAction
    var down: GestureAction
    var click: GestureAction

    static let `default` = GestureConfig(
        left: ConfigDefaults.gestureLeft,
        right: ConfigDefaults.gestureRight,
        up: ConfigDefaults.gestureUp,
        down: ConfigDefaults.gestureDown,
        click: ConfigDefaults.gestureClick
    )

    func action(for direction: ArrowDirection) -> GestureAction {
        switch direction {
        case .left: return left
        case .right: return right
        case .up: return up
        case .down: return down
        }
    }

    /// Files written before gestures were selectable described them with two
    /// other settings. Keep their behavior.
    static func legacy(invertDesktopDirection: Bool?, downAction: String?) -> GestureConfig {
        var config = GestureConfig.default
        if let invertDesktopDirection {
            config.left = invertDesktopDirection ? .desktopRight : .desktopLeft
            config.right = invertDesktopDirection ? .desktopLeft : .desktopRight
        }
        if downAction == "disabled" {
            config.down = .disabled
        }
        return config
    }

    init(left: GestureAction, right: GestureAction, up: GestureAction, down: GestureAction, click: GestureAction) {
        self.left = left
        self.right = right
        self.up = up
        self.down = down
        self.click = click
    }

    /// Missing or unknown entries keep the value from `fallback`.
    init<Key: CodingKey>(from container: KeyedDecodingContainer<Key>, key: Key, fallback: GestureConfig) {
        self = fallback
        guard let gestures = try? container.nestedContainer(keyedBy: CodingKeys.self, forKey: key) else {
            return
        }
        func action(_ key: CodingKeys, _ fallback: GestureAction) -> GestureAction {
            (try? gestures.decode(GestureAction.self, forKey: key)) ?? fallback
        }
        left = action(.left, fallback.left)
        right = action(.right, fallback.right)
        up = action(.up, fallback.up)
        down = action(.down, fallback.down)
        click = action(.click, fallback.click)
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case left
        case right
        case up
        case down
        case click
    }
}
