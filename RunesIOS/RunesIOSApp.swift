import AppIntents
import SwiftUI
import UIKit
import UserNotifications

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Lets `OrientationLock` know how the phone is held while the interface is upright.
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        if RunesIOSApp.snapshotName != nil { return true }
        UNUserNotificationCenter.current().delegate = self
        // Instantiate during launch, including a Core Bluetooth restoration launch.
        _ = SessionController.shared
        return true
    }
    /// A scene delegate of our own, so widget links arrive whatever is on screen: SwiftUI's
    /// `onOpenURL` only reaches the frontmost presentation, not `RootView` under a cover.
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = LinkSceneDelegate.self
        return configuration
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                             willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        return [.banner]
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                             didReceive response: UNNotificationResponse) async {
        let request = response.notification.request
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        if let id = request.content.userInfo["bridge"] as? String, request.identifier == "runes.bridge." + id {
            await ShortcutBridge.shared.tapped(id)
            return
        }
        guard request.identifier == "runes.pending.shortcut" || request.identifier.hasPrefix("runes.pending.shortcut."),
              let data = request.content.userInfo["shortcut"] as? Data else { return }
        Task { @MainActor in await ShortcutDelivery.tapped(data) }
    }
    /// Runes is a portrait app; one screen (Score) turns. See `OrientationLock`.
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationLock.allowed
    }
    func applicationProtectedDataDidBecomeAvailable(_ application: UIApplication) { VehicleControl.shared.unlocked() }
    func applicationDidBecomeActive(_ application: UIApplication) {
        lifecycle("foreground")
        if application.isProtectedDataAvailable { VehicleControl.shared.unlocked() }
    }
    func applicationWillResignActive(_ application: UIApplication) { lifecycle("inactive") }
    func applicationDidEnterBackground(_ application: UIApplication) { lifecycle("background") }
    func applicationWillEnterForeground(_ application: UIApplication) { lifecycle("inactive") }
    private func lifecycle(_ state: String) {
        guard RunesIOSApp.snapshotName == nil else { return }
        SessionController.shared.lifecycle(state)
    }
}

/// Hands `runes://app/<id>` links (from the Home Screen widgets) to `AppLinkRouter`.
final class LinkSceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        for context in connectionOptions.urlContexts { AppLinkRouter.shared.open(url: context.url) }
    }
    /// Before the first frame, so a chosen appearance never flashes the phone's.
    func sceneWillEnterForeground(_ scene: UIScene) { Appearance.chosen.apply(to: scene) }
    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        for context in URLContexts { AppLinkRouter.shared.open(url: context.url) }
    }
}

/// The app a widget or Live Activity link asked for, until `RootView` shows it.
@MainActor
final class AppLinkRouter: ObservableObject {
    static let shared = AppLinkRouter()

    struct Request: Equatable {
        var app: RunesApp
        /// Straight to what is running in it, from the Live Activity.
        var running = false
    }
    @Published var pending: Request?

    func open(url: URL) {
        guard let link = AppLink(url: url), let app = RunesApp(rawValue: link.rawValue) else { return }
        pending = Request(app: app, running: AppLink.isRunning(url))
    }
}

/// Which way the interface may face. Portrait everywhere, except while a screen that asks
/// for more is showing; leaving it turns the interface back upright.
@MainActor
enum OrientationLock {
    private(set) static var allowed: UIInterfaceOrientationMask = .portrait

    /// The landscape the phone is being held in, if any. The interface turns the opposite
    /// way to the device.
    private static var heldSideways: UIInterfaceOrientationMask? {
        switch UIDevice.current.orientation {
        case .landscapeLeft: .landscapeRight
        case .landscapeRight: .landscapeLeft
        default: nil
        }
    }

    static func set(_ mask: UIInterfaceOrientationMask) {
        guard mask != allowed else { return }
        allowed = mask
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                var controller = window.rootViewController
                while let current = controller {
                    current.setNeedsUpdateOfSupportedInterfaceOrientations()
                    controller = current.presentedViewController
                }
            }
            if mask == .portrait {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
            } else if let held = heldSideways, mask.contains(held) {
                // Opened with the phone already on its side: turn now, not at the next tilt.
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: held))
            }
        }
    }
}

@main
struct RunesIOSApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scenePhase

    /// DEBUG only: show one fixed screen for screenshots, without starting the session.
    static var snapshotName: String? {
        #if DEBUG
        ProcessInfo.processInfo.environment["RUNES_SNAPSHOT"]
        #else
        nil
        #endif
    }

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if let name = Self.snapshotName { SnapshotGallery(name: name) } else { live }
                #else
                live
                #endif
            }
            .followsChosenAppearance()
        }
    }

    private var live: some View {
        RootView(controller: .shared)
            .onChange(of: scenePhase, initial: true) { _, phase in
                switch phase {
                case .active: SessionController.shared.lifecycle("foreground")
                case .background: SessionController.shared.lifecycle("background")
                default: SessionController.shared.lifecycle("inactive")
                }
            }
    }
}

struct RunesProfileEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Runes Profile"
    static var defaultQuery = RunesProfileQuery()
    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct RunesProfileQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [RunesProfileEntity] {
        let profiles = try await suggestedEntities()
        return identifiers.compactMap { id in profiles.first { $0.id == id } }
    }

    func suggestedEntities() async throws -> [RunesProfileEntity] {
        await MainActor.run {
            MappingStore.shared.library.profiles.map { RunesProfileEntity(id: $0.id, name: $0.name) }
        }
    }
}

struct SetRunesProfile: AppIntent {
    static var title: LocalizedStringResource = "Set Runes Profile"
    static var description = IntentDescription("Switch the active gesture profile without opening Runes.")
    static var supportedModes: IntentModes { .background }
    @Parameter(title: "Profile") var profile: RunesProfileEntity
    static var parameterSummary: some ParameterSummary { Summary("Set Runes profile to \(\.$profile)") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let store = MappingStore.shared
        guard store.library.profiles.contains(where: { $0.id == profile.id }) else {
            throw $profile.needsValueError("Choose an existing Runes profile.")
        }
        if store.active.id == profile.id { VehicleControl.shared.profileChanged(store.active) }
        else { store.selectProfile(profile.id) }
        ActionFeedback.shared.begin("Profile · " + store.active.name)
        return .result(value: store.active.name)
    }
}

struct GetRunesProfile: AppIntent {
    static var title: LocalizedStringResource = "Get Current Runes Profile"
    static var description = IntentDescription("Get the active gesture profile name for use in a Shortcuts condition.")
    static var supportedModes: IntentModes { .background }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: MappingStore.shared.active.name)
    }
}

struct RunesTeslaConnected: AppIntent {
    static var title: LocalizedStringResource = "Is Runes Connected to Tesla"
    static var description = IntentDescription("Check the current Runes Bluetooth key connection without waking the car.")
    static var supportedModes: IntentModes { .background }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        .result(value: await VehicleControl.shared.isConnected())
    }
}

struct PendingRunesRequest: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Runes Request"
    static var defaultQuery = PendingRunesQuery()
    let id: String
    @Property(title: "Shortcut Name") var shortcutName: String
    @Property(title: "Text Input") var textInput: String
    @Property(title: "Request ID") var requestID: String
    @Property(title: "Is Test") var isTest: Bool
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(shortcutName)") }

    init(_ item: BridgeQueue.Item) {
        id = item.id
        requestID = item.id
        shortcutName = item.test ? "Runes Bridge Test" : item.request.name
        textInput = item.request.input ?? ""
        isTest = item.test
    }
}

struct PendingRunesQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [PendingRunesRequest] {
        await MainActor.run {
            identifiers.compactMap { ShortcutBridge.shared.claimedRequest($0).map(PendingRunesRequest.init) }
        }
    }
}

enum RunesBridgeError: LocalizedError {
    case unavailable
    var errorDescription: String? { "No pending Runes request. It may have expired or already been handled." }
}

struct GetPendingRunesShortcut: AppIntent {
    static var title: LocalizedStringResource = "Get Pending Shortcut"
    static var description = IntentDescription("Claim the next Runes request once. Use its Shortcut Name and Text Input with Run Shortcut.")
    static var supportedModes: IntentModes { .background }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<PendingRunesRequest> {
        guard let item = ShortcutBridge.shared.claim() else { throw RunesBridgeError.unavailable }
        return .result(value: PendingRunesRequest(item))
    }
}

struct AcknowledgeRunesShortcut: AppIntent {
    static var title: LocalizedStringResource = "Acknowledge Shortcut"
    static var description = IntentDescription("Mark a claimed Runes request as acknowledged after your automation finishes.")
    static var supportedModes: IntentModes { .background }
    @Parameter(title: "Request ID") var requestID: String
    static var parameterSummary: some ParameterSummary { Summary("Acknowledge Runes request \(\.$requestID)") }

    @MainActor func perform() async throws -> some IntentResult {
        guard ShortcutBridge.shared.acknowledge(requestID) else { throw RunesBridgeError.unavailable }
        return .result()
    }
}
