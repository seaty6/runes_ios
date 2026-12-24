import SwiftUI

/// Written only on the transport queue. Send a bounded snapshot to the UI at 16 Hz.
final class ScopeFeed: @unchecked Sendable {
    private var buffer = ScopeWindow()
    private var count = 0
    private var generation: UUID?
    func select(_ id: UUID?) {
        generation = id; buffer = ScopeWindow(); count = 0
    }
    func ingest(_ batch: [UInt16]) {
        guard let id = generation, batch.count == 128 else { return }
        buffer.append(batch)
        count += 1
        if count % 8 == 0 {
            let snapshot = buffer
            Task { @MainActor in ScopeModel.shared.accept(snapshot, id: id) }
        }
    }
}

@MainActor
final class ScopeModel: ObservableObject {
    static let shared = ScopeModel()
    @Published private(set) var window = ScopeWindow()
    @Published private(set) var generation: UUID?
    var onChange: ((UUID?) -> Void)?
    func set(_ active: Bool) {
        guard active != (generation != nil) else { return }
        generation = active ? UUID() : nil
        window = ScopeWindow()
        onChange?(generation)
    }
    func accept(_ sample: ScopeWindow, id: UUID) {
        if id == generation { window = sample }
    }
}

struct ScopeView: View {
    @ObservedObject private var model = ScopeModel.shared
    @ObservedObject private var lab = MotionLab.shared
    @ObservedObject private var controller = SessionController.shared
    @Environment(\.scenePhase) private var phase
    @State private var span = 512.0
    @State private var stop: Task<Void, Never>?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("8 channels  ·  2,048 Hz  ·  500 ms").monospacedDigit().font(.headline)
                Text(model.generation == nil ? "Paused" : lab.emgStatus).font(.caption)
                ForEach(0..<8, id: \.self) { ch in
                    ScopeTrace(channel: ch, samples: model.window.channels[ch], span: span)
                }
                Picker("Range", selection: $span) {
                    ForEach([128.0, 512, 2048, 8192, 65536], id: \.self) { n in
                        Text("\(Int(n))").tag(n)
                    }
                }.pickerStyle(.segmented)
                Text("Range in ADC counts. Each trace is centered on its mean. The number at right is the latest raw sample.").font(.caption)
                Button(model.generation == nil ? "Start live EMG" : "Stop live EMG") {
                    if model.generation == nil {
                        model.set(true)
                        stop = Task {
                            do { try await Task.sleep(for: .seconds(120)) } catch { return }
                            model.set(false)
                        }
                    } else { end() }
                }.buttonStyle(.borderedProminent).disabled(controller.snapshot.state != .streaming && model.generation == nil)
                Text("Live EMG uses more battery. This viewer saves nothing and stops after two minutes, on exit or when the screen locks. Workouts can record independently.").font(.footnote).foregroundStyle(.secondary)
            }.padding()
        }
        .navigationTitle("Raw EMG").navigationBarTitleDisplayMode(.inline)
        .onDisappear { end() }
        .onChange(of: phase) { _, phase in if phase != .active { end() } }
        .onChange(of: controller.snapshot.state == .streaming) { _, connected in if !connected { end() } }
    }
    private func end() { stop?.cancel(); model.set(false) }
}

private struct ScopeTrace: View {
    let channel: Int
    let samples: [UInt16]
    let span: Double
    var body: some View {
        HStack {
            Text("\(channel + 1)").foregroundStyle(.secondary)
            Canvas { context, size in
                let mid = size.height / 2
                var baseline = Path()
                baseline.move(to: CGPoint(x: 0, y: mid))
                baseline.addLine(to: CGPoint(x: size.width, y: mid))
                context.stroke(baseline, with: .color(.secondary.opacity(0.25)))
                guard !samples.isEmpty else { return }
                let mean = samples.reduce(0.0) { $0 + Double($1) } / Double(samples.count)
                var trace = Path()
                for (i, sample) in samples.enumerated() {
                    let x = CGFloat(1024 - samples.count + i) * size.width / 1023
                    let y = mid - CGFloat((Double(sample) - mean) / span) * size.height
                    let point = CGPoint(x: x, y: y)
                    if i == 0 { trace.move(to: point) } else { trace.addLine(to: point) }
                }
                context.stroke(trace, with: .color(.teal), lineWidth: 1)
            }.frame(height: 46).clipped()
            Text(samples.last.map { String($0) } ?? "—").frame(width: 48, alignment: .trailing)
        }.font(.caption.monospacedDigit())
    }
}
