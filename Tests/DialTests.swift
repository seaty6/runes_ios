import Foundation

@main struct DialTests {
    static func main() throws {
        func turn(_ a: Double) -> [Double] { [cos(a * .pi/360),0,sin(a * .pi/360),0] }
        var trend = TemperatureTrend()
        let trace = [80,81,82,80,80,82,81,81,81,80]
        let output = trace.enumerated().map { i, value in
            80 + trend.update(value - 80, at: Double(i) / 10)
        }
        precondition(output == [80,81,82,82,82,82,82,82,81,80])
        var warm = DialMath(value: 50, degrees: 3, reverse: false, limits: 29...52)
        warm.update(turn(0), at: 0)
        warm.update(turn(30), at: 0.1)
        precondition(warm.value == 52)
        warm.update(turn(26), at: 0.2)
        precondition(warm.value == 51)
        var throttle = LiveGate()
        precondition(throttle.maySend(0))
        throttle.start(0)
        precondition(!throttle.maySend(0.19) && throttle.maySend(0.2))
        precondition(throttle.finish(0.5) && !throttle.finish(0.501))
        var dial = DialMath(value: 50, degrees: 2, reverse: false)
        dial.update(turn(160), at: 0)
        dial.update(turn(191).map { -$0 }, at: 0.1)
        precondition(dial.value == 65)
        dial.update(turn(169), at: 0.2)
        precondition(dial.value == 55)
        dial.update(turn(300), at: 1)
        dial.update([.nan], at: 1.1)
        precondition(dial.value == 55)
        var inverted = DialMath(value: 96, degrees: 2, reverse: true)
        inverted.update(turn(0), at: 0)
        inverted.update(turn(-21), at: 0.1)
        precondition(inverted.value == 100)
        inverted.update(turn(-10), at: 0.2)
        precondition(inverted.value == 95)
        var resting = DialMath(value: 50, degrees: 1, reverse: false)
        resting.update(turn(0), at: 0)
        resting.update(turn(4), at: 0.1)
        precondition(!resting.turned && resting.value == 50)
        resting.update(turn(40), at: 0.7)
        resting.update(turn(44), at: 0.8)
        precondition(!resting.turned && resting.value == 50)
        resting.update(turn(49.5), at: 0.9)
        precondition(resting.turned && resting.value == 59)
        let bad = AirBundle(format: "air-gestures-band", version: 1, owner_key: Data(repeating: 1, count: 97))
        precondition((try? bad.transfer()) == nil)
        var scope = ScopeWindow()
        for _ in 0..<70 { scope.append((0..<128).map(UInt16.init)) }
        precondition(scope.channels[7].count == 1024 && scope.channels[7].last == 127 && scope.channels[0][1] == 8)
        let request = ShortcutRequest(name: "A + B & C", value: 78)
        let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
        precondition(query.map(\.value) == [request.name, "text", "78"])
        for n in [31,32,33,96,97,98] {
            var bytes = Data(repeating: 7, count: n)
            if n == 97 { bytes[32] = 4 }
            let bundle = AirBundle(format: "air-gestures-band", version: 1, owner_key: bytes)
            let data = try? bundle.transfer()
            precondition((data != nil) == (n == 32 || n == 97))
            if let data {
                let fields = try JSONSerialization.jsonObject(with: data) as! [String:Any]
                precondition(fields["allowMissingBandKey"] as? Bool == (n == 32))
                precondition((fields["bandPoint"] != nil) == (n == 97))
            }
        }
        print("Dial, scope, Shortcut URL and Air Gestures format checks passed")
    }
}
