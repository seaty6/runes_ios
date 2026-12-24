import Foundation
import Combine
import SwiftUI
import UIKit
import CoreBluetooth
import UserNotifications

@MainActor
final class SessionController: ObservableObject {
    static let shared = SessionController()
    @Published private(set) var snapshot = SessionSnapshot()
    @Published private(set) var loginRequest: MetaLoginRequest?
    @Published private(set) var isSigningIn = false
    /// One plain sentence for a sign-in or import problem. Detail goes to the journal.
    @Published var uiError: String?
    @Published private(set) var relayStatus = "Pair a Mac test receiver to begin."
    @Published private(set) var bluetoothAuthorization = CBManager.authorization
    @Published private(set) var setupComplete: Bool
    private let relay = PhoneRelay()
    let gestures: AsyncStream<GestureEvent>
    private let eventContinuation: AsyncStream<GestureEvent>.Continuation
    private let core: SessionCore
    private let live = LiveActivityController()
    private var profileWatch: AnyCancellable?
    private var switchWatch: AnyCancellable?
    private var authTask: Task<Void, Never>?
    private var setupAuthorization = BandSetupAuthorization()
    private var pairTasks: [UUID: Task<Void, Never>] = [:]
    private var loginContinuation: CheckedContinuation<URL, Error>?
    private var foreground = false
    private var bluetoothStarted = false
    private var retryTask: UIBackgroundTaskIdentifier = .invalid
    private let tapHaptic = UIImpactFeedbackGenerator(style: .light)
    private let holdHaptic = UIImpactFeedbackGenerator(style: .medium)
    private let swipeHaptic = UIImpactFeedbackGenerator(style: .soft)
    private var motionDemand = false
    /// Gestures each running app has taken; mappings that use any of them are off meanwhile.
    private var reservations: [RunesApp: Set<GestureKind>] = [:]

    private init() {
        let stream = AsyncStream<GestureEvent>.makeStream(bufferingPolicy: .bufferingNewest(200))
        gestures = stream.stream; eventContinuation = stream.continuation
        // Existing installs that already chose a band skip onboarding.
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Preferences.setupComplete) == nil, defaults.string(forKey: "selectedBand") != nil {
            defaults.set(true, forKey: Preferences.setupComplete)
        }
        setupComplete = defaults.bool(forKey: Preferences.setupComplete)
        core = SessionCore()
        core.onSnapshot = { [weak self] state in Task { @MainActor in self?.apply(state) } }
        core.onGesture = { [weak self] event in Task { @MainActor in self?.eventContinuation.yield(event) } }
        core.onBandGesture = { [weak self] gesture in Task { @MainActor in self?.react(to: gesture) } }
        core.onOwnership = { [weak self] step, session, attempt in Task { @MainActor in self?.performOwnership(step, session: session, attempt: attempt) } }
        core.onRetryWait = { [weak self] waiting in Task { @MainActor in self?.holdExecution(waiting) } }
        let session = core
        relay.onDemand = { [weak session] demand in
            session?.transport.perform { [weak session] in session?.setRelayDemand(demand) }
        }
        relay.onDiagnostic = { [weak session] message in
            session?.transport.perform { [weak session] in session?.recordRelayDiagnostic(message) }
        }
        relay.onStatus = { [weak self] status in
            Task { @MainActor in
                self?.relayStatus = status
                self?.live.setMac(connected: status.hasPrefix("Connected"))
            }
        }
        core.onRelayReady = { [weak relay] in relay?.setReady($0) }
        // Rotation and movement are detected on the transport queue; only detected steps hop to the main actor.
        let motion = MotionBox()
        core.onMotion = { kind, values in
            let steps = kind == .orientation ? [motion.detector.orientation(values)].compactMap { $0 }
                      : kind == .gyro ? motion.detector.gyroscope(values) : []
            for step in steps {
                Task { @MainActor in
                    let mappings = MappingStore.shared
                    mappings.receive(step)
                }
            }
            // Air gestures trace the raw orientation.
            if kind == .orientation {
                Task { @MainActor in
                    MappingStore.shared.orientation(values)
                }
            }
        }
        MappingStore.shared.onMotionDemand = { [weak self] on in self?.motionDemand = on; self?.pushMotionDemand() }
        let scope = ScopeFeed()
        core.onEMG = { values in scope.ingest(values) }
        core.onEMGStatus = { text in Task { @MainActor in ScopeModel.shared.emgStatus = text } }
        Rotary.shared.onDemand = { [weak session] active in
            session?.transport.perform { [weak session] in session?.setDial(active) }
        }
        core.onDial = { values, time in
            Task { @MainActor in Rotary.shared.orientation(values, at: time) }
        }
        ScopeModel.shared.onChange = { [weak self] id in
            guard let self else { return }
            let enabled = id != nil
            self.core.transport.perform { [weak core = self.core] in
                scope.select(id)
                core?.setLocalEMG(enabled)
            }
        }
        ScoreAudio.shared.onBandBuzz = { [core] buzz in core.transport.perform { core.buzzBand(buzz) } }
        relay.onBuzz = { [core] buzz in core.transport.perform { core.buzzBand(buzz) } }
        ScoreStore.shared.onReserve = { [weak self] in self?.reserve($0, for: .score) }
        ReelsStore.shared.onReserve = { [weak self] in self?.reserve($0, for: .reels) }
        ScoreStore.shared.onActivity = { [weak self] state, alert in self?.live.show(score: state, alert: alert) }
        ScoreStore.shared.onCue = { ScoreAudio.shared.play($0, with: ScoreStore.shared.controls.sounds) }
        ScoreStore.shared.onLive = { ScoreAudio.shared.setLive($0) }
        profileWatch = MappingStore.shared.$library.map(\.active.icon).removeDuplicates()
            .sink { [weak self] icon in self?.live.setProfile(icon: icon) }
        // The combo that switches between a running app's controls and the regular mappings.
        ControlSwitch.shared.onChange = { [weak self] announce in self?.controlsChanged(announce: announce) }
        switchWatch = MappingStore.shared.$library.map(\.switchControls).removeDuplicates()
            .sink { ControlSwitch.shared.setCombo($0) }
        core.onRelayEvent = { [weak relay] in relay?.forward($0) }
        MappingStore.shared.onBindings = { [weak relay] in relay?.setBindings($0) }
        WakeProbe.shared.start { [weak session] message in
            session?.transport.perform { [weak session] in session?.recordRelayDiagnostic(message) }
        }
        // Creating a Bluetooth manager shows the permission prompt, so on a fresh install
        // it waits for the onboarding step that explains it. Existing users and
        // restoration launches (permission already granted) start immediately.
        let decided = CBManager.authorization != .notDetermined
        core.start(bluetooth: false)
        if decided || setupComplete { startBluetooth() }
    }

    private func reserve(_ gestures: Set<GestureKind>, for app: RunesApp) {
        reservations[app] = gestures
        MappingStore.shared.reserve(reservations.values.reduce(into: Set()) { $0.formUnion($1) })
        // An app that started or ended changes who the switch-controls combo belongs to.
        ControlSwitch.shared.refresh()
    }

    /// Tells the Live Activity who has the band: with the regular controls it shows the band
    /// status instead of the app. When a person switched, two
    /// notes say which way: rising into the app's controls, falling back to the regular ones.
    /// A locked phone may not be able to start a sound, so there the Live Activity alerts too.
    private func controlsChanged(announce: Bool) {
        let controls = ControlSwitch.shared
        var alert: LiveAlert?
        if announce, let app = controls.app {
            ActionFeedback.shared.begin(controls.regular ? "Regular controls" : "\(app.title) controls")
            let notes: [Double] = controls.regular ? [587, 392] : [392, 587]
            Task { @MainActor in
                for (index, pitch) in notes.enumerated() {
                    if index > 0 { try? await Task.sleep(for: .milliseconds(150)) }
                    ScoreAudio.shared.preview(.pluck, pitch: pitch, volume: 0.8)
                }
            }
            if !foreground {
                alert = LiveAlert(title: controls.regular ? "Regular controls" : "\(app.title) controls",
                                  body: controls.comboName.map { "\($0) to switch back" } ?? "")
            }
        }
        live.show(regular: controls.regular, alert: alert)
    }

    private func pushMotionDemand() {
        let on = motionDemand
        core.transport.perform { [weak core] in core?.setLocalMotion(on) }
    }

    // MARK: Bluetooth

    func startBluetooth() {
        guard !bluetoothStarted else { return }
        bluetoothStarted = true
        core.startBluetooth()
        relay.start()
    }
    private func apply(_ state: SessionSnapshot) {
        let previousBattery = snapshot.battery
        if state.state != .streaming {
            if Rotary.shared.held { Rotary.shared.cancel() }
            ScopeModel.shared.set(false)
        }
        if snapshot.state != state.state { CommandHistory.shared.add("Band", state.state.title) }
        snapshot = state
        bluetoothAuthorization = CBManager.authorization
        // Auto-reconnect at launch never goes through connect(); start the activity here too.
        if foreground, state.wantsConnection { live.start() }
        live.update(state)
        if !state.wantsConnection {
            for task in pairTasks.values { task.cancel() }; pairTasks.removeAll()
        }
        if let level = state.battery, level != previousBattery { BatteryAlerts.observe(level) }
    }
    /// Runs gesture mappings, then one haptic per physical gesture; the end of a hold is silent.
    private func react(to gesture: BandGesture) {
        let log = CommandHistory.shared
        if gesture.kind != .holdEnded {
            ActionFeedback.shared.begin()
            Rotary.shared.clearMessage()
        }
        let kind = GestureKind(gesture)
        log.add("Gesture", "\(kind?.name ?? gesture.title) · \(MappingStore.shared.active.name)")
        // While an editor listens for steps (`paused`), gestures reach it and nothing else.
        if Rotary.shared.held && (MappingStore.shared.paused || gesture.kind == .holdEnded) {
            if MappingStore.shared.paused { Rotary.shared.cancel() }
            else if Rotary.shared.consume(gesture, left: snapshot.hand == .left) { return }
        }
        if MappingStore.shared.paused {
            MappingStore.shared.receive(gesture)
        } else if ScoreStore.shared.consume(gesture) {
            log.add("Gesture", "Handled by Score")
        } else if ReelsStore.shared.consume(gesture) {
            log.add("Gesture", "Handled by Reels")
        } else if !Rotary.shared.consume(gesture, left: snapshot.hand == .left) {
            MappingStore.shared.receive(gesture)
        }
        guard foreground, UserDefaults.standard.object(forKey: Preferences.haptics) as? Bool ?? true else { return }
        switch gesture.kind {
        case .tap, .doubleTap: tapHaptic.impactOccurred()
        case .holdBegan: holdHaptic.impactOccurred()
        case .swipe: swipeHaptic.impactOccurred(intensity: 0.8)
        case .holdEnded: break
        }
    }
    /// A timed retry must be able to fire even if iOS would otherwise suspend the app.
    private func holdExecution(_ waiting: Bool) {
        if waiting, retryTask == .invalid {
            retryTask = UIApplication.shared.beginBackgroundTask(withName: "Band reconnect") { [weak self] in self?.holdExecution(false) }
        } else if !waiting, retryTask != .invalid {
            UIApplication.shared.endBackgroundTask(retryTask); retryTask = .invalid
        }
    }

    // MARK: Lifecycle and actions

    func lifecycle(_ state: String) {
        foreground = state == "foreground"
        if !foreground {
            ScopeModel.shared.set(false)
            CommandHistory.shared.flush()
        }
        if foreground, snapshot.wantsConnection { live.start() }
        bluetoothAuthorization = CBManager.authorization
        core.transport.perform { [core] in core.lifecycle(state) }
    }
    func completeSetup() {
        setupComplete = true; UserDefaults.standard.set(true, forKey: Preferences.setupComplete)
    }
    func pairRelay(_ text: String) {
        do { relay.pair(try RelayWire.Invitation.parse(text)) }
        catch { journal("relay", error.localizedDescription); uiError = "That isn’t a Mac pairing code. Try scanning it again." }
    }
    func scan() { core.transport.perform { [core] in core.scan() } }
    func stopScan() { core.transport.perform { [core] in core.stopScan() } }
    func select(_ device: BandDevice) { core.transport.perform { [core] in core.select(device) } }
    func select(id: UUID) { core.transport.perform { [core] in core.select(id: id) } }
    func refreshIdentities() { core.transport.perform { [core] in core.refreshIdentityChoices() } }
    func setHand(_ hand: Handedness) {
        guard foreground, let band = snapshot.selected else { return }
        core.transport.perform { [core] in core.setHand(hand, for: band) }
    }
    func wristFeedback(_ phase: WristFeedbackPhase, for hand: Handedness, change: UUID) {
        guard foreground, let band = snapshot.selected, let attempt = snapshot.connectionAttempt.startedAt else { return }
        core.transport.perform { [core] in core.wristFeedback(phase, for: hand, change: change, band: band, attempt: attempt) }
    }
    func cancelWristFeedback(change: UUID) {
        core.transport.perform { [core] in core.cancelWristFeedback(change: change) }
    }
    /// True when the selected band can connect with a saved identity, without signing in.
    var canConnectWithoutSignIn: Bool { snapshot.selected != nil && snapshot.identityChoices.contains { $0.eligible } }
    var canSetUpBandAgain: Bool { BandSetupAuthorization.canRestart(snapshot, foreground: foreground, signingIn: isSigningIn) }
    func setUpBandAgain(for band: UUID) {
        guard BandSetupAuthorization.canRestart(snapshot, for: band, foreground: foreground, signingIn: isSigningIn) else { return }
        enroll()
    }
    func connect(account: UUID? = nil, pending: Bool? = nil) {
        guard foreground else { return }
        uiError = nil; live.start()
        core.transport.perform { [core] in core.connect(account: account, pending: pending) }
    }
    func importIdentityQR(_ text: String, for id: UUID) {
        guard foreground, !isSigningIn, !snapshot.wantsConnection, snapshot.selected == id else { return }
        do {
            let identity = try IdentityTransfer.parse(text)
            uiError = nil; live.start()
            core.transport.perform { [core] in core.importIdentity(identity, for: id) }
        } catch { journal("import", error.localizedDescription); uiError = "Scan a Runes or Air Gestures identity QR from your computer." }
    }
    func disconnect() {
        cancelSignIn(); live.end()
        for task in pairTasks.values { task.cancel() }; pairTasks.removeAll()
        core.transport.perform { [core] in core.disconnect() }
    }
    func forgetBand() {
        cancelSignIn(); live.end()
        setupComplete = false; UserDefaults.standard.set(false, forKey: Preferences.setupComplete)
        AccessoryPicker.shared.forgetAll()
        core.transport.perform { [core] in core.forget {} }
    }
    func perform(_ action: SessionIssue.Action) {
        switch action {
        case .reconnect: connect()
        case .openSettings: if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        case .setUpAgain: forgetBand()
        case .retryRelease: core.transport.perform { [core] in core.disconnect() }
        case .retrySignIn: enroll()
        }
    }
    func enroll() {
        guard foreground, let band = snapshot.selected, !isSigningIn else { return }
        let authorization = setupAuthorization.begin(for: band)
        isSigningIn = true; uiError = nil
        authTask = Task { [weak self] in
            guard let self else { return }
            let service = MetaService()
            defer {
                service.close()
                if self.setupAuthorization.finish(authorization) { self.isSigningIn = false; self.authTask = nil }
            }
            do {
                let released: Bool = await withCheckedContinuation { continuation in
                    self.core.transport.perform { [core = self.core] in
                        core.disconnect { confirmed in continuation.resume(returning: confirmed) }
                    }
                }
                try Task.checkCancellation()
                try self.setupAuthorization.validate(authorization, selected: self.snapshot.selected, foreground: self.foreground)
                guard released else { throw BandError.transport("Local Bluetooth release was not confirmed. Retry disconnect before starting ownership setup.") }
                let request = try await service.prepareLogin(); try Task.checkCancellation()
                try self.setupAuthorization.validate(authorization, selected: self.snapshot.selected, foreground: self.foreground)
                let callback = try await self.presentLogin(request)
                try Task.checkCancellation()
                try self.setupAuthorization.validate(authorization, selected: self.snapshot.selected, foreground: self.foreground)
                let session = try await service.finishLogin(callback, request: request); try Task.checkCancellation()
                try self.setupAuthorization.validate(authorization, selected: self.snapshot.selected, foreground: self.foreground)
                self.live.start()
                self.core.transport.perform { [core = self.core] in core.beginEnrollment(session, for: authorization.band) }
            } catch {
                guard self.setupAuthorization.current == authorization else { return }
                self.loginRequest = nil
                if !Task.isCancelled, (error as? BandError)?.errorDescription != BandError.cancelled.errorDescription {
                    self.journal("sign_in", error.localizedDescription)
                    self.uiError = SessionIssue.signInFailed.sentence
                }
            }
        }
    }
    private func presentLogin(_ request: MetaLoginRequest) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in loginContinuation = continuation; loginRequest = request }
    }
    func loginCallback(_ url: URL) {
        guard let continuation = loginContinuation else { return }
        loginContinuation = nil; loginRequest = nil; continuation.resume(returning: url)
    }
    func loginFailed() {
        guard let continuation = loginContinuation else { return }
        loginContinuation = nil; loginRequest = nil
        continuation.resume(throwing: BandError.authentication("Meta sign-in navigation failed. Try signing in again."))
    }
    func cancelSignIn() {
        setupAuthorization.cancel()
        authTask?.cancel()
        authTask = nil; isSigningIn = false
        if let continuation = loginContinuation { loginContinuation = nil; continuation.resume(throwing: BandError.cancelled) }
        loginRequest = nil
    }
    func loginSheetDismissed() { if loginContinuation != nil { cancelSignIn() } }
    private func performOwnership(_ step: OwnershipStep, session: MetaSession, attempt: UUID) {
        let taskID = UUID()
        pairTasks[taskID] = Task { [weak self] in
            guard let self else { return }
            let service = MetaService(); defer { service.close(); self.pairTasks[taskID] = nil }
            let result: Result<PairCompletion, Error>
            do { let completion = try await service.complete(step, session: session); try Task.checkCancellation(); result = .success(completion) }
            catch { result = .failure(error) }
            self.core.transport.perform { [core = self.core] in core.ownershipCompleted(result, attempt: attempt) }
        }
    }
    private func journal(_ kind: String, _ message: String) {
        core.transport.perform { [core] in core.note(kind, message) }
    }
    func exportJournal() async -> URL? {
        await withCheckedContinuation { continuation in
            core.transport.perform { [core] in core.exportJournal { result in
                Task { @MainActor in
                    switch result {
                    case .success(let url): continuation.resume(returning: url)
                    case .failure: self.uiError = "The journal couldn’t be exported. Try again."; continuation.resume(returning: nil)
                    }
                }
            } }
        }
    }
    func clearJournal() { core.transport.perform { [core] in core.clearJournal() } }
}

/// Holds the motion detector; used only on the transport queue.
private final class MotionBox: @unchecked Sendable { var detector = MotionDetector() }

enum Preferences {
    static let setupComplete = "setupComplete"
    static let haptics = "hapticsOnGesture"
    static let batteryAlerts = "bandBatteryAlerts"
    static let appearance = "appearance"
    static let developerMode = "developerMode"
}

/// A local notification when the band runs low. It is checked whenever the band reports
/// its level, which also happens while the phone is locked.
enum BatteryAlerts {
    static let threshold = 20
    private static let alertedKey = "bandBatteryAlerted"

    @MainActor static func observe(_ level: Int) {
        let defaults = UserDefaults.standard
        if level >= threshold + 10 { defaults.set(false, forKey: alertedKey); return }
        guard level <= threshold, defaults.bool(forKey: Preferences.batteryAlerts), !defaults.bool(forKey: alertedKey) else { return }
        defaults.set(true, forKey: alertedKey)
        let content = UNMutableNotificationContent()
        content.title = "Band battery low"
        content.body = "Your band is at \(level)%. Charge it soon to keep using gestures."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "runes.battery.low", content: content, trigger: nil))
    }
    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }
}
