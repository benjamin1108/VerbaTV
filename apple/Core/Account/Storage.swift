import Foundation
import Security

enum Vault {
    private static func query(_ id: String) -> JSON {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "VerbaTV") + ".vault",
            kSecAttrAccount as String: id,
        ]
    }

    static func read<T: Decodable>(_ id: String, as type: T.Type) throws -> T? {
        var search = query(id)
        search[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw VerbaError("无法读取钥匙串，请解锁设备后重试。")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    static func save<T: Encodable>(_ value: T, id: String) throws {
        var search = query(id)
        let attrs: JSON = [
            kSecValueData as String: try JSONEncoder().encode(value),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(search as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            search.merge(attrs) { $1 }
            status = SecItemAdd(search as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw VerbaError("无法保存到本机钥匙串。") }
    }

    static func delete(_ id: String) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        if status != errSecSuccess, status != errSecItemNotFound { throw VerbaError("清除凭证失败。") }
    }
}

enum Store {
    static func read<T: Decodable>(_ key: String, _ fallback: T) -> T {
        guard let data = UserDefaults.standard.data(forKey: key) else { return fallback }
        return (try? JSONDecoder().decode(T.self, from: data)) ?? fallback
    }
    static func save<T: Encodable>(_ key: String, _ value: T) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }
    static func cache(_ folder: String) -> URL {
        let url = URL.cachesDirectory.appendingPathComponent("VerbaTV").appendingPathComponent(folder)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
