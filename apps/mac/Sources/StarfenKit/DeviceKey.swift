import CryptoKit
import Foundation

/// The key pair by which a server knows this device. Where the Mac has a secure chip, the private half never leaves it.
public struct DeviceKey: @unchecked Sendable {
    private enum Pair {
        case chip(SecureEnclave.P256.Signing.PrivateKey)
        case plain(P256.Signing.PrivateKey)
    }

    private let pair: Pair

    /// A new pair: in the chip if there is one and it is wanted there.
    public init(inChip: Bool = true) throws {
        if inChip, SecureEnclave.isAvailable, let key = try? SecureEnclave.P256.Signing.PrivateKey() {
            pair = .chip(key)
        } else {
            pair = .plain(P256.Signing.PrivateKey())
        }
    }

    /// A pair that was kept. Of a pair in the chip, what is kept is of use to that chip only.
    public init(kept: Data) throws {
        let rest = Data(kept.dropFirst())
        switch kept.first {
        case UInt8(ascii: "C"): pair = .chip(try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: rest))
        case UInt8(ascii: "P"): pair = .plain(try P256.Signing.PrivateKey(rawRepresentation: rest))
        default: throw CryptoKitError.incorrectParameterSize
        }
    }

    /// What to keep of it, to have the same pair again.
    public var kept: Data {
        switch pair {
        case .chip(let key): Data("C".utf8) + key.dataRepresentation
        case .plain(let key): Data("P".utf8) + key.rawRepresentation
        }
    }

    public var isInChip: Bool {
        if case .chip = pair { return true }
        return false
    }

    public var publicKey: P256.Signing.PublicKey {
        switch pair {
        case .chip(let key): key.publicKey
        case .plain(let key): key.publicKey
        }
    }

    /// The public half, as a proof carries it.
    public var jwk: JSON {
        // The point of the curve, uncompressed: a 4, then x and y, 32 bytes each.
        let point = publicKey.x963Representation
        return ["kty": "EC", "crv": "P-256", "x": .string(DeviceKey.base64url(point[1..<33])), "y": .string(DeviceKey.base64url(point[33..<65]))]
    }

    /// A proof for one request, good once: that whoever sends it has the private half. With a key, it is bound to that key.
    public func proof(method: String, url: String, key: String? = nil, now: Date = Date(), id: String = UUID().uuidString) throws -> String {
        let header: JSON = ["typ": "dpop+jwt", "alg": "ES256", "jwk": jwk]
        var claims: [String: JSON] = ["jti": .string(id), "htm": .string(method), "htu": .string(url), "iat": .number(now.timeIntervalSince1970.rounded(.down))]
        if let key { claims["ath"] = .string(DeviceKey.base64url(Data(SHA256.hash(data: Data(key.utf8))))) }
        let signed = DeviceKey.base64url(header.data) + "." + DeviceKey.base64url(JSON.object(claims).data)
        let signature: P256.Signing.ECDSASignature
        switch pair {
        case .chip(let key): signature = try key.signature(for: Data(signed.utf8))
        case .plain(let key): signature = try key.signature(for: Data(signed.utf8))
        }
        return signed + "." + DeviceKey.base64url(signature.rawRepresentation)
    }

    public static func base64url(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    public static func data(base64url text: String) -> Data? {
        var text = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while text.count % 4 != 0 { text += "=" }
        return Data(base64Encoded: text)
    }
}
