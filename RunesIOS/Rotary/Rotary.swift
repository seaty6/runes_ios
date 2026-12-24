import SwiftUI
import UserNotifications
import UIKit

@MainActor
enum ShortcutDelivery {
    static let identifier = "runes.pending.shortcut"

    static func send(_ name: String, value: Int? = nil) async {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let request = ShortcutRequest(name: clean, value: value)
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
        if UIApplication.shared.applicationState == .active, let url = request.url,
           await UIApplication.shared.open(url) { return }
        let note = UNMutableNotificationContent()
        note.title = "Run Shortcut"
        note.body = "Tap to open Shortcuts and run “\(clean)”" + (value.map { " with \($0)" } ?? "")
        guard let payload = try? JSONEncoder().encode(request) else { return }
        note.userInfo = ["shortcut": payload]
        try? await center.add(UNNotificationRequest(identifier: identifier, content: note, trigger: nil))
    }

    static func tapped(_ data: Data) async {
        guard let request = try? JSONDecoder().decode(ShortcutRequest.self, from: data),
              let url = request.url else { return }
        for _ in 0..<50 {
            if UIApplication.shared.applicationState == .active {
                _ = await UIApplication.shared.open(url)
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
    @Published var finger = UserDefaults.standard.integer(forKey: "dial.finger") {
        didSet { cancel(); prefs.set(finger, forKey: "dial.finger") }
    }
    @Published var degrees = UserDefaults.standard.object(forKey: "dial.degrees") as? Double ?? 3 {
        didSet { prefs.set(degrees, forKey: "dial.degrees") }
    }
    @Published var reverse = UserDefaults.standard.bool(forKey: "dial.reverse") {
        didSet { prefs.set(reverse, forKey: "dial.reverse") }
    }
    @Published var clockwise = UserDefaults.standard.string(forKey: "dial.cw") ?? "" {
        didSet { prefs.set(clockwise, forKey: "dial.cw") }
    }
    @Published var counter = UserDefaults.standard.string(forKey: "dial.ccw") ?? "" {
        didSet { prefs.set(counter, forKey: "dial.ccw") }
    }
    @Published private(set) var value = UserDefaults.standard.object(forKey: "dial.value") as? Int ?? 50
    @Published private(set) var held = false
    @Published private(set) var ready = false
    var onDemand: ((Bool) -> Void)?
    private var math: DialMath?
    private var hold: BandGesture?
    private var start = 50
    private var timeout: Task<Void, Never>?

    func cancel() {
        timeout?.cancel()
        if held { onDemand?(false) }
        held = false; ready = false; math = nil; hold = nil
        value = prefs.object(forKey: "dial.value") as? Int ?? 50
    }

    func orientation(_ sample: [Double], at time: Double) {
        guard held else { return }
        math?.update(sample, at: time)
        if let math {
            if ready != math.ready { ready = math.ready }
            if value != math.value { value = math.value }
        }
    }

    func consume(_ event: BandGesture, left: Bool) -> Bool {
        guard finger == 2 || finger == 3 else { return false }
        if event.kind == .holdBegan, event.finger == UInt64(finger) {
            cancel()
            start = value; hold = event; held = true
            math = DialMath(value: start, degrees: degrees, reverse: reverse != left)
            onDemand?(true)
            timeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(12)) } catch { return }
                self?.cancel()
            }
            return true
        }
        guard let hold, event.kind == .holdEnded, event.finger == hold.finger else { return false }
        let result = value
        let turned = math?.turned == true
        let name = result < start && !counter.isEmpty ? counter : clockwise
        if turned { prefs.set(result, forKey: "dial.value") }
        cancel()
        if !turned {
            MappingStore.shared.receive(hold)
            MappingStore.shared.receive(event)
        } else if result != start {
            Task { await ShortcutDelivery.send(name, value: result) }
        }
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
            VStack {
                Text("\(dial.value)").font(.system(size: 52, weight: .medium, design: .rounded)).monospacedDigit()
                Text(dial.held ? (dial.ready ? "Turn wrist" : "Acquiring…") : "Pinch to turn").font(.caption)
            }
        }.frame(width: 204, height: 204).padding(10)
    }
}

struct DialSettings: View {
    @ObservedObject private var dial = Rotary.shared
    var body: some View {
        Form {
            Section {
                RotaryFace(dial: dial).frame(maxWidth: .infinity)
                Picker("Pinch", selection: $dial.finger) {
                    Text("Off").tag(0)
                    Text("Index").tag(2)
                    Text("Middle").tag(3)
                }.pickerStyle(.segmented)
                Toggle("Reverse direction", isOn: $dial.reverse)
                Stepper("\(Int(dial.degrees))° per step", value: $dial.degrees, in: 1...12, step: 1)
            } footer: {
                Text("Hold still until the dial is ready, then turn. A plain hold runs its usual mapping on release. Only the selected pinch requests orientation, for up to 12 seconds. Other motion mappings and the Mac relay can keep sensors on.")
            }
            Section {
                TextField("Shortcut name", text: $dial.clockwise)
                TextField("Counterclockwise override (optional)", text: $dial.counter)
                Button("Allow Lock Screen notifications") { MappingStore.shared.requestNotificationPermission() }
                Button("Test with \(dial.value)") {
                    Task { await ShortcutDelivery.send(dial.clockwise, value: dial.value) }
                }.disabled(dial.clockwise.isEmpty)
            } header: { Text("Apple Shortcuts") } footer: {
                Text("Enter the exact name. Release to send the final 0–100 value once as Shortcut Input (text). Leave both blank to practice. With Runes in the background, tap the latest notification and unlock to run.")
            }
            .autocorrectionDisabled().textInputAutocapitalization(.never)
        }
        .navigationTitle("Rotary dial")
        .onChange(of: dial.finger) { _, new in if new != 0 { MappingStore.shared.requestNotificationPermission() } }
    }
}
