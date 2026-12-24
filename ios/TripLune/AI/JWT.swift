import CryptoKit
import Foundation
import Security

/// Base64url helpers, PKCE and RS256 ID-token verification against a JWKS (no third-party dependencies).
nonisolated enum JWT {
    enum VerificationError: LocalizedError {
        case malformed, unknownKey, badSignature, issuer, audience, expired, nonce

        var errorDescription: String? {
            switch self {
            case .malformed: String(localized: "The sign-in response was malformed.")
            case .unknownKey: String(localized: "Couldn't find OpenAI's signing key for this sign-in.")
            case .badSignature: String(localized: "The sign-in response failed its signature check.")
            case .issuer, .audience: String(localized: "The sign-in response wasn't issued for TripLune.")
            case .expired: String(localized: "The sign-in response has expired. Please try again.")
            case .nonce: String(localized: "The sign-in response didn't match this attempt. Please try again.")
            }
        }
    }

    // MARK: Base64url

    static func base64url(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func base64urlDecode(_ s: String) -> Data? {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b)
    }

    static func randomURLSafe(bytes: Int = 32) -> String {
        var buffer = [UInt8](repeating: 0, count: bytes)
        if SecRandomCopyBytes(kSecRandomDefault, bytes, &buffer) != errSecSuccess {
            buffer = (0..<bytes).map { _ in UInt8.random(in: 0...255) }
        }
        return base64url(Data(buffer))
    }

    /// RFC 7636 S256: base64url(SHA-256(ASCII(verifier))) without padding.
    static func codeChallenge(for verifier: String) -> String {
        base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    // MARK: Decoding

    struct Parts {
        let header: JSON
        let claims: JSON
        let signingInput: Data
        let signature: Data
    }

    static func decode(_ token: String) -> Parts? {
        let segments = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard segments.count == 3, let h = base64urlDecode(segments[0]), let c = base64urlDecode(segments[1]),
              let sig = base64urlDecode(segments[2]),
              let header = try? JSONDecoder().decode(JSON.self, from: h),
              let claims = try? JSONDecoder().decode(JSON.self, from: c) else { return nil }
        return Parts(header: header, claims: claims, signingInput: Data("\(segments[0]).\(segments[1])".utf8), signature: sig)
    }

    // MARK: Verification

    /// Verifies signature (RS256 with the JWKS key matching `kid`), issuer, audience, expiry and nonce.
    static func verifyIDToken(_ token: String, jwks: JSON, issuer: String, clientID: String, nonce: String?,
                              now: Date = .now) throws -> JSON {
        guard let parts = decode(token) else { throw VerificationError.malformed }
        guard parts.header["alg"]?.string == "RS256" else { throw VerificationError.malformed }
        let kid = parts.header["kid"]?.string
        let keys = jwks["keys"]?.array ?? []
        guard let jwk = keys.first(where: { kid == nil || $0["kid"]?.string == kid }), jwk["kty"]?.string == "RSA",
              let n = jwk["n"]?.string.flatMap(base64urlDecode), let e = jwk["e"]?.string.flatMap(base64urlDecode),
              let key = rsaPublicKey(modulus: n, exponent: e) else { throw VerificationError.unknownKey }
        var error: Unmanaged<CFError>?
        guard SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256, parts.signingInput as CFData,
                                    parts.signature as CFData, &error) else { throw VerificationError.badSignature }
        try validate(claims: parts.claims, issuer: issuer, clientID: clientID, nonce: nonce, now: now)
        return parts.claims
    }

    static func validate(claims: JSON, issuer: String, clientID: String, nonce: String?, now: Date = .now) throws {
        guard claims["iss"]?.string == issuer else { throw VerificationError.issuer }
        let aud = claims["aud"]?.string.map { [$0] } ?? claims["aud"]?.strings ?? []
        guard aud.contains(clientID) else { throw VerificationError.audience }
        guard let exp = claims["exp"]?.number, Date(timeIntervalSince1970: exp) > now.addingTimeInterval(-60) else {
            throw VerificationError.expired
        }
        if let nonce, claims["nonce"]?.string != nonce { throw VerificationError.nonce }
        guard claims["sub"]?.string.nonEmpty != nil else { throw VerificationError.malformed }
    }

    /// Builds a SecKey from an RSA modulus/exponent (PKCS#1 RSAPublicKey DER).
    static func rsaPublicKey(modulus: Data, exponent: Data) -> SecKey? {
        func integer(_ d: Data) -> Data {
            var bytes = [UInt8](d)
            while bytes.count > 1, bytes[0] == 0 { bytes.removeFirst() }
            if let first = bytes.first, first & 0x80 != 0 { bytes.insert(0, at: 0) }
            return Data([0x02]) + length(bytes.count) + Data(bytes)
        }
        func length(_ n: Int) -> Data {
            if n < 0x80 { return Data([UInt8(n)]) }
            var len = n
            var out: [UInt8] = []
            while len > 0 { out.insert(UInt8(len & 0xff), at: 0); len >>= 8 }
            return Data([0x80 | UInt8(out.count)] + out)
        }
        let body = integer(modulus) + integer(exponent)
        let der = Data([0x30]) + length(body.count) + body
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits as String: modulus.drop(while: { $0 == 0 }).count * 8,
        ]
        return SecKeyCreateWithData(der as CFData, attrs as CFDictionary, nil)
    }
}
