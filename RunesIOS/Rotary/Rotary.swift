import SwiftUI
import UserNotifications
import UIKit

@MainActor
enum ShortcutDelivery {
    static let identifier = "runes.pending.shortcut"

    static func send(_ name: String, input: String? = nil, route: ShortcutRoute) async -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        let request = ShortcutRequest(name: clean, value: nil, input: input)
        let center = UNUserNotificationCenter.current()
        let active = UIApplication.shared.applicationState == .active
        let enabled = UserDefaults.standard.bool(forKey: ShortcutBridge.preference)
        var delivery = route.resolved(active: active, bridgeEnabled: enabled)
        if delivery == .direct {
            if active, let url = request.url, await UIApplication.shared.open(url) {
                CommandHistory.shared.add("Command", "Handed off to Shortcuts")
                return true
            }
            guard route == .automatic else { return false }
            delivery = route.resolved(active: false, bridgeEnabled: enabled)
        }
        if delivery == .bridge {
            return await ShortcutBridge.shared.post(request, explicit: route == .bridge)
        }
        let id = identifier + "." + UUID().uuidString
        let note = UNMutableNotificationContent()
        if delivery == .named {
            guard input?.isEmpty != false else { return false }
            note.title = ShortcutRoute.trigger(clean)
            note.body = "Dedicated Shortcut trigger"
        } else {
            note.title = "Run Shortcut"
            note.body = "Tap to open Shortcuts and run “\(clean)”"
            guard let payload = try? JSONEncoder().encode(request) else { return false }
            note.userInfo = ["shortcut": payload]
        }
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            CommandHistory.shared.add("Command", "Shortcut needs notification permission")
            return false
        }
        do { try await center.add(UNNotificationRequest(identifier: id, content: note, trigger: nil)) }
        catch { return false }
        CommandHistory.shared.add("Command", delivery == .named ? "Dedicated trigger posted" : "Shortcut queued for notification tap")
        return true
    }

    static func tapped(_ data: Data) async {
        guard let request = try? JSONDecoder().decode(ShortcutRequest.self, from: data),
              let url = request.url else { return }
        for _ in 0..<50 {
            if UIApplication.shared.applicationState == .active {
                let accepted = await UIApplication.shared.open(url)
                CommandHistory.shared.add("Command", accepted ? "Notification opened Shortcuts" : "Shortcut handoff failed")
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
}

@MainActor
final class Rotary: ObservableObject {
    static let shared = Rotary()
    private let prefs = UserDefaults.standard
    @Published var degrees = UserDefaults.standard.object(forKey: "dial.degrees") as? Double ?? 3 {
        didSet { prefs.set(degrees, forKey: "dial.degrees") }
    }
    @Published var reverse = UserDefaults.standard.bool(forKey: "dial.reverse") {
        didSet { prefs.set(reverse, forKey: "dial.reverse") }
    }
    @Published private(set) var value = 50
    @Published private(set) var held = false
    @Published private(set) var ready = false
    @Published private(set) var label = "—"
    @Published private(set) var target = ScaleTarget.disabled
    @Published private(set) var message = ""
    var onDemand: ((Bool) -> Void)?
    private var math: DialMath?
    private var hold: BandGesture?
    private var scale: CarScale?
    private var timeout: Task<Void, Never>?
    private var drive: Task<Void, Never>?
    private var trend = TemperatureTrend()
    private var newest = 0
    private var sent = 0
    private var lastSample: TimeInterval?
    private var generation = 0
    private var lastBrightness: TimeInterval = 0
    private var screen: UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?.screen
    }

    func clearMessage() { if !message.isEmpty { message = "" } }

    func cancel() {
        generation += 1
        timeout?.cancel(); drive?.cancel()
        if held {
            onDemand?(false)
            CommandHistory.shared.add("Dial", "Stopped · " + target.rawValue)
        }
        held = false; ready = false; math = nil; hold = nil; scale = nil
        trend = TemperatureTrend()
        lastSample = nil; newest = 0; sent = 0
    }

    private func stop(_ reason: String) {
        CommandHistory.shared.add("Dial", reason)
        message = reason
        cancel()
    }

    func orientation(_ sample: [Double], at time: Double) {
        guard held, math != nil else { return }
        if let previous = lastSample, time < previous { return }
        if let previous = lastSample, time - previous > 0.5 {
            stop("Motion below 2 Hz · pinch again")
            return
        }
        lastSample = time
        math?.update(sample, at: time)
        guard let math, math.ready else { return }
        if !ready {
            ready = true
            CommandHistory.shared.add("Dial", "Ready · " + target.rawValue)
        }
        if let scale {
            let raw = math.value - 50
            let step = target.climate ? trend.update(raw, at: time) : raw
            if newest != step {
                CommandHistory.shared.add("Dial", "\(step) steps · \(scale.label(step))")
            }
            newest = step
            let display = scale.label(newest)
            if label != display { label = display; value = scale.percent(newest) }
        } else if target == .brightness, math.turned, time - lastBrightness >= 0.033 {
            guard let screen else { stop("Brightness needs Runes on screen"); return }
            lastBrightness = time
            if math.value != value {
                value = math.value
                label = "\(value)%"
                screen.brightness = CGFloat(value) / 100
                CommandHistory.shared.add("Dial", "Phone brightness · " + label)
            }
        }
    }

    private func stream(_ id: Int, inverted: Bool) async {
        let car = VehicleControl.shared
        let baseline = await car.baseline(target)
        guard id == generation, !Task.isCancelled else { return }
        guard let baseline else { stop(car.status); return }
        scale = baseline
        label = baseline.label(0); value = baseline.percent(0)
        math = DialMath(value: 50, degrees: degrees, reverse: inverted, limits: baseline.dialLimits)
        var gate = LiveGate()
        while id == generation && !Task.isCancelled {
            let now = ProcessInfo.processInfo.systemUptime
            if let lastSample, now - lastSample > 0.5 { stop("Motion below 2 Hz · pinch again"); return }
            if newest != sent, gate.maySend(now) {
                let step = newest
                if baseline.adjusted(step) != baseline.adjusted(sent) {
                    gate.start(now)
                    let ok = await car.apply(baseline, steps: step)
                    guard id == generation, !Task.isCancelled else { return }
                    guard ok, gate.finish(ProcessInfo.processInfo.systemUptime) else {
                        stop("Car dial paused · check Tesla settings")
                        return
                    }
                }
                sent = step
            }
            do { try await Task.sleep(for: .milliseconds(10)) } catch { return }
        }
    }

    func consume(_ event: BandGesture, left: Bool) -> Bool {
        if event.kind == .holdBegan, (1...3).contains(event.finger) {
            if hold?.finger == event.finger { return true }
            let selected = MappingStore.shared.active.dial(event.finger).target
            guard selected != .disabled else { return false }
            cancel()
            let id = generation
            CommandHistory.shared.add("Dial", "\(event.fingerName) · \(selected.rawValue) · \(Int(degrees))° per step")
            target = selected; hold = event; held = true; label = "—"; message = ""
            let inverted = reverse != left
            if selected.vehicle {
                drive = Task { [weak self] in await self?.stream(id, inverted: inverted) }
            } else {
                guard let screen else { stop("Brightness needs Runes on screen"); return true }
                value = Int((screen.brightness * 100).rounded())
                label = "\(value)%"
                math = DialMath(value: value, degrees: degrees, reverse: inverted)
            }
            onDemand?(true)
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(12)) } catch { return }
                if self?.generation == id { self?.cancel() }
            }
            return true
        }
        guard let hold, event.kind == .holdEnded, event.finger == hold.finger else { return false }
        cancel()
        return true
    }
}

struct RotaryFace: View {
    @ObservedObject var dial: Rotary
    var body: some View {
        ZStack {
            Circle().trim(from: 0, to: 0.75).stroke(.secondary.opacity(0.18), lineWidth: 8)
                .rotationEffect(.degrees(135))
            Circle().trim(from: 0, to: CGFloat(dial.value) * 0.0075)
                .stroke(.teal, style: StrokeStyle(lineWidth: 8, lineCap: .round)).rotationEffect(.degrees(135))
            ForEach(0..<21, id: \.self) { tick in
                Capsule().fill(.secondary).frame(width: 1.5, height: tick % 5 == 0 ? 12 : 5)
                    .offset(y: -87).rotationEffect(.degrees(-135 + 13.5 * Double(tick)))
            }
            VStack(spacing: 6) {
                Text(dial.target == .disabled ? "Live control" : dial.target.rawValue).font(.caption)
                Text(dial.label).font(.system(size: 38, weight: .medium, design: .rounded)).monospacedDigit()
                Text(dial.held ? (dial.ready ? "Turn wrist" : "Connecting…") : "Pinch to turn").font(.caption)
            }
        }.frame(width: 204, height: 204).padding(10)
    }
}

struct ScaleRow: View {
    @ObservedObject var store: MappingStore
    let finger: UInt64
    @State private var editing = false
    var body: some View {
        let title = finger == 1 ? "Thumb hold + rotate" : finger == 2 ? "Index hold + rotate" : "Middle hold + rotate"
        Button { editing = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "dial.medium").frame(width: 32)
                VStack(alignment: .leading) {
                    Text(title).font(.bodyText)
                    Text(store.active.dial(finger).target.rawValue).font(.caption).foregroundStyle(Color.muted)
                }
                Spacer()
                Chevron()
            }.panelRow(height: Metric.rowTall)
        }.buttonStyle(.plain)
        .sheet(isPresented: $editing) {
            NavigationStack {
                List {
                    Section("Tesla") {
                        option(.driver)
                        option(.passenger)
                        option(.carVolume)
                    }
                    Section("iPhone") { option(.brightness) }
                    Section { option(.disabled) } footer: {
                        Text("Live controls only. Choose a Shortcut on a tap instead. Car controls require a connected Tesla. Phone brightness requires Runes on screen.")
                    }
                }.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editing = false } } }
            }.presentationDetents([.medium, .large])
        }
    }
    private func option(_ choice: ScaleTarget) -> some View {
        Button {
            store.update { lib in
                guard let i = lib.profiles.firstIndex(where: { $0.id == lib.activeID }) else { return }
                if finger == 1 { lib.profiles[i].thumbDial = DialBinding(target: choice) }
                else if finger == 2 { lib.profiles[i].indexDial = DialBinding(target: choice) }
                else { lib.profiles[i].middleDial = DialBinding(target: choice) }
            }
            editing = false
        } label: {
            HStack {
                Text(choice.rawValue).foregroundStyle(.primary)
                Spacer()
                if store.active.dial(finger).target == choice { Image(systemName: "checkmark") }
            }
        }
    }
}

struct DialSettings: View {
    @ObservedObject private var dial = Rotary.shared
    var body: some View {
        Form {
            Section {
                RotaryFace(dial: dial).frame(maxWidth: .infinity)
                if !dial.message.isEmpty { Text(dial.message).font(.footnote) }
                Toggle("Reverse direction", isOn: $dial.reverse)
                Stepper("\(Int(dial.degrees))° per step", value: $dial.degrees, in: 1...12, step: 1)
            } footer: {
                Text("Choose a live control for each finger in Gestures. Rotate takes priority over a plain hold. Hold until ready, then turn. Orientation is requested for up to 12 seconds per pinch. Other motion mappings and the Mac relay can keep sensors on.")
            }
        }.navigationTitle("Rotary dial")
    }
}

@MainActor
final class ShortcutBridge: ObservableObject {
    static let shared = ShortcutBridge()
    static let preference = "runes.bridge.enabled"
    private let key = "runes.bridge.queue.v1"
    private let center = UNUserNotificationCenter.current()
    private var queue: BridgeQueue
    @Published private(set) var status: String

    private init() {
        queue = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(BridgeQueue.self, from: $0) } ?? BridgeQueue()
        status = UserDefaults.standard.string(forKey: "runes.bridge.status") ?? "No requests yet"
        prune()
    }

    private func record(_ message: String) {
        status = message
        UserDefaults.standard.set(message, forKey: "runes.bridge.status")
        CommandHistory.shared.add("Command", "Bridge · " + message)
        CommandHistory.shared.flush()
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(queue), forKey: key)
    }

    private func remove(_ items: [BridgeQueue.Item]) {
        let ids = items.map(\.notificationID)
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    func prune() {
        let expired = queue.prune(at: Date())
        guard !expired.isEmpty else { return }
        remove(expired)
        save()
        record(expired.last?.claimed == nil ? "Expired before pickup" : "No acknowledgment received")
    }

    func reset() {
        remove(queue.items)
        queue = BridgeQueue()
        save()
        record("Requests cleared")
    }

    func post(_ request: ShortcutRequest, test: Bool = false, explicit: Bool = false) async -> Bool {
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            record("Allow notifications for Runes in iOS Settings")
            return false
        }
        guard explicit || UserDefaults.standard.bool(forKey: Self.preference) else { return false }
        prune()
        let due = Date().addingTimeInterval(test ? 10 : 0)
        guard let item = queue.enqueue(request, due: due, test: test) else {
            record("Queue full · check the automation")
            return false
        }
        save()
        let note = UNMutableNotificationContent()
        note.title = "Runes Bridge"
        note.body = test ? "Test request · check Shortcut Bridge for the result." : "Shortcut requested. Tap to run manually if needed."
        note.userInfo = ["bridge": item.id]
        let trigger = test ? UNTimeIntervalNotificationTrigger(timeInterval: 10, repeats: false) : nil
        record(test ? "Test scheduled · lock within 10 seconds" : "Request queued")
        do {
            try await center.add(UNNotificationRequest(identifier: item.notificationID, content: note, trigger: trigger))
        } catch {
            queue.discard(item.id)
            save()
            record("Could not post notification")
            return false
        }
        if !queue.items.contains(where: { $0.id == item.id && $0.claimed == nil }) { remove([item]) }
        return true
    }

    func claim(id: String? = nil) -> BridgeQueue.Item? {
        prune()
        guard let item = queue.claim(at: Date(), id: id) else { return nil }
        save()
        remove([item])
        let ms = max(0, Int(Date().timeIntervalSince(item.due) * 1000))
        record((item.test ? "Test · " : "") + (id == nil ? "Automation picked up" : "Manual tap") + " · \(ms) ms")
        return item
    }

    func claimedRequest(_ id: String) -> BridgeQueue.Item? {
        prune()
        return queue.items.first { $0.id == id && $0.claimed != nil }
    }

    func acknowledge(_ id: String) -> Bool {
        prune()
        guard let item = queue.acknowledge(id) else { return false }
        save()
        remove([item])
        let ms = max(0, Int(Date().timeIntervalSince(item.due) * 1000))
        record((item.test ? "Test acknowledged" : "Automation acknowledged") + " · \(ms) ms total")
        return true
    }

    func tapped(_ id: String) async {
        guard let item = claim(id: id) else { return }
        queue.discard(id)
        save()
        if item.test { record("Test tapped manually · repeat without tapping"); return }
        guard let data = try? JSONEncoder().encode(item.request) else { return }
        await ShortcutDelivery.tapped(data)
    }
}

struct ShortcutBridgeSettings: View {
    @AppStorage(ShortcutBridge.preference) private var enabled = false
    @ObservedObject private var bridge = ShortcutBridge.shared
    var body: some View {
        Form {
            Section {
                Toggle("Bridge automatic actions", isOn: $enabled)
                    .onChange(of: enabled) { _, on in
                        if on { MappingStore.shared.requestNotificationPermission() }
                    }
                Text(bridge.status).font(.callout).foregroundStyle(.secondary)
                Button("Clear pending requests", role: .destructive) { bridge.reset() }
            } footer: {
                Text("On iOS 27 or later this sets the background default for Automatic. Explicit delivery choices on each action take precedence. Clearing requests cancels pending handoffs.")
            }
            Section("1 · Create one automation in Shortcuts") {
                Text("Choose When I Receive a Notification. Select Runes and filter Title to Runes Bridge. Allow it to run automatically, including while locked.")
                Text("Add Get Pending Shortcut from Runes. Rename its result Request if helpful.")
                Text("Add Acknowledge Shortcut from Runes. For Request ID, select the Request variable and choose its Request ID property.")
            }
            Section("2 · Verify the bridge") {
                Button("Schedule test in 10 seconds") {
                    Task { _ = await bridge.post(ShortcutRequest(name: "", value: nil), test: true, explicit: true) }
                }
                Text("Lock your phone, wait 20 seconds without tapping, then return here. Look for Test acknowledged. This checks the automation round trip without running a mapped action.")
            }
            Section("3 · Connect your shortcuts") {
                Text("Between the two actions, insert If Request → Is Test is false. Inside If, add Run Shortcut. Set its shortcut to Request → Shortcut Name and its input to Request → Text Input. Keep Acknowledge Shortcut after End If.")
                Text("Use a harmless shortcut first. Some actions require unlocking. Requests expire after 45 seconds. For a manual handoff, tap an unclaimed notification.")
            }
        }
        .navigationTitle("Shortcut Bridge")
        .onAppear { bridge.prune() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in bridge.prune() }
    }
}
