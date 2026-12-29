import Foundation
import Network
import Combine

/// A single screen owns the listener, verification request and acceptance callback.
@MainActor
final class PhoneSetup: ObservableObject {
    typealias Receive = (String, [ModelDirectory.Entry]) -> Void
    @Published private(set) var url: URL?
    @Published private(set) var expires: Date?
    @Published private(set) var issue: String?
    @Published private(set) var fingerprint = ""
    private var listener: NWListener?
    private var inputs = [ObjectIdentifier: NWConnection]()
    private var deadlines = [ObjectIdentifier: Task<Void, Never>]()
    private var expiry: Task<Void, Never>?
    private var verification: Task<Void, Never>?
    private var generation = UUID()
    private var session = PairingSession()
    private var page = Data()
    private var origin = ""
    private var receive: Receive?
    private var profile = Profile()

    func start(_ profile: Profile, receive: @escaping Receive) {
        stop()
        issue = nil
        let id = generation
        self.receive = receive
        self.profile = profile
        self.profile.key = ""
        session = PairingSession()
        do {
            let ip = try Self.localAddress()
            let tls = try LocalIdentity(ip: ip)
            fingerprint = tls.fingerprint
            guard let resource = Bundle.main.url(forResource: "PhoneSetup", withExtension: "html") else {
                throw VerbaError("扫码页面不可用。")
            }
            let html = try String(contentsOf: resource, encoding: .utf8)
                .replacingOccurrences(of: "__VERBA_PROVIDER__", with: profile.provider.label)
                .replacingOccurrences(of: "__VERBA_NONCE__", with: session.nonce)
            page = Data(html.utf8)
            let config = NWParameters(tls: tls.options, tcp: .init())
            config.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(ip), port: .any)
            let server = try NWListener(using: config)
            listener = server
            server.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self, self.generation == id else { return }
                    switch state {
                    case .ready:
                        guard let port = self.listener?.port else { return }
                        self.origin = "https://\(ip):\(port.rawValue)"
                        self.url = URL(string: self.origin + "/#" + self.session.ticket)
                    case .failed, .waiting:
                        self.fail("无法连接家庭网络，请检查本地网络权限。")
                    default: break
                    }
                }
            }
            server.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in
                    guard let self, id == self.generation, self.inputs.count < 4 else {
                        connection.cancel()
                        return
                    }
                    self.accept(connection)
                }
            }
            expires = Date().addingTimeInterval(180)
            expiry = Task { [weak self] in
                try? await Task.sleep(for: .seconds(180))
                if !Task.isCancelled { self?.fail("扫码已过期，请重新打开。") }
            }
            server.start(queue: .main)
        } catch { fail(error.localizedDescription) }
    }

    func stop() {
        generation = UUID()
        listener?.cancel()
        listener = nil
        verification?.cancel()
        verification = nil
        expiry?.cancel()
        expiry = nil
        for timer in deadlines.values { timer.cancel() }
        deadlines.removeAll()
        for connection in inputs.values { connection.cancel() }
        inputs.removeAll()
        url = nil
        expires = nil
        fingerprint = ""
        receive = nil
        page = Data()
        profile = Profile()
    }

    private func fail(_ reason: String) { stop(); issue = reason }

    private func accept(_ connection: NWConnection) {
        let key = ObjectIdentifier(connection)
        inputs[key] = connection
        connection.start(queue: .main)
        deadlines[key] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { self?.close(connection) }
        }
        read(connection, Data())
    }

    private func read(_ connection: NWConnection, _ prior: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, end, error in
            Task { @MainActor in
                guard let self, self.inputs[ObjectIdentifier(connection)] != nil else { return }
                guard error == nil, let data else { self.close(connection); return }
                let bytes = prior + data
                switch self.session.inspect(bytes, origin: self.origin) {
                case .more:
                    if end { self.close(connection) } else { self.read(connection, bytes) }
                case .page: self.respond(connection, 200, page: self.page)
                case .failure(let status): self.respond(connection, status)
                case .submit(let key): self.verify(key, connection)
                }
            }
        }
    }

    private func verify(_ key: String, _ connection: NWConnection) {
        deadlines.removeValue(forKey: ObjectIdentifier(connection))?.cancel()
        let id = generation
        var draft = profile
        draft.key = key
        verification = Task { [weak self] in
            let status: Int
            var entries = [ModelDirectory.Entry]()
            do {
                entries = try await ModelDirectory.catalog(draft)
                status = entries.isEmpty ? 422 : 200
            } catch {
                let code = (error as? HTTPFailure)?.status ?? 0
                status = [400, 401, 403].contains(code) ? 422 : 503
            }
            guard let self, id == self.generation, !Task.isCancelled else { return }
            let final = self.session.finish(status)
            self.respond(connection, final) {
                if final == 200 {
                    let callback = self.receive
                    self.stop()
                    callback?(key, entries)
                } else if self.session.attempts >= 6 { self.fail("验证次数已用完，请重新扫码。") }
            }
        }
    }

    private func respond(_ connection: NWConnection, _ status: Int, page: Data = Data(),
                         completion: (@MainActor () -> Void)? = nil) {
        let id = generation
        connection.send(content: session.response(status, page: page), completion: .contentProcessed { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == id else { return }
                self.close(connection)
                completion?()
            }
        })
    }

    private func close(_ connection: NWConnection) {
        let key = ObjectIdentifier(connection)
        deadlines.removeValue(forKey: key)?.cancel()
        inputs.removeValue(forKey: key)?.cancel()
    }

    private static func localAddress() throws -> String {
        let error = VerbaError("请将手机与电视连接到同一家庭网络。")
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { throw error }
        defer { freeifaddrs(first) }
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let item = entry.pointee
            guard String(cString: item.ifa_name).hasPrefix("en"),
                  (Int32(item.ifa_flags) & IFF_UP) != 0,
                  let address = item.ifa_addr, address.pointee.sa_family == AF_INET else { continue }
            var bytes = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &bytes, socklen_t(bytes.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: bytes)
            let parts = ip.split(separator: ".").compactMap { Int($0) }
            if parts.count == 4 && (parts[0] == 10 || (parts[0] == 192 && parts[1] == 168)
                || (parts[0] == 172 && (16...31).contains(parts[1]))) { return ip }
        }
        throw error
    }
}
