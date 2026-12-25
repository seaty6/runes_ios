import Foundation

/// The band's local Y axis runs along the forearm. Integrate incremental twist
/// so posture changes and quaternion sign changes don't reset the dial.
struct DialMath {
    private var previous: [Double]?
    private var timestamp: Double = 0
    private var remainder = 0.0
    private var travel = 0.0
    private(set) var value: Int
    private(set) var ready = false
    private(set) var turned = false
    let degrees: Double
    let reverse: Bool
    let limits: ClosedRange<Int>

    init(value: Int, degrees: Double, reverse: Bool, limits: ClosedRange<Int> = 0...100) {
        self.limits = limits
        self.value = min(100, max(0, value))
        self.degrees = min(12, max(1, degrees))
        self.reverse = reverse
    }

    mutating func update(_ q: [Double], at time: Double) {
        guard q.count == 4, q.allSatisfy(\.isFinite), time.isFinite else { return }
        let length = sqrt(q.reduce(0) { $0 + $1 * $1 })
        guard length.isFinite, length > 0.0001 else { return }
        let p = q.map { $0 / length }
        defer { previous = p; timestamp = time; ready = true }
        guard let o = previous, time >= timestamp, time - timestamp < 0.4 else {
            remainder = 0; travel = 0
            return
        }
        let w = zip(o, p).reduce(0.0) { $0 + $1.0 * $1.1 }
        let y = o[0]*p[2] + o[1]*p[3] - o[2]*p[0] - o[3]*p[1]
        let delta = 2 * atan2(w < 0 ? -y : y, abs(w)) * 180 / Double.pi
        guard abs(delta) < 50 else { remainder = 0; travel = 0; return }
        remainder += reverse ? -delta : delta
        travel += delta
        if !turned && abs(travel) < 6 { return }
        let steps = Int(remainder / degrees)
        if steps != 0 { turned = true }
        value = min(limits.upperBound, max(limits.lowerBound, value + steps))
        remainder -= Double(steps) * degrees
        if (value == limits.upperBound && remainder > 0) || (value == limits.lowerBound && remainder < 0) { remainder = 0 }
    }
}

struct AirBundle: Decodable {
    let format: String
    let version: Int
    let owner_key: Data

    func transfer() throws -> Data {
        guard format == "air-gestures-band", version == 1,
              owner_key.count == 32 || (owner_key.count == 97 && owner_key[32] == 4)
        else { throw CocoaError(.fileReadCorruptFile) }
        var fields: [String: Any] = ["type": "runes-band-identity", "version": 2,
            "privateKey": owner_key.prefix(32).base64EncodedString(),
            "allowMissingBandKey": owner_key.count == 32]
        if owner_key.count == 97 { fields["bandPoint"] = owner_key.suffix(64).base64EncodedString() }
        return try JSONSerialization.data(withJSONObject: fields)
    }
}

struct ScopeWindow {
    private(set) var channels = Array(repeating: [UInt16](), count: 8)
    mutating func append(_ batch: [UInt16]) {
        guard batch.count == 128 else { return }
        for ch in 0..<8 {
            if channels[ch].count >= 1024 { channels[ch].removeFirst(16) }
            for i in stride(from: ch, to: 128, by: 8) { channels[ch].append(batch[i]) }
        }
    }
}

struct ShortcutRequest: Codable {
    let name: String
    let value: Int?
    var input: String? = nil
    var url: URL? {
        var components = URLComponents(string: "shortcuts://run-shortcut")!
        var items = [URLQueryItem(name: "name", value: name)]
        if let text = input ?? value.map(String.init) {
            items += [URLQueryItem(name: "input", value: "text"), URLQueryItem(name: "text", value: text)]
        }
        components.queryItems = items
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }
}

struct LiveGate {
    private var started = -Double.infinity
    mutating func start(_ time: Double) { started = time }
    func maySend(_ time: Double) -> Bool { time - started >= 0.2 }
    func finish(_ time: Double) -> Bool { time - started <= 0.5 }
}

/// Follow a turn immediately, but require a sustained change of direction
/// before displaying or transmitting a retreat toward the initial setpoint.
struct TemperatureTrend {
    private var accepted = 0
    private var direction = 0
    private var reversingSince: Double?

    mutating func update(_ step: Int, at time: Double) -> Int {
        let movement = (step - accepted).signum()
        if movement == 0 { reversingSince = nil; return accepted }
        if movement == -direction {
            if reversingSince == nil { reversingSince = time }
            guard let start = reversingSince, time - start >= 0.16 else { return accepted }
        }
        reversingSince = nil
        direction = movement
        accepted = step
        return accepted
    }
}

/// A request can be claimed once, by either the automation or a notification tap.
struct BridgeQueue: Codable {
    struct Item: Codable, Identifiable {
        let id: String
        let request: ShortcutRequest
        let due: Date
        let test: Bool
        var claimed: Date?
        var notificationID: String { "runes.bridge." + id }
    }

    private(set) var items: [Item] = []

    mutating func prune(at now: Date) -> [Item] {
        let expired = items.filter { now.timeIntervalSince($0.claimed ?? $0.due) >= ($0.claimed == nil ? 45 : 300) }
        items.removeAll { item in expired.contains { $0.id == item.id } }
        return expired
    }

    mutating func enqueue(_ request: ShortcutRequest, due: Date, test: Bool) -> Item? {
        guard items.count < 32 else { return nil }
        let item = Item(id: UUID().uuidString, request: request, due: due, test: test)
        items.append(item)
        return item
    }

    mutating func claim(at now: Date, id: String? = nil) -> Item? {
        guard let index = items.firstIndex(where: {
            ($0.id == id || id == nil) && $0.claimed == nil && now >= $0.due && now.timeIntervalSince($0.due) < 45
        }) else { return nil }
        items[index].claimed = now
        return items[index]
    }

    mutating func acknowledge(_ id: String) -> Item? {
        guard let i = items.firstIndex(where: { $0.id == id && $0.claimed != nil }) else { return nil }
        return items.remove(at: i)
    }

    mutating func discard(_ id: String) { items.removeAll { $0.id == id } }
}
