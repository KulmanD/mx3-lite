enum ConfigDefaults {
    static let threshold = 220.0
    static let gestureButton = 5
    static let backButton = 3
    static let forwardButton = 4
    static let gestureLeft = GestureAction.desktopRight
    static let gestureRight = GestureAction.desktopLeft
    static let gestureUp = GestureAction.missionControl
    static let gestureDown = GestureAction.appWindows
    static let gestureClick = GestureAction.disabled
    static let invertY = false
    static let actionBackend = ActionBackend.cgEvent
    static let invertVerticalScroll = true
    static let invertHorizontalScroll = false
    static let scrollMultiplier = 1.0
    static let smoothScroll = true
    static let smoothScrollMode = SmoothScrollMode.displayPaced
    static let smoothScrollFactor = 0.35
    static let scrollDeadzone = 0.0
    static let maxScrollStep = 5.0
    static let scrollAcceleration = 1.0
    static let freeSpinDamping = 0.75
    static let ratchetStepMultiplier = 1.0
    static let allowGlobalScrollTransform = false
    static let scrollTransformMode = ScrollTransformMode.mxMasterOnly
}
