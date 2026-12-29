import Foundation

enum AppRelease {
    #if os(tvOS)
        static let prefix = "tvos-v"
    #else
        static let prefix = "ios-v"
    #endif
    static func latest() async throws -> String? {
        let request = try Transport.request("https://api.github.com/repos/benjamin1108/VerbaTV/releases?per_page=100")
        let data = try await Transport.fetch(request)
        let releases = try JSONSerialization.jsonObject(with: data) as? [JSON] ?? []
        let installed = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        let versions = releases.filter { $0["draft"] as? Bool != true && $0.str("tag_name").hasPrefix(prefix) }
            .map { String($0.str("tag_name").dropFirst(prefix.count)) }
            .filter {
                $0.matchesPattern(#"^\d+\.\d+\.\d+$"#)
                    && $0.compare(installed, options: .numeric) == .orderedDescending
            }
        return versions.max { $0.compare($1, options: .numeric) == .orderedAscending }
    }
}
