import SwiftUI

@MainActor
final class CommandHistory: ObservableObject {
    struct Entry: Identifiable, Codable, Sendable {
        let id: UUID
        let date: Date
        let kind: String
        let text: String
    }
    static let shared = CommandHistory()
    private static let limit = 500
    private let url = URL.applicationSupportDirectory.appendingPathComponent("command-history.json")
    @Published private(set) var entries: [Entry] = []
    private var pending: Task<Void, Never>?
    private let writer = DispatchQueue(label: "runes.command-history", qos: .utility)

    private init() {
        if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = Array(saved.prefix(Self.limit))
        }
    }
    func add(_ kind: String, _ text: String) {
        entries.insert(Entry(id: UUID(), date: Date(), kind: kind, text: String(text.prefix(160))), at: 0)
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
        guard pending == nil else { return }
        pending = Task {
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            flush()
        }
    }
    func clear() { entries = []; flush() }
    func flush() {
        pending?.cancel(); pending = nil
        let rows = entries
        writer.async { [url] in
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard let data = try? JSONEncoder().encode(rows) else { return }
            try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var file = url
            var options = URLResourceValues()
            options.isExcludedFromBackup = true
            try? file.setResourceValues(options)
        }
    }
}

struct DiagnosticsPage: View {
    @ObservedObject private var history = CommandHistory.shared
    @ObservedObject private var car = VehicleControl.shared
    @ObservedObject private var store = MappingStore.shared
    @ObservedObject private var dial = Rotary.shared
    @State private var filter = "All"
    @State private var frozen: [CommandHistory.Entry]?
    @State private var confirm = false
    private var rows: [CommandHistory.Entry] {
        (frozen ?? history.entries).filter { filter == "All" || $0.kind == filter }
    }
    var body: some View {
        List {
            Section {
                LabeledContent("Profile", value: store.active.name)
                LabeledContent("Rotation", value: "\(Int(dial.degrees))° per step · 6° minimum")
                LabeledContent("Tesla", value: car.status)
                if !car.timing.isEmpty { Text(car.timing).font(.caption.monospacedDigit()) }
                NavigationLink("Dial sensitivity") { DialSettings() }
            }
            Section {
                Picker("Filter", selection: $filter) {
                    ForEach(["All", "Gesture", "Dial", "Command", "Tesla", "Band"], id: \.self) { Text($0) }
                }
                Button(frozen == nil ? "Freeze display" : "Resume live display") {
                    frozen = frozen == nil ? history.entries : nil
                }
            } footer: {
                Text("Latest 500 events on this phone. Freezing keeps recording. Times show when Runes processed each event. Shortcut handoff does not confirm Shortcut completion.")
            }
            Section("History · \(rows.count)") {
                if rows.isEmpty { Text("Waiting for events").foregroundStyle(.secondary) }
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(row.date, format: .dateTime.month(.abbreviated).day().hour().minute().second().secondFraction(.fractional(3)))
                            Spacer()
                            Text(row.kind)
                        }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Text(row.text).font(.subheadline.monospacedDigit()).textSelection(.enabled)
                    }
                }
            }
        }
        .navigationTitle("Diagnostics")
        .toolbar { Button("Clear", role: .destructive) { confirm = true } }
        .confirmationDialog("Clear command history?", isPresented: $confirm) {
            Button("Clear history", role: .destructive) { frozen = nil; history.clear() }
        }
    }
}
