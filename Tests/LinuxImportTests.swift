import Foundation
import CryptoKit

@main struct LinuxImportTests {
    static func main() throws {
        let key = P256.Signing.PrivateKey().rawRepresentation
        let point = P256.Signing.PrivateKey().publicKey.x963Representation
        func bundle(_ bytes: Data, version: Int = 1) throws -> String {
            let fields: [String: Any] = ["format":"air-gestures-band", "version":version,
                                         "owner_key":bytes.base64EncodedString()]
            return String(decoding: try JSONSerialization.data(withJSONObject: fields), as: UTF8.self)
        }
        let short = try IdentityTransfer.parse(bundle(key))
        precondition(short.privateKey == key && short.bandPoint == nil && short.allowMissingBandKey == true)
        let full = try IdentityTransfer.parse(bundle(key + point))
        precondition(full.privateKey == key && full.bandPoint == Data(point.dropFirst()) && full.allowMissingBandKey != true)
        for bad in [try bundle(key, version: 99), try bundle(Data(repeating: 0, count: 32)),
                    try bundle(key + Data([4]) + Data(repeating: 0, count: 64)), "{}"] {
            precondition((try? IdentityTransfer.parse(bad)) == nil)
        }
        print("Linux identity validation passed")
    }
}
