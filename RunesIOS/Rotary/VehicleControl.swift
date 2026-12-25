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

struct TeslaOptions: Codable {
    var limit = 80
    var amps = 16
    var chargeTime = 22 * 60
    var departure = 8 * 60
    var weekdays = true
    var latitude = ""
    var longitude = ""

    static func clock(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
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
    @Published var options = UserDefaults.standard.data(forKey: "tesla.options.v1")
        .flatMap { try? JSONDecoder().decode(TeslaOptions.self, from: $0) } ?? TeslaOptions() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(options), forKey: "tesla.options.v1") }
    }
    @Published var zones = DriverZones(rawValue: UserDefaults.standard.string(forKey: "tesla.zones") ?? "") ?? .defaultMode {
        didSet { UserDefaults.standard.set(zones.rawValue, forKey: "tesla.zones") }
    }
    @Published var seat = CabinSeat(rawValue: UserDefaults.standard.string(forKey: "tesla.seat") ?? "") ?? .driver {
        didSet { UserDefaults.standard.set(seat.rawValue, forKey: "tesla.seat") }
    }
    @Published var heat = max(1, min(3, UserDefaults.standard.integer(forKey: "tesla.level"))) {
        didSet { UserDefaults.standard.set(heat, forKey: "tesla.level") }
    }

    private var reconnectWhenUnlocked = false
    private var lastPairingOffer = Date.distantPast
    private var connectionEpoch = 0
    private var profileEpoch = 0

    func isConnected() async -> Bool {
        guard connected, let client else { return false }
        let state = await client.state
        return state == .connected && self.client === client && connected
    }

    /// Join an existing connection attempt. Never retry a command after submission.
    func unlocked() {
        guard reconnectWhenUnlocked else { return }
        reconnectWhenUnlocked = false
        let epoch = profileEpoch
        Task {
            guard epoch == profileEpoch, !working, !connected else { return }
            _ = await ensureConnection(offerPairing: false)
        }
    }

    private func ensureConnection(offerPairing: Bool = true) async -> Bool {
        let epoch = connectionEpoch
        let profile = profileEpoch
        if await isConnected() { return !Task.isCancelled && profile == profileEpoch }
        guard epoch == connectionEpoch, profile == profileEpoch, !Task.isCancelled else { return false }
        if working {
            while working && epoch == connectionEpoch && profile == profileEpoch {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return false }
            }
        } else {
            guard !busy, !vin.isEmpty else {
                status = busy ? "Previous request still in progress." : "Finish pairing in Settings → Tesla."
                return false
            }
            guard UIApplication.shared.isProtectedDataAvailable else {
                reconnectWhenUnlocked = true
                status = "Unlock iPhone to reconnect to Tesla."
                return false
            }
            CommandHistory.shared.add("Tesla", awaitingCard ? "Checking key-card approval" : "Connecting with saved key")
            await connect(vin, offerPairing: offerPairing)
        }
        guard !Task.isCancelled, epoch == connectionEpoch, profile == profileEpoch else { return false }
        return await isConnected()
    }

    func disconnect() {
        reconnectWhenUnlocked = false
        connectionEpoch += 1
        Rotary.shared.cancel()
        watch?.cancel()
        let old = client
        connected = false; awaitingCard = false; client = nil
        status = "Disconnected"
        Task { await old?.disconnect() }
    }

    func connect(_ input: String, enroll: Bool = false, offerPairing: Bool = false) async {
        let id = input.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !working, !busy, id.range(of: "^[A-HJ-NPR-Z0-9]{17}$", options: .regularExpression) != nil
        else { status = "Use a 17-character VIN and wait for any current request."; return }
        let epoch = connectionEpoch
        let profile = profileEpoch
        let verifying = awaitingCard
        reconnectWhenUnlocked = false
        working = true
        connected = false
        let task = UIApplication.shared.beginBackgroundTask(withName: "Tesla connection")
        defer {
            working = false
            if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
        }
        watch?.cancel()
        awaitingCard = false
        await client?.disconnect()
        guard connectionEpoch == epoch else { return }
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
            var requestCard = enroll
            var attempt = 0
            var failedHandshakes = 0
            let link: TeslaVehicleClient
            while true {
                guard connectionEpoch == epoch, profile == profileEpoch, !Task.isCancelled else { return }
                let candidate = TeslaVehicleClient(vin: id, keyStore: keys)
                client = candidate
                status = requestCard ? "Connecting for key-card pairing…" : attempt == 0 ? "Looking for Model Y…" : "Retrying saved key…"
                do {
                    try await candidate.connect(mode: requestCard ? .pairing : .normal, timeout: .seconds(requestCard ? 15 : 5))
                    guard client === candidate, profile == profileEpoch, !Task.isCancelled else {
                        await candidate.disconnect()
                        if client === candidate { client = nil }
                        return
                    }
                    link = candidate
                    break
                } catch {
                    await candidate.disconnect()
                    guard client === candidate, epoch == connectionEpoch, profile == profileEpoch, !Task.isCancelled else { return }
                    client = nil
                    guard !requestCard, let failure = error as? TeslaBLEError else { throw error }
                    if case .handshakeFailed = failure { failedHandshakes += 1 }
                    switch failure {
                    case .scanTimeout, .notConnected, .connectionFailed, .serviceNotFound, .characteristicsNotFound, .handshakeFailed, .commandTimeout:
                        if attempt == 0 {
                            attempt += 1
                            CommandHistory.shared.add("Tesla", "Connection failed · retrying before any command")
                            try await Task.sleep(for: .milliseconds(350))
                            continue
                        }
                    default: break
                    }
                    if failedHandshakes == 2, offerPairing, !verifying,
                       UIApplication.shared.applicationState == .active,
                       Date().timeIntervalSince(lastPairingOffer) > 120 {
                        lastPairingOffer = Date()
                        if await confirm("Request key-card pairing?", needsPIN: false, pairing: true) != nil {
                            requestCard = true
                            continue
                        }
                    }
                    throw error
                }
            }
            if requestCard {
                try await link.send(.security(.addKey(publicKey: KeyPairFactory.publicKeyBytes(of: key), role: .driver, formFactor: .iosDevice)))
                guard client === link, connectionEpoch == epoch else { return }
                awaitingCard = true
                status = "Approve with your key card, then repeat the gesture or tap Verify."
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
                        self?.status = "Disconnected · next command will reconnect"
                        return
                    }
                }
            }
        } catch {
            guard epoch == connectionEpoch, !Task.isCancelled else { return }
            await client?.disconnect()
            client = nil
            report(error)
        }
    }

    func profileChanged(_ profile: MappingProfile) {
        reconnectWhenUnlocked = false
        profileEpoch += 1
        let epoch = profileEpoch
        let usesCar = profile.thumbDial?.target.vehicle == true || profile.indexDial?.target.vehicle == true || profile.middleDial?.target.vehicle == true ||
            profile.mappings.contains { $0.actions.contains { if case .tesla = $0 { return true }; return false } }
        if !usesCar { if connected || working { disconnect() }; return }
        guard !vin.isEmpty, !connected, !working, !awaitingCard else { return }
        Task {
            guard epoch == profileEpoch else { return }
            _ = await ensureConnection(offerPairing: false)
        }
    }

    private func report(_ error: Error) {
        switch error {
        case TeslaBLEError.notConnected:
            connected = false
            status = "Connection lost · next command will reconnect"
        case TeslaBLEError.bluetoothUnavailable: status = "Enable Bluetooth and allow Runes access."
        case TeslaBLEError.scanTimeout: status = "Car not found. Check the VIN and move closer."
        case TeslaBLEError.handshakeFailed:
            connected = false
            status = "Could not establish a session. Check the key in the car."
        case TeslaBLEError.connectionFailed, TeslaBLEError.fetchFailed:
            connected = false
            status = "Session unavailable · next gesture will reconnect"
        case TeslaBLEError.keychain: status = "Unlock iPhone to access your key."
        case TeslaBLEError.commandRejected: status = "Vehicle declined this action."
        case TeslaBLEError.commandTimeout:
            connected = false
            status = "Response timed out. Check the car before retrying."
        default: status = "Could not complete the request. Check the car and reconnect."
        }
    }

    func title(_ action: VehicleAction) -> String {
        switch action {
        case .limit: return "Charge limit · \(options.limit)%"
        case .amps: return "Charge current · \(options.amps) A"
        case .startSchedule: return "Daily charging · " + TeslaOptions.clock(options.chargeTime)
        case .departure: return "Precondition · " + TeslaOptions.clock(options.departure) + (options.weekdays ? " weekdays" : " daily")
        case .seatOn: return seat.rawValue + " · Seat heat \(heat)"
        case .seatOff, .seatUp, .seatDown, .seatLow, .seatMedium, .seatHigh,
             .coolOff, .coolLow, .coolMedium, .coolHigh, .autoSeatOn, .autoSeatOff:
            return seat.rawValue + " · " + action.rawValue
        default: return action.rawValue
        }
    }

    // Do not queue access commands for a later unlock. PINs live only in this request.
    private func confirm(_ title: String, needsPIN: Bool, pairing: Bool = false) async -> String? {
        let app = UIApplication.shared
        guard app.applicationState == .active,
              let scene = app.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }),
              var presenter = scene.keyWindow?.rootViewController else { return nil }
        while let top = presenter.presentedViewController { presenter = top }
        guard !(presenter is UIAlertController), !presenter.isBeingDismissed else { return nil }
        let explanation = pairing
            ? "Two saved-key connections failed. While parked, request driver access for the existing key on Tesla ending in \(vin.suffix(6)). Approve with your key card. The original command will not run."
            : "Send to Tesla ending in \(vin.suffix(6))? Check the vehicle and surroundings first."
        let alert = UIAlertController(title: title, message: explanation, preferredStyle: .alert)
        if needsPIN {
            alert.addTextField { field in
                field.isSecureTextEntry = true
                field.keyboardType = .numberPad
                field.placeholder = "4-digit valet PIN"
            }
        }
        var result: String?
        var done = false
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in done = true })
        alert.addAction(UIAlertAction(title: pairing ? "Request pairing" : "Send", style: .default) { [weak alert] _ in
            result = alert?.textFields?.first?.text ?? ""
            done = true
        })
        presenter.present(alert, animated: true)
        defer { if !done { alert.dismiss(animated: false) } }
        for _ in 0..<150 {
            guard app.applicationState == .active, pairing || connected, !Task.isCancelled else { return nil }
            if done {
                guard let result, !needsPIN || result.range(of: "^[0-9]{4}$", options: .regularExpression) != nil else { return nil }
                return result
            }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return nil }
        }
        return nil
    }

    func perform(_ action: VehicleAction) async -> Bool {
        if action.needsConfirmation && UIApplication.shared.applicationState != .active {
            status = "Open Runes to confirm this action."
            return false
        }
        let epoch = profileEpoch
        guard await ensureConnection(), epoch == profileEpoch, connected, let client, !Task.isCancelled else { return false }
        guard !busy, !Rotary.shared.held else { status = "Finish the current adjustment first."; return false }
        busy = true
        defer { busy = false }
        let description = self.title(action)
        let options = self.options
        let seat = self.seat
        let level = heat
        var pin = ""
        if action.needsConfirmation {
            guard let answer = await confirm(description, needsPIN: action.needsPIN) else {
                status = "Cancelled or unavailable · confirm with Runes open"
                return false
            }
            pin = answer
        }
        guard epoch == profileEpoch, connected, self.client === client, !Task.isCancelled else { return false }
        let command: TeslaBLE.Command
        switch action {
        case .seatOn, .seatOff, .seatLow, .seatMedium, .seatHigh, .seatUp, .seatDown:
            let intensity: Int
            if action == .seatUp || action == .seatDown {
                do {
                    let state = try await client.fetch(.categories([.climate]), timeout: .seconds(2))
                    let current: Int? = switch seat {
                    case .driver: state.climate?.seatHeaterFrontLeft?.rawValue
                    case .passenger: state.climate?.seatHeaterFrontRight?.rawValue
                    case .left: state.climate?.seatHeaterRearLeft?.rawValue
                    case .center: state.climate?.seatHeaterRearCenter?.rawValue
                    case .right: state.climate?.seatHeaterRearRight?.rawValue
                    }
                    guard let current else { status = "Missing seat heat level"; return false }
                    intensity = min(3, max(0, current + (action == .seatUp ? 1 : -1)))
                } catch { report(error); return false }
            } else {
                intensity = [.seatOff: 0, .seatLow: 1, .seatMedium: 2, .seatHigh: 3][action] ?? level
            }
            let heatLevel: TeslaBLE.Command.Climate.SeatHeaterLevel = [.off, .low, .medium, .high][intensity]
            command = .climate(.setSeatHeater(level: heatLevel, seat: seat.position))
        case .coolOff, .coolLow, .coolMedium, .coolHigh, .autoSeatOn, .autoSeatOff:
            guard seat == .driver || seat == .passenger else {
                status = "Select a front seat in Tesla settings"
                return false
            }
            let front: TeslaBLE.Command.Climate.FrontSeatPosition = seat == .driver ? .frontLeft : .frontRight
            if action == .autoSeatOn || action == .autoSeatOff {
                command = .climate(.autoSeatAndClimate(enabled: action == .autoSeatOn, positions: [front]))
            } else {
                let cooling: TeslaBLE.Command.Climate.SeatCoolerLevel = action == .coolOff ? .off : action == .coolLow ? .low : action == .coolMedium ? .medium : .high
                command = .climate(.setSeatCooler(level: cooling, seat: front))
            }
        case .garage:
            guard let latitude = Float(options.latitude), let longitude = Float(options.longitude),
                  (-90...90).contains(latitude), (-180...180).contains(longitude) else {
                status = "Set HomeLink coordinates in Settings → Tesla"
                return false
            }
            command = .actions(.triggerHomelink(latitude: latitude, longitude: longitude))
        case .playPause: command = .media(.togglePlayback)
        case .next: command = .media(.nextTrack)
        case .previous: command = .media(.previousTrack)
        case .volumeUp: command = .media(.volumeUp)
        case .volumeDown: command = .media(.volumeDown)
        case .favoriteNext: command = .media(.nextFavorite)
        case .favoritePrevious: command = .media(.previousFavorite)
        case .wheelOn: command = .climate(.setSteeringWheelHeater(true))
        case .wheelOff: command = .climate(.setSteeringWheelHeater(false))
        case .climateOn: command = .climate(.on)
        case .climateOff: command = .climate(.off)
        case .maxOn: command = .climate(.setPreconditioningMax(enabled: true, manualOverride: true))
        case .maxOff: command = .climate(.setPreconditioningMax(enabled: false, manualOverride: true))
        case .keep: command = .climate(.setKeeperMode(.on))
        case .dog: command = .climate(.setKeeperMode(.dog))
        case .camp: command = .climate(.setKeeperMode(.camp))
        case .keeperOff: command = .climate(.setKeeperMode(.off))
        case .bioOn: command = .climate(.setBioweaponDefenseMode(enabled: true, manualOverride: true))
        case .bioOff: command = .climate(.setBioweaponDefenseMode(enabled: false, manualOverride: true))
        case .overheat: command = .climate(.setCabinOverheatProtection(enabled: true, fanOnly: false))
        case .fanOnly: command = .climate(.setCabinOverheatProtection(enabled: true, fanOnly: true))
        case .overheatOff: command = .climate(.setCabinOverheatProtection(enabled: false, fanOnly: false))
        case .overheatLow: command = .climate(.setCabinOverheatProtectionTemperature(level: .low))
        case .overheatMedium: command = .climate(.setCabinOverheatProtectionTemperature(level: .medium))
        case .overheatHigh: command = .climate(.setCabinOverheatProtectionTemperature(level: .high))
        case .vent: command = .actions(.ventWindows)
        case .windows: command = .actions(.closeWindows)
        case .frunk: command = .security(.openFrunk)
        case .trunk: command = .security(.openTrunk)
        case .closeTrunk: command = .security(.closeTrunk)
        case .openPort: command = .charge(.openPort)
        case .closePort: command = .charge(.closePort)
        case .chargeStart: command = .charge(.start)
        case .chargeStop: command = .charge(.stop)
        case .limit: command = .charge(.setLimit(percent: Int32(options.limit)))
        case .amps: command = .charge(.setAmps(Int32(options.amps)))
        case .startSchedule: command = .charge(.scheduleCharging(enabled: true, timeAfterMidnightMinutes: Int32(options.chargeTime)))
        case .stopSchedule: command = .charge(.scheduleCharging(enabled: false, timeAfterMidnightMinutes: 0))
        case .departure: command = .charge(.scheduleDeparture(.init(departureTimeMinutes: Int32(options.departure), preconditioning: options.weekdays ? .weekdays : .allDays)))
        case .clearDeparture: command = .charge(.clearScheduledDeparture)
        case .lock: command = .security(.lock)
        case .unlock: command = .security(.unlock)
        case .sentryOn: command = .security(.setSentryMode(true))
        case .sentryOff: command = .security(.setSentryMode(false))
        case .valetOn: command = .security(.setValetMode(enabled: true, password: pin))
        case .valetOff: command = .security(.setValetMode(enabled: false, password: pin))
        case .wake: command = .security(.wakeVehicle)
        case .drive: command = .security(.remoteDrive)
        case .flash: command = .actions(.flashLights)
        case .honk: command = .actions(.honk)
        }
        guard epoch == profileEpoch, connected, self.client === client, !Task.isCancelled else { return false }
        CommandHistory.shared.add("Tesla", description)
        do {
            try await client.send(command, timeout: .seconds(3))
            status = description
            return true
        } catch { report(error); return false }
    }

    func baseline(_ target: ScaleTarget) async -> CarScale? {
        guard await ensureConnection(), connected, let client, !Task.isCancelled else { return nil }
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

    private func time(_ key: WritableKeyPath<TeslaOptions, Int>) -> Binding<Date> {
        Binding(get: {
            let minutes = car.options[keyPath: key]
            return Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
        }, set: { date in
            let fields = Calendar.current.dateComponents([.hour, .minute], from: date)
            car.options[keyPath: key] = (fields.hour ?? 0) * 60 + (fields.minute ?? 0)
        })
    }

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
                Text("Pair while parked. Approve the new driver key in the car. To revoke access, remove this key in the vehicle’s Locks settings. Switching to Car or using a Tesla action or dial reconnects automatically. If needed, unlock to reconnect and repeat the gesture. After two failed handshakes, a foreground gesture can offer pairing with the existing key.")
            }
            Section {
                Picker("Driver dial", selection: $car.zones) {
                    ForEach(DriverZones.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            } header: { Text("Climate") } footer: {
                Text("By default, the driver dial adjusts both zones. Link if equal moves both only when they start at the same temperature. For independent control, enable Split in the car and choose Driver only. The passenger dial always leaves the driver setting alone.")
            }
            Section("Seat heat & cooling") {
                Picker("Seat", selection: $car.seat) {
                    ForEach(CabinSeat.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("Heat", selection: $car.heat) {
                    Text("Low").tag(1)
                    Text("Medium").tag(2)
                    Text("High").tag(3)
                }.pickerStyle(.segmented)
            }
            Section("Charging") {
                Stepper("Charge limit · \(car.options.limit)%", value: $car.options.limit, in: 50...100)
                Stepper("Current · \(car.options.amps) A", value: $car.options.amps, in: 1...80)
            }
            Section {
                DatePicker("Start charging", selection: time(\.chargeTime), displayedComponents: .hourAndMinute)
                DatePicker("Departure", selection: time(\.departure), displayedComponents: .hourAndMinute)
                Toggle("Weekday departures only", isOn: $car.options.weekdays)
            } header: { Text("Schedules") } footer: {
                Text("Use the car’s local time. These settings are shared by all profiles. A mapped action sends the schedule to your car.")
            }
            Section {
                TextField("Latitude", text: $car.options.latitude).keyboardType(.numbersAndPunctuation)
                TextField("Longitude", text: $car.options.longitude).keyboardType(.numbersAndPunctuation)
            } header: { Text("HomeLink") } footer: {
                Text("Enter your garage coordinates in decimal degrees. Requires HomeLink configured in the car.")
            }
            Section {
                Text("Under Gestures, select Car to edit all three pinch dials and taps. Choose a Tesla action to use Bluetooth. Double-tap index needs your Shortcut name.")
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
