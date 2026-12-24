import SwiftUI
import TeslaBLE
import CryptoKit

enum CabinSeat: String, CaseIterable {
    case driver = "Front left", passenger = "Front right", left = "Rear left", center = "Rear center", right = "Rear right"
    var position: TeslaBLE.Command.Climate.SeatPosition {
        switch self {
        case .driver: .frontLeft
        case .passenger: .frontRight
        case .left: .rearLeft
        case .center: .rearCenter
        case .right: .rearRight
        }
    }
}

@MainActor
final class VehicleControl: ObservableObject {
    static let shared = VehicleControl()
    private let keys = KeychainTeslaKeyStore(service: "com.seaty.RunesDial.vehicle.v1")
    private var client: TeslaVehicleClient?
    private var watch: Task<Void, Never>?
    private var busy = false
    @Published private(set) var status = "Disconnected" {
        didSet { CommandHistory.shared.add("Tesla", status) }
    }
    @Published private(set) var connected = false
    @Published private(set) var working = false
    @Published private(set) var awaitingCard = false
    @Published private(set) var timing = ""
    @Published private(set) var vin = UserDefaults.standard.string(forKey: "tesla.vin") ?? ""
    @Published var zones = DriverZones(rawValue: UserDefaults.standard.string(forKey: "tesla.zones") ?? "") ?? .defaultMode {
        didSet { UserDefaults.standard.set(zones.rawValue, forKey: "tesla.zones") }
    }
    @Published var seat = CabinSeat(rawValue: UserDefaults.standard.string(forKey: "tesla.seat") ?? "") ?? .driver {
        didSet { UserDefaults.standard.set(seat.rawValue, forKey: "tesla.seat") }
    }
    @Published var heat = max(1, min(3, UserDefaults.standard.integer(forKey: "tesla.level"))) {
        didSet { UserDefaults.standard.set(heat, forKey: "tesla.level") }
    }

    func disconnect() {
        Rotary.shared.cancel()
        watch?.cancel()
        let old = client
        connected = false; awaitingCard = false; client = nil
        status = "Disconnected"
        Task { await old?.disconnect() }
    }

    func connect(_ input: String, enroll: Bool = false) async {
        let id = input.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !working, !busy, id.range(of: "^[A-HJ-NPR-Z0-9]{17}$", options: .regularExpression) != nil
        else { status = "Use a 17-character VIN and wait for any current request."; return }
        working = true
        defer { working = false }
        watch?.cancel()
        connected = false; awaitingCard = false
        await client?.disconnect()
        client = nil
        do {
            let key: P256.KeyAgreement.PrivateKey
            if let existing = try keys.loadPrivateKey(forVIN: id) { key = existing }
            else {
                guard enroll else { status = "Pair this VIN first."; return }
                key = KeyPairFactory.generateKeyPair()
                try keys.savePrivateKey(key, forVIN: id)
            }
            vin = id
            UserDefaults.standard.set(id, forKey: "tesla.vin")
            let link = TeslaVehicleClient(vin: id, keyStore: keys)
            client = link
            status = "Looking for Model Y…"
            try await link.connect(mode: enroll ? .pairing : .normal, timeout: .seconds(15))
            guard client === link else { await link.disconnect(); return }
            if enroll {
                try await link.send(.security(.addKey(publicKey: KeyPairFactory.publicKeyBytes(of: key), role: .driver, formFactor: .iosDevice)))
                awaitingCard = true
                status = "Approve with your key card at the console, then tap Verify."
                return
            }
            connected = true
            status = "Connected"
            watch = Task { [weak self] in
                var seen = false
                for await state in link.stateStream {
                    guard !Task.isCancelled, self?.client === link else { return }
                    if state == .connected { seen = true }
                    if state == .disconnected && seen {
                        self?.connected = false
                        self?.status = "Disconnected · reconnect near your car"
                        return
                    }
                }
            }
        } catch {
            await client?.disconnect()
            client = nil
            report(error)
        }
    }

    func profileChanged(_ profile: MappingProfile) {
        let usesCar = profile.indexDial?.target.vehicle == true || profile.middleDial?.target.vehicle == true ||
            profile.mappings.contains { $0.actions.contains { if case .tesla = $0 { return true }; return false } }
        if !usesCar { if connected { disconnect() }; return }
        guard !vin.isEmpty, !connected, !working, !awaitingCard, UIApplication.shared.isProtectedDataAvailable else { return }
        Task { await connect(vin) }
    }

    private func report(_ error: Error) {
        switch error {
        case TeslaBLEError.bluetoothUnavailable: status = "Enable Bluetooth and allow Runes access."
        case TeslaBLEError.scanTimeout: status = "Car not found. Check the VIN and move closer."
        case TeslaBLEError.handshakeFailed: status = "Key not accepted. Verify approval in the car."
        case TeslaBLEError.keychain: status = "Unlock iPhone to access your key."
        case TeslaBLEError.commandRejected: status = "Vehicle declined this action."
        case TeslaBLEError.commandTimeout: status = "Response timed out. Check the car before retrying."
        default: status = "Could not complete the request. Check the car and reconnect."
        }
    }

    func perform(_ action: VehicleAction) async -> Bool {
        guard connected, let client else { status = "Connect in Settings → Tesla first."; return false }
        guard !busy, !Rotary.shared.held else { status = "Finish the current adjustment first."; return false }
        CommandHistory.shared.add("Tesla", action.rawValue + ((action == .seatOn || action == .seatOff) ? " · \(seat.rawValue) · \(action == .seatOff ? 0 : heat)" : ""))
        let command: TeslaBLE.Command
        switch action {
        case .seatOn, .seatOff:
            let level: TeslaBLE.Command.Climate.SeatHeaterLevel = action == .seatOff ? .off : heat == 3 ? .high : heat == 2 ? .medium : .low
            command = .climate(.setSeatHeater(level: level, seat: seat.position))
        case .climateOn: command = .climate(.on)
        case .climateOff: command = .climate(.off)
        case .wheelOn, .wheelOff: command = .climate(.setSteeringWheelHeater(action == .wheelOn))
        case .playPause: command = .media(.togglePlayback)
        case .next: command = .media(.nextTrack)
        case .previous: command = .media(.previousTrack)
        }
        busy = true
        defer { busy = false }
        do {
            try await client.send(command, timeout: .seconds(3))
            status = action.rawValue
            return true
        } catch { report(error); return false }
    }

    func baseline(_ target: ScaleTarget) async -> CarScale? {
        guard connected, let client else { status = "Connect in Settings → Tesla first."; return nil }
        guard !busy else { status = "Previous request still in progress."; return nil }
        busy = true
        defer { busy = false }
        do {
            let started = ProcessInfo.processInfo.systemUptime
            let state = try await client.fetch(.categories(target.climate ? [.climate] : [.media]), timeout: .milliseconds(500))
            guard self.client === client, connected, !Task.isCancelled else { return nil }
            guard ProcessInfo.processInfo.systemUptime - started <= 0.5 else { status = "Slow read · dial paused"; return nil }
            guard let scale = CarScale(target: target, driver: state.climate?.driverTempSettingCelsius,
                                       passenger: state.climate?.passengerTempSettingCelsius,
                                       volume: state.media?.audioVolume, maximum: state.media?.audioVolumeMax, zones: zones)
            else { status = "Missing setpoint · no change sent"; return nil }
            if target == .driver {
                CommandHistory.shared.add("Tesla", "Driver start · " + scale.label(0) + (scale.linked ? " · both zones" : " · driver only"))
            }
            status = "Connected"
            return scale
        } catch { report(error); return nil }
    }

    func apply(_ scale: CarScale, steps: Int) async -> Bool {
        guard connected, let client, !busy, !Task.isCancelled else { return false }
        busy = true
        defer { busy = false }
        let command: TeslaBLE.Command
        if let pair = scale.temperatures(steps) {
            CommandHistory.shared.add("Tesla", String(format: "BLE request · driver %.0f°F · passenger %.1f°C", pair.0 * 1.8 + 32, pair.1))
            command = .climate(.setTemperature(driver: Float(pair.0), passenger: Float(pair.1)))
        } else { command = .media(.setVolume(Float(scale.adjusted(steps)))) }
        CommandHistory.shared.add("Tesla", "Send · " + scale.target.rawValue + " · " + scale.label(steps))
        let start = ProcessInfo.processInfo.systemUptime
        do {
            try await client.send(command, timeout: .milliseconds(500))
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            timing = "\(Int(elapsed * 1000)) ms last acknowledgment"
            CommandHistory.shared.add("Tesla", timing)
            guard elapsed <= 0.5 else { status = "Slow response · dial paused"; return false }
            status = scale.target.rawValue + " · " + scale.label(steps)
            return true
        } catch { report(error); return false }
    }
}

struct TeslaSettings: View {
    @ObservedObject private var car = VehicleControl.shared
    @State private var vin = VehicleControl.shared.vin
    @State private var confirm = false
    var body: some View {
        Form {
            Section {
                TextField("17-character VIN", text: $vin)
                    .autocorrectionDisabled().textInputAutocapitalization(.characters)
                    .disabled(car.connected || car.working || car.awaitingCard)
                Label(car.status, systemImage: car.connected ? "checkmark.circle.fill" : "car")
                if !car.timing.isEmpty { Text(car.timing).font(.caption) }
                if car.working { ProgressView() }
                else {
                    if !car.connected {
                        Button(car.awaitingCard ? "Verify" : "Connect saved key") { Task { await car.connect(vin) } }
                            .disabled(vin.isEmpty)
                        if !car.awaitingCard {
                            Button("Pair with key card…") { confirm = true }.disabled(vin.count != 17)
                        }
                    }
                    if car.connected || car.awaitingCard {
                        Button("Disconnect") { car.disconnect() }
                    }
                }
            } header: { Text("Model Y · Bluetooth") } footer: {
                Text("Pair while parked. Approve the new driver key in the car. To revoke access, remove this key in the vehicle’s Locks settings. Switching to Car tries to reconnect. Unlock your phone for a new connection.")
            }
            Section {
                Picker("Driver dial", selection: $car.zones) {
                    ForEach(DriverZones.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            } header: { Text("Climate") } footer: {
                Text("By default, the driver dial adjusts both zones. Link if equal moves both only when they start at the same temperature. For independent control, enable Split in the car and choose Driver only. The passenger dial always leaves the driver setting alone.")
            }
            Section("Seat heater") {
                Picker("Seat", selection: $car.seat) {
                    ForEach(CabinSeat.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("Heat", selection: $car.heat) {
                    Text("Low").tag(1)
                    Text("Medium").tag(2)
                    Text("High").tag(3)
                }.pickerStyle(.segmented)
            }
            Section {
                Text("Under Gestures, select Car to edit both pinch dials and the two double taps. Choose a Tesla action to use Bluetooth. Double-tap index needs your Shortcut name.")
                Text("For independent temperatures enable split climate in the car. Dials pause if the car takes over 500 ms to respond.")
            }.font(.footnote)
        }
        .navigationTitle("Tesla")
        .alert("Add a driver key?", isPresented: $confirm) {
            Button("Request pairing") { Task { await car.connect(vin, enroll: true) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This key can authorize driving. Runes stores it in this iPhone’s Keychain. Approve only your own car ending in \(vin.suffix(6)).")
        }
    }
}
