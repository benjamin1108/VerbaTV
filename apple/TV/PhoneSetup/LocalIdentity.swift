import CryptoKit
import Foundation
import Network
import Security

/// One self-signed TLS identity per 180-second pairing session. Nothing is written to disk.
/// Security.framework owns the EC key and signs the certificate. The QR never contains the key.
struct LocalIdentity {
    let options: NWProtocolTLS.Options
    let fingerprint: String

    init(ip: String) throws {
        let fail = VerbaError("无法启动本地加密连接。")
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
        ]
        guard let secret = SecKeyCreateRandomKey(attributes as CFDictionary, nil),
              let publicKey = SecKeyCopyPublicKey(secret),
              let point = SecKeyCopyExternalRepresentation(publicKey, nil) as Data?,
              let address = IPv4Address(ip) else { throw fail }

        let signatureType = sequence(oid([42, 134, 72, 206, 61, 4, 3, 2]))
        let keyType = sequence(oid([42, 134, 72, 206, 61, 2, 1]), oid([42, 134, 72, 206, 61, 3, 1, 7]))
        let name = sequence(der(0x31, sequence(oid([85, 4, 3]), der(12, Data("Verba TV Local Setup".utf8)))))
        let validity = sequence(utc(-600), utc(86400))
        let san = sequence(oid([85, 29, 17]), der(4, sequence(der(0x87, address.rawValue))))
        let auth = sequence(oid([85, 29, 37]), der(4, sequence(oid([43, 6, 1, 5, 5, 7, 3, 1]))))
        let serial = Data([1] + (0..<15).map { _ in UInt8.random(in: 0...255) })
        let body = sequence(
            der(0xa0, der(2, Data([2]))), der(2, serial), signatureType, name, validity, name,
            sequence(keyType, bits(point)), der(0xa3, sequence(san, auth)))
        guard let signature = SecKeyCreateSignature(secret, .ecdsaSignatureMessageX962SHA256, body as CFData, nil)
            as Data? else { throw fail }
        let bytes = sequence(body, signatureType, bits(signature))
        guard let cert = SecCertificateCreateWithData(nil, bytes as CFData),
              let identity = SecIdentityCreate(nil, cert, secret),
              let networkIdentity = sec_identity_create(identity) else { throw fail }
        options = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(options.securityProtocolOptions, networkIdentity)
        sec_protocol_options_set_min_tls_protocol_version(options.securityProtocolOptions, .TLSv12)
        fingerprint = SHA256.hash(data: bytes).map { String(format: "%02X", $0) }.joined()
    }
}

private func der(_ kind: UInt8, _ value: Data) -> Data {
    let n = value.count
    let size: [UInt8]
    if n < 128 { size = [UInt8(n)] }
    else if n < 256 { size = [0x81, UInt8(n)] }
    else { size = [0x82, UInt8(n >> 8), UInt8(n & 255)] }
    return Data([kind] + size) + value
}
private func sequence(_ fields: Data...) -> Data { der(0x30, fields.reduce(Data(), +)) }
private func oid(_ bytes: [UInt8]) -> Data { der(6, Data(bytes)) }
private func bits(_ value: Data) -> Data { der(3, Data([0]) + value) }
private func utc(_ interval: TimeInterval) -> Data {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.timeZone = TimeZone(secondsFromGMT: 0)
    format.dateFormat = "yyMMddHHmmss'Z'"
    return der(23, Data(format.string(from: Date().addingTimeInterval(interval)).utf8))
}
