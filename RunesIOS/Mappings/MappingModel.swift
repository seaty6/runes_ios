import Foundation

// The Mac app's mapping model (runes_mac/src/shortcuts.ts), ported for iPhone.
// Same gesture ids, the same combo rules (2–8 steps, hold/release pairing, the same timing
// choices) and the same idea of one action or several linked actions run in order.
// Keyboard shortcuts, mouse, radial menus and adjust don't exist on iPhone, so the action
// catalog is the iPhone's own.

// MARK: Gestures

/// One step a person can make. Raw values match the Mac app's gesture ids.
enum GestureKind: String, Codable, CaseIterable, Sendable, Hashable {
    case tapIndex = "tap-index", tapMiddle = "tap-middle", tapThumb = "tap-thumb"
    case doubleTapIndex = "double-tap-index", doubleTapMiddle = "double-tap-middle", doubleTapThumb = "double-tap-thumb"
    case holdIndex = "hold-index", holdMiddle = "hold-middle", holdThumb = "hold-thumb"
    case releaseIndex = "release-index", releaseMiddle = "release-middle", releaseThumb = "release-thumb"
    case swipeUp = "swipe-up", swipeDown = "swipe-down", swipeLeft = "swipe-left", swipeRight = "swipe-right"
    /// Combo-only motion steps, read from the band's orientation and gyroscope streams.
    case rotation, movement
    /// Combo-only: a shape traced with the wrist, recorded after the preceding gesture.
    case air

    /// Gestures that can be mapped on their own. A release only exists inside a combo.
    static let motions: [GestureKind] = [.tapIndex, .tapMiddle, .doubleTapIndex, .doubleTapMiddle, .holdIndex, .holdMiddle, .tapThumb, .doubleTapThumb, .holdThumb,
                                         .swipeUp, .swipeDown, .swipeLeft, .swipeRight]

    var name: String {
        switch self {
        case .tapIndex: "Tap index"
        case .tapThumb: "Tap thumb"
        case .tapMiddle: "Tap middle"
        case .doubleTapIndex: "Double tap index"
        case .doubleTapThumb: "Double tap thumb"
        case .doubleTapMiddle: "Double tap middle"
        case .holdIndex: "Tap and hold index"
        case .holdThumb: "Tap and hold thumb"
        case .holdMiddle: "Tap and hold middle"
        case .releaseIndex: "Release index"
        case .releaseThumb: "Release thumb"
        case .releaseMiddle: "Release middle"
        case .swipeUp: "Swipe up"
        case .swipeDown: "Swipe down"
        case .swipeLeft: "Swipe left"
        case .swipeRight: "Swipe right"
        case .rotation: "Rotation"
        case .movement: "Movement"
        case .air: "Air gesture"
        }
    }
    /// Short form for step chips.
    var shortName: String {
        switch self {
        case .tapIndex, .tapMiddle, .tapThumb: "Tap"
        case .doubleTapIndex, .doubleTapMiddle, .doubleTapThumb: "Double"
        case .holdIndex, .holdMiddle, .holdThumb: "Hold"
        case .releaseIndex, .releaseMiddle, .releaseThumb: "Release"
        case .swipeUp: "Up"
        case .swipeDown: "Down"
        case .swipeLeft: "Left"
        case .swipeRight: "Right"
        case .rotation: "Rotate"
        case .movement: "Move"
        case .air: "Air"
        }
    }
    var finger: String? {
        switch self {
        case .tapIndex, .doubleTapIndex, .holdIndex, .releaseIndex: "index"
        case .tapThumb, .doubleTapThumb, .holdThumb, .releaseThumb: "thumb"
        case .tapMiddle, .doubleTapMiddle, .holdMiddle, .releaseMiddle: "middle"
        default: nil
        }
    }
    var isHold: Bool { self == .holdIndex || self == .holdMiddle || self == .holdThumb }
    var isRelease: Bool { self == .releaseIndex || self == .releaseMiddle || self == .releaseThumb }
    var isMotion: Bool { self == .rotation || self == .movement }
    var isAir: Bool { self == .air }
    var isTap: Bool { self == .tapIndex || self == .tapMiddle || self == .tapThumb }
    var doubleTap: GestureKind? { self == .tapThumb ? .doubleTapThumb : self == .tapIndex ? .doubleTapIndex : self == .tapMiddle ? .doubleTapMiddle : nil }
    var release: GestureKind? { self == .holdThumb ? .releaseThumb : self == .holdIndex ? .releaseIndex : self == .holdMiddle ? .releaseMiddle : nil }

    /// The band's physical gesture, as `GestureInterpreter` reports it. Finger 1 is thumb, 2 is index, 3 is middle.
    init?(_ gesture: BandGesture) {
        let thumb = gesture.finger == 1, index = gesture.finger == 2, middle = gesture.finger == 3
        switch gesture.kind {
        case .tap: guard index || middle || thumb else { return nil }; self = thumb ? .tapThumb : index ? .tapIndex : .tapMiddle
        case .doubleTap: guard index || middle || thumb else { return nil }; self = thumb ? .doubleTapThumb : index ? .doubleTapIndex : .doubleTapMiddle
        case .holdBegan: guard index || middle || thumb else { return nil }; self = thumb ? .holdThumb : index ? .holdIndex : .holdMiddle
        case .holdEnded: guard index || middle || thumb else { return nil }; self = thumb ? .releaseThumb : index ? .releaseIndex : .releaseMiddle
        case .swipe(.up): self = .swipeUp
        case .swipe(.down): self = .swipeDown
        case .swipe(.left): self = .swipeLeft
        case .swipe(.right): self = .swipeRight
        }
    }
}

enum Axis: String, Codable, CaseIterable, Sendable, Hashable { case x, y, z }
enum RotationDirection: String, Codable, CaseIterable, Sendable, Hashable {
    case left, right, any
    /// Each carries the text-presentation selector, so iPhone draws a plain arrow and not the emoji.
    var arrow: String { switch self { case .left: "←\u{FE0E}"; case .right: "→\u{FE0E}"; case .any: "↔\u{FE0E}" } }
}

/// One combo step, saved in the Mac's format: `{"gesture": "rotation", "axis": "x", "direction": "left"}`.
/// Motion steps need an axis; a rotation may also need a direction (missing means either way).
/// An air step carries its shape: `{"gesture": "air", "air": {...}}`.
struct ComboStep: Codable, Hashable, Sendable {
    var gesture: GestureKind
    var axis: Axis?
    var direction: RotationDirection?
    var air: AirShape?

    init(_ gesture: GestureKind, axis: Axis? = nil, direction: RotationDirection? = nil, air: AirShape? = nil) {
        self.gesture = gesture
        self.axis = gesture.isMotion ? (axis ?? .x) : nil
        self.direction = gesture == .rotation ? (direction ?? .any) : nil
        self.air = gesture == .air ? air : nil
    }
    static func airShape(_ shape: AirShape) -> ComboStep { ComboStep(.air, air: shape) }
    static func rotation(_ axis: Axis, _ direction: RotationDirection = .any) -> ComboStep { ComboStep(.rotation, axis: axis, direction: direction) }
    static func movement(_ axis: Axis) -> ComboStep { ComboStep(.movement, axis: axis) }

    var name: String {
        switch gesture {
        case .rotation: "Rotate \(axis?.rawValue.uppercased() ?? "X") \((direction ?? .any).arrow)"
        case .movement: "Move \(axis?.rawValue.uppercased() ?? "X")"
        case .air: air?.name.flatMap { $0.isEmpty ? nil : "Air “\($0)”" } ?? gesture.name
        default: gesture.name
        }
    }
    /// Chip label; the icon beside it already shows a motion step's axis and direction.
    var shortName: String { gesture.shortName }

    /// Whether a recognized input fills this step. A rotation step set to "any" takes either way.
    func matches(_ input: ComboStep) -> Bool {
        guard input.gesture == gesture, input.axis == axis else { return false }
        // The engine reports a matched air shape with the step's own shape.
        if gesture == .air { return input.air == air }
        return gesture != .rotation || (direction ?? .any) == .any || direction == input.direction
    }

    private enum Keys: String, CodingKey { case gesture, axis, direction, air }
    init(from decoder: Decoder) throws {
        // The first iPhone build saved plain gesture ids.
        if let single = try? decoder.singleValueContainer(), let id = try? single.decode(GestureKind.self) { self.init(id); return }
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(try c.decode(GestureKind.self, forKey: .gesture), axis: try c.decodeIfPresent(Axis.self, forKey: .axis),
                  direction: try c.decodeIfPresent(RotationDirection.self, forKey: .direction),
                  air: try c.decodeIfPresent(AirShape.self, forKey: .air))
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(gesture, forKey: .gesture)
        try c.encodeIfPresent(axis, forKey: .axis)
        try c.encodeIfPresent(direction, forKey: .direction)
        try c.encodeIfPresent(air, forKey: .air)
    }
}

extension Array where Element == GestureKind {
    var steps: [ComboStep] { map { ComboStep($0) } }
}

extension Set where Element == GestureKind {
    /// A double tap arrives after the tap that began it and a hold ends with a release, so
    /// whoever takes one takes the other.
    var withPartners: Set<GestureKind> {
        var gestures = self
        if contains(.doubleTapThumb) { gestures.insert(.tapThumb) }
        if contains(.holdThumb) { gestures.insert(.releaseThumb) }
        if contains(.doubleTapIndex) { gestures.insert(.tapIndex) }
        if contains(.doubleTapMiddle) { gestures.insert(.tapMiddle) }
        if contains(.holdIndex) { gestures.insert(.releaseIndex) }
        if contains(.holdMiddle) { gestures.insert(.releaseMiddle) }
        return gestures
    }
}

enum ComboRules {
    /// The Mac app's timing choices, in milliseconds.
    static let times = [200, 300, 500, 750, 1000, 1500, 2000, 3000, 5000]
    static let defaultTime = 750
    /// No limit between steps: a started combo waits until another gesture ends it. iPhone only.
    static let noLimit = 0
    static func allows(time ms: Int?) -> Bool { ms.map { $0 == noLimit || times.contains($0) } ?? false }
    static let steps = 2...8
    static let actions = 1...16

    /// Fingers still held after these steps, or nil when a hold repeats or a release has no hold.
    static func activeHolds(_ steps: [ComboStep]) -> Set<String>? {
        var held = Set<String>()
        for step in steps.map(\.gesture) {
            guard let finger = step.finger else { continue }
            if step.isHold { if held.contains(finger) { return nil }; held.insert(finger) }
            if step.isRelease { if !held.contains(finger) { return nil }; held.remove(finger) }
        }
        return held
    }
    static func valid(_ steps: [ComboStep]) -> Bool {
        Self.steps.contains(steps.count) && activeHolds(steps) != nil && steps.allSatisfy { !$0.gesture.isMotion || $0.axis != nil }
            && airPlacementValid(steps) && steps.allSatisfy { !$0.gesture.isAir || ($0.air?.isValid ?? false) }
    }
    /// An air shape needs a gesture before it to start recording, and two can't be in a row.
    static func airPlacementValid(_ steps: [ComboStep]) -> Bool {
        steps.indices.allSatisfy { i in !steps[i].gesture.isAir || (i > 0 && !steps[i - 1].gesture.isAir) }
    }

    /// Steps that may follow the current ones without breaking hold/release order.
    static func allowedNext(after steps: [ComboStep]) -> [GestureKind] {
        let held = activeHolds(steps) ?? []
        return GestureKind.allCases.filter { kind in
            if kind.isAir { return !(steps.last?.gesture.isAir ?? true) }
            guard let finger = kind.finger else { return true }
            if kind.isHold { return !held.contains(finger) }
            if kind.isRelease { return held.contains(finger) }
            return true
        }
    }
    static func problem(_ steps: [ComboStep]) -> String? {
        if steps.count < Self.steps.lowerBound { return "A spell needs at least two steps." }
        if steps.count > Self.steps.upperBound { return "A spell can have up to eight steps." }
        if activeHolds(steps) == nil { return "Each release needs a hold before it, and a finger can’t be held twice." }
        if !airPlacementValid(steps) { return "An air gesture needs another gesture before it to start recording." }
        if steps.contains(where: { $0.gesture.isAir && !($0.air?.isValid ?? false) }) { return "Draw or record the air gesture’s shape." }
        return nil
    }
}

// MARK: Actions

enum HTTPMethod: String, Codable, CaseIterable, Sendable { case GET, POST, PUT, PATCH, DELETE }
enum HapticStyle: String, Codable, CaseIterable, Sendable { case light, medium, heavy, success, warning }
enum ProfileDirection: String, Codable, Sendable { case up, down }

/// What a Spotify action does to the person's current playback.
enum SpotifyCommand: String, Codable, CaseIterable, Sendable {
    case playPause, play, pause, next, previous, volumeUp, volumeDown, seekForward, seekBack, toggleShuffle, cycleRepeat, saveTrack
    /// Moves playback to the next of the person's Spotify devices, going round.
    case nextDevice

    var title: String {
        switch self {
        case .playPause: "Play / pause"
        case .play: "Play"
        case .pause: "Pause"
        case .next: "Next track"
        case .previous: "Previous track"
        case .volumeUp: "Volume up"
        case .volumeDown: "Volume down"
        case .seekForward: "Skip ahead 15 s"
        case .seekBack: "Back 15 s"
        case .toggleShuffle: "Shuffle on / off"
        case .cycleRepeat: "Repeat off / all / one"
        case .saveTrack: "Like current track"
        case .nextDevice: "Switch to next device"
        }
    }
}

enum VehicleAction: String, Codable, CaseIterable, Sendable {
    case playPause = "Play or pause"
    case next = "Next track"
    case previous = "Previous track"
    case volumeUp = "Volume up"
    case volumeDown = "Volume down"
    case favoriteNext = "Next favorite"
    case favoritePrevious = "Previous favorite"
    case seatOn = "Seat heater on"
    case seatOff = "Seat heater off"
    case seatUp = "Increase seat heat"
    case seatDown = "Decrease seat heat"
    case seatLow = "Seat heat low"
    case seatMedium = "Seat heat medium"
    case seatHigh = "Seat heat high"
    case coolLow = "Seat cooling low"
    case coolMedium = "Seat cooling medium"
    case coolHigh = "Seat cooling high"
    case coolOff = "Seat cooling off"
    case autoSeatOn = "Automatic seat climate on"
    case autoSeatOff = "Automatic seat climate off"
    case wheelOn = "Steering wheel heat on"
    case wheelOff = "Steering wheel heat off"
    case climateOn = "Climate on"
    case climateOff = "Climate off"
    case maxOn = "Max defrost on"
    case maxOff = "Max defrost off"
    case keep = "Keep climate on"
    case dog = "Dog Mode"
    case camp = "Camp Mode"
    case keeperOff = "Turn off Keep, Dog or Camp"
    case bioOn = "Bioweapon Defense on"
    case bioOff = "Bioweapon Defense off"
    case overheat = "Cabin overheat protection"
    case fanOnly = "Cabin overheat fan only"
    case overheatOff = "Cabin overheat protection off"
    case overheatLow = "Overheat threshold low"
    case overheatMedium = "Overheat threshold medium"
    case overheatHigh = "Overheat threshold high"
    case vent = "Vent windows"
    case windows = "Close windows"
    case frunk = "Open frunk"
    case trunk = "Open trunk"
    case closeTrunk = "Close trunk"
    case garage = "Trigger HomeLink"
    case openPort = "Open charge port"
    case closePort = "Close charge port"
    case chargeStart = "Start charging"
    case chargeStop = "Stop charging"
    case limit = "Set charge limit"
    case amps = "Set charging current"
    case startSchedule = "Schedule daily charging"
    case stopSchedule = "Disable scheduled charging"
    case departure = "Schedule preconditioning"
    case clearDeparture = "Clear scheduled departure"
    case lock = "Lock doors"
    case unlock = "Unlock doors"
    case sentryOn = "Sentry Mode on"
    case sentryOff = "Sentry Mode off"
    case valetOn = "Valet Mode on"
    case valetOff = "Valet Mode off"
    case wake = "Wake vehicle"
    case drive = "Authorize remote drive"
    case flash = "Flash lights"
    case honk = "Honk horn"

    static let sections: [(title: String, actions: [Self])] = [
        ("Media", [.playPause, .next, .previous, .volumeUp, .volumeDown, .favoriteNext, .favoritePrevious]),
        ("Seats & wheel", [.seatOn, .seatOff, .seatUp, .seatDown, .seatLow, .seatMedium, .seatHigh, .coolLow, .coolMedium, .coolHigh, .coolOff, .autoSeatOn, .autoSeatOff, .wheelOn, .wheelOff]),
        ("Climate", [.climateOn, .climateOff, .maxOn, .maxOff, .keep, .dog, .camp, .keeperOff]),
        ("Air quality", [.bioOn, .bioOff, .overheat, .fanOnly, .overheatOff, .overheatLow, .overheatMedium, .overheatHigh]),
        ("Windows, storage & garage", [.vent, .windows, .frunk, .trunk, .closeTrunk, .garage]),
        ("Charging", [.openPort, .closePort, .chargeStart, .chargeStop, .limit, .amps]),
        ("Schedules", [.startSchedule, .stopSchedule, .departure, .clearDeparture]),
        ("Security", [.lock, .unlock, .sentryOn, .sentryOff, .valetOn, .valetOff]),
        ("Vehicle", [.wake, .drive, .flash, .honk]),
    ]

    var needsPIN: Bool { self == .valetOn || self == .valetOff }
    var needsConfirmation: Bool {
        switch self {
        case .vent, .windows, .frunk, .trunk, .closeTrunk, .garage, .unlock, .drive,
             .valetOn, .valetOff, .sentryOff, .dog, .keeperOff, .honk, .amps, .limit,
             .startSchedule, .stopSchedule, .departure, .clearDeparture: true
        default: false
        }
    }
}

enum ScaleTarget: String, Codable, CaseIterable, Sendable {
    case disabled = "Off"
    case driver = "Driver temperature"
    case passenger = "Passenger temperature"
    case carVolume = "Car volume"
    case brightness = "Phone brightness"

    var vehicle: Bool { self == .driver || self == .passenger || self == .carVolume }
    var climate: Bool { self == .driver || self == .passenger }
}

struct DialBinding: Codable, Hashable, Sendable {
    var target: ScaleTarget = .disabled
}

enum ShortcutRoute: String, Codable, CaseIterable, Sendable {
    case automatic = "Automatic"
    case bridge = "Always use bridge"
    case named = "Dedicated notification"
    case tap = "Tap to run"
    case direct = "Foreground only"

    func resolved(active: Bool, bridgeEnabled: Bool) -> Self {
        guard self == .automatic else { return self }
        return active ? .direct : bridgeEnabled ? .bridge : .tap
    }

    func detail(bridgeEnabled: Bool) -> String {
        switch self {
        case .automatic: bridgeEnabled ? "Direct on screen · bridge in background" : "Direct on screen · tap in background"
        case .bridge: "Uses the shared Runes Bridge automation, even on screen."
        case .named: "One notification trigger for this Shortcut. Its name appears on the Lock Screen. No text input."
        case .tap: "Always wait for a notification tap."
        case .direct: "Open Shortcuts only when Runes is on screen."
        }
    }

    static func trigger(_ name: String) -> String {
        "Runes · " + name.trimmingCharacters(in: .whitespacesAndNewlines) + " · Run"
    }
}

enum MappingAction: Codable, Hashable, Sendable {
    case openURL(String)
    case runShortcut(String, input: String? = nil, route: ShortcutRoute? = nil)
    case apiCall(method: HTTPMethod, url: String, headers: [String: String], body: String, timeoutMs: Int)
    case notify(title: String, body: String)
    case copyText(String)
    case haptic(HapticStyle)
    case wait(ms: Int)
    case changeProfile(String)
    case moveProfile(ProfileDirection)
    case spotify(SpotifyCommand)
    case tesla(VehicleAction)

    enum Kind: String, CaseIterable, Identifiable, Sendable {
        case tesla, runShortcut, openURL, spotify, apiCall, notify, copyText, haptic, wait, changeProfile, moveProfile
        var id: String { rawValue }
        var title: String {
            switch self {
            case .runShortcut: "Run an Apple Shortcut"
            case .openURL: "Open a link or app"
            case .apiCall: "Call a web API"
            case .notify: "Show a notification"
            case .copyText: "Copy text"
            case .haptic: "Haptic"
            case .wait: "Wait"
            case .changeProfile: "Switch to profile"
            case .moveProfile: "Next or previous profile"
            case .spotify: "Control Spotify"
            case .tesla: "Tesla action"
            }
        }
        var group: String {
            switch self {
            case .tesla: "Tesla"
            case .runShortcut, .openURL, .spotify: "Apps"
            case .apiCall, .notify, .copyText: "Send"
            case .haptic, .wait: "Feedback & timing"
            case .changeProfile, .moveProfile: "Profiles"
            }
        }
        /// These actions require foreground access regardless of their settings.
        var needsForeground: Bool { self == .openURL || self == .copyText || self == .haptic }
        var template: MappingAction {
            switch self {
            case .runShortcut: .runShortcut("")
            case .openURL: .openURL("")
            case .apiCall: .apiCall(method: .POST, url: "https://", headers: [:], body: "", timeoutMs: 10_000)
            case .notify: .notify(title: "Runes", body: "")
            case .copyText: .copyText("")
            case .haptic: .haptic(.medium)
            case .wait: .wait(ms: 500)
            case .changeProfile: .changeProfile("")
            case .moveProfile: .moveProfile(.down)
            case .tesla: .tesla(.seatOn)
            case .spotify: .spotify(.playPause)
            }
        }
    }

    var foregroundShortcut: Bool {
        if case .runShortcut(_, _, .direct) = self { return true }
        return false
    }

    var kind: Kind {
        switch self {
        case .openURL: .openURL
        case .runShortcut: .runShortcut
        case .apiCall: .apiCall
        case .notify: .notify
        case .copyText: .copyText
        case .haptic: .haptic
        case .wait: .wait
        case .changeProfile: .changeProfile
        case .moveProfile: .moveProfile
        case .tesla: .tesla
        case .spotify: .spotify
        }
    }

    func label(profiles: [MappingProfile] = []) -> String {
        switch self {
        case .openURL(let url): return url.isEmpty ? "Open a link" : "Open \(Self.host(url))"
        case .runShortcut(let name, _, _): return name.isEmpty ? "Run a shortcut" : "Run “\(name)”"
        case .apiCall(let method, let url, _, _, _): return "\(method.rawValue) \(Self.host(url))"
        case .notify(let title, let body): return "Notify “\(body.isEmpty ? title : body)”"
        case .copyText(let text): return "Copy “\(text.prefix(24))”"
        case .haptic(let style): return "\(style.rawValue.capitalized) haptic"
        case .wait(let ms): return ms % 1000 == 0 ? "Wait \(ms / 1000) s" : "Wait \(String(format: "%.1f", Double(ms) / 1000)) s"
        case .changeProfile(let id): return "Switch to \(profiles.first { $0.id == id }?.name ?? "a profile")"
        case .moveProfile(let direction): return direction == .down ? "Next profile" : "Previous profile"
        case .tesla(let command): return "Tesla · \(command.rawValue)"
        case .spotify(let command): return "Spotify: \(command.title)"
        }
    }


    private static func host(_ text: String) -> String {
        if let url = URL(string: text), let host = url.host(), !host.isEmpty { return host }
        return text.isEmpty ? "—" : String(text.prefix(28))
    }

    /// Mirrors the Mac validators: what a saved action must look like to run.
    var problem: String? {
        switch self {
        case .openURL(let text):
            guard let url = URL(string: text.trimmingCharacters(in: .whitespaces)), let scheme = url.scheme, !scheme.isEmpty else { return "Enter a link, like https://example.com or music://." }
            return nil
        case .runShortcut(let name, let input, let route):
            if route == .named && !(input ?? "").isEmpty { return "Clear the input or use the shared bridge." }
            return name.trimmingCharacters(in: .whitespaces).isEmpty ? "Enter the shortcut’s exact name." : nil
        case .apiCall(_, let text, let headers, _, let timeoutMs):
            guard let url = URL(string: text), ["http", "https"].contains(url.scheme ?? ""), url.host() != nil else { return "Enter an http or https URL." }
            if url.user() != nil || url.password() != nil { return "Put credentials in a header, not the URL." }
            if headers.keys.contains(where: { $0.isEmpty || $0.contains(where: { $0.isWhitespace || $0 == ":" }) }) { return "Header names can’t contain spaces or colons." }
            if headers.values.contains(where: { $0.contains(where: \.isNewline) }) { return "Header values must be one line." }
            if !(1000...120_000).contains(timeoutMs) { return "Timeout must be 1–120 seconds." }
            return nil
        case .notify(let title, let body): return title.isEmpty && body.isEmpty ? "Enter a message." : nil
        case .copyText(let text): return text.isEmpty ? "Enter the text to copy." : nil
        case .wait(let ms): return (50...30_000).contains(ms) ? nil : "Wait 0.05–30 seconds."
        case .changeProfile(let id): return id.isEmpty ? "Choose a profile." : nil
        case .haptic, .moveProfile, .spotify, .tesla: return nil
        }
    }
}

// MARK: Mappings and profiles

/// One gesture or combo and what it does. Single gestures use the gesture's id; combos use "combo-<uuid>".
struct Mapping: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var enabled: Bool
    /// One action, or several run in order (the Mac's "sequence").
    var actions: [MappingAction]
    /// Combos only.
    var steps: [ComboStep]?
    var intervalMs: Int?
    /// Optional name for a combo.
    var name: String?

    var isCombo: Bool { steps != nil }
    var motion: GestureKind? { isCombo ? nil : GestureKind(rawValue: id).flatMap { GestureKind.motions.contains($0) ? $0 : nil } }
    /// Combos with rotation or movement steps need the band's motion streams.
    var usesMotion: Bool { steps?.contains { $0.gesture.isMotion || $0.gesture.isAir } ?? false }
    var hasActions: Bool { !actions.isEmpty }
    /// The finger letting go, when the gesture or combo ends with that finger held.
    var endingRelease: GestureKind? { (steps?.last?.gesture ?? motion)?.release }
    /// Whether the gesture, or any step of the combo, is one of `gestures`.
    func uses(_ gestures: Set<GestureKind>) -> Bool {
        if let steps { return steps.contains { gestures.contains($0.gesture) } }
        return motion.map(gestures.contains) ?? false
    }
    /// Live only when enabled, complete and valid.
    var isLive: Bool {
        guard enabled, ComboRules.actions.contains(actions.count), actions.allSatisfy({ $0.problem == nil }) else { return false }
        if let steps { return ComboRules.valid(steps) && ComboRules.allows(time: intervalMs) }
        return motion != nil
    }

    /// The key both apps use for a gesture or combo (RelayWire.Binding.trigger).
    var trigger: String {
        guard let steps else { return id }
        return steps.map { step in
            switch step.gesture {
            case .rotation: "rotation:\(step.axis?.rawValue ?? "x"):\((step.direction ?? .any).rawValue)"
            case .movement: "movement:\(step.axis?.rawValue ?? "x")"
            default: step.gesture.rawValue
            }
        }.joined(separator: " ")
    }

    static func gesture(_ kind: GestureKind) -> Mapping { Mapping(id: kind.rawValue, enabled: false, actions: []) }
    static func newCombo() -> Mapping {
        Mapping(id: "combo-\(UUID().uuidString.lowercased())", enabled: true, actions: [], steps: [], intervalMs: ComboRules.defaultTime)
    }
}

struct MappingProfile: Codable, Identifiable, Hashable, Sendable {
    /// The Mac's profile icon keys (MenuIcons.tsx `profileIcons`).
    static let icons = ProfileIcon.keys
    var id: String
    var name: String
    var icon: String
    var mappings: [Mapping]
    var indexDial: DialBinding?
    var thumbDial: DialBinding?
    var middleDial: DialBinding?

    func dial(_ finger: UInt64) -> DialBinding {
        (finger == 1 ? thumbDial : finger == 2 ? indexDial : middleDial) ?? DialBinding()
    }

    func dialOwns(_ mapping: Mapping) -> Bool {
        (dial(1).target != .disabled && mapping.uses([.holdThumb, .releaseThumb])) ||
        (dial(2).target != .disabled && mapping.uses([.holdIndex, .releaseIndex])) ||
        (dial(3).target != .disabled && mapping.uses([.holdMiddle, .releaseMiddle]))
    }

    static func car() -> MappingProfile {
        var p = MappingProfile(id: "runes-car", name: "Car", icon: "car", mappings: [
            Mapping(id: GestureKind.doubleTapMiddle.rawValue, enabled: true, actions: [.tesla(.seatOn)]),
            Mapping(id: GestureKind.doubleTapIndex.rawValue, enabled: true, actions: [.runShortcut("")])
        ]).normalized()
        p.indexDial = DialBinding(target: .driver)
        p.middleDial = DialBinding(target: .passenger)
        return p
    }

    static func new(name: String, icon: String = "home") -> MappingProfile {
        MappingProfile(id: UUID().uuidString.lowercased(), name: name, icon: icon, mappings: []).normalized()
    }

    /// Every motion has a row; combos follow in their saved order. Invalid entries are dropped.
    func normalized() -> MappingProfile {
        var copy = self
        if !Self.icons.contains(icon) { copy.icon = ProfileIcon.fallback }
        let gestures = GestureKind.motions.map { kind in mappings.first { $0.id == kind.rawValue } ?? .gesture(kind) }
        let combos = mappings.filter { $0.id.hasPrefix("combo-") && $0.steps != nil }
        copy.mappings = gestures + combos
        return copy
    }
    var gestures: [Mapping] { mappings.filter { !$0.isCombo } }
    var combos: [Mapping] { mappings.filter(\.isCombo) }
}

struct MappingLibrary: Codable, Sendable {
    var profiles: [MappingProfile]
    var activeID: String
    /// The combo that hands the band between a running app's controls and these mappings
    /// (`SwitchControls`). It belongs to no profile, so it is the same in all of them.
    var switchControls: SwitchCombo? = nil

    static let initial: MappingLibrary = {
        let main = MappingProfile(id: "main", name: "Main", icon: "home", mappings: []).normalized()
        return MappingLibrary(profiles: [main], activeID: main.id)
    }()

    var active: MappingProfile { profiles.first { $0.id == activeID } ?? profiles[0] }

    func normalized() -> MappingLibrary {
        var copy = self
        copy.profiles = profiles.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }.map { $0.normalized() }
        if copy.profiles.isEmpty { return .initial }
        if !copy.profiles.contains(where: { $0.id == activeID }) { copy.activeID = copy.profiles[0].id }
        return copy
    }
}

/// The steps of the switch-controls combo and the time allowed between them. See `SwitchControls`.
struct SwitchCombo: Codable, Hashable, Sendable {
    var steps: [ComboStep]
    var intervalMs = ComboRules.defaultTime
}

enum DriverZones: String, CaseIterable {
    case matching = "Link if equal"
    case separate = "Driver only"
    case linked = "Both zones"

    static let defaultMode: DriverZones = .linked
}

/// Decide once per pinch so the two setpoints cannot drift between writes.
struct CarScale {
    let target: ScaleTarget
    let linked: Bool
    private let driver: Double
    private let passenger: Double
    private let base: Double
    private let maximum: Double

    init?(target: ScaleTarget, driver: Double?, passenger: Double?, volume: Double?, maximum: Double?, zones: DriverZones = .defaultMode) {
        self.target = target
        if target.climate {
            guard let d = driver, let p = passenger, (15...30).contains(d), (15...30).contains(p) else { return nil }
            linked = target == .driver && (zones == .linked || (zones == .matching && abs(d - p) < 0.01))
            self.driver = d; self.passenger = p
            base = target == .driver ? d : p
            self.maximum = 28
        } else {
            guard target == .carVolume, let v = volume, let max = maximum, (1...11).contains(max), (0...max).contains(v) else { return nil }
            linked = false
            self.driver = 0; self.passenger = 0
            base = v; self.maximum = max
        }
    }
    // Stop accumulating wrist travel at the climate limits so a reversal
    // immediately moves away from the end of the scale.
    var dialLimits: ClosedRange<Int> {
        if target == .driver {
            let start = Int((base * 1.8 + 32).rounded())
            return (50 + min(0, 59 - start))...(50 + max(0, 82 - start))
        }
        if target == .passenger {
            return (50 + min(0, Int(floor((15 - base) * 2))))...(50 + max(0, Int(ceil((28 - base) * 2))))
        }
        return 0...100
    }
    func adjusted(_ steps: Int) -> Double {
        if steps == 0 { return base }
        if target == .driver {
            let fahrenheit = (base * 1.8 + 32).rounded() + Double(steps)
            // Quantize to the car’s half-degree settings. 28°C may display as HI.
            let celsius = ((fahrenheit - 32) / 1.8 * 2).rounded() / 2
            return min(27.5, max(15, celsius))
        }
        if target.climate { return min(28, max(15, base + Double(steps) * 0.5)) }
        return min(maximum, max(0, base + Double(steps) * 0.1))
    }
    func temperatures(_ steps: Int) -> (Double, Double)? {
        guard target.climate else { return nil }
        let next = adjusted(steps)
        return target == .driver ? (next, linked ? next : passenger) : (driver, next)
    }
    func percent(_ steps: Int) -> Int {
        let low = target.climate ? 15.0 : 0
        return max(0, min(100, Int(((adjusted(steps) - low) / (maximum - low) * 100).rounded())))
    }
    func label(_ steps: Int) -> String {
        if target == .driver { return String(format: "%.0f°F", adjusted(steps) * 1.8 + 32) }
        return target.climate ? String(format: "%.1f°C", adjusted(steps)) : "\(percent(steps))%"
    }
}
