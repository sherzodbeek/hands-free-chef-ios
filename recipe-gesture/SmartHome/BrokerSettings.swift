import Foundation
import Observation
import Security

/// How to reach the MQTT broker. Everything but the password lives in UserDefaults; the
/// password lives in the Keychain.
@Observable
final class BrokerSettings {
    private enum Key {
        static let autoDiscover = "broker.autoDiscover"
        static let host = "broker.host"
        static let port = "broker.port"
        static let useTLS = "broker.useTLS"
        static let username = "broker.username"
    }

    static let defaultTLSPort = 8883
    static let defaultPlainPort = 1883
    /// The name the simulator's certificate is issued for (see simulator/setup.sh).
    static let tlsServerName = "hfc-broker"
    /// Bonjour service type the simulator advertises.
    static let bonjourServiceType = "_mqtt._tcp"
    /// CA certificate copied into the app by simulator/setup.sh, used for certificate pinning.
    static let pinnedCAResource = "mqtt-ca"

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let keychain: KeychainStore

    /// Find the broker with Bonjour instead of a typed address.
    var autoDiscover: Bool { didSet { defaults.set(autoDiscover, forKey: Key.autoDiscover) } }
    var host: String { didSet { defaults.set(host, forKey: Key.host) } }
    var port: Int { didSet { defaults.set(port, forKey: Key.port) } }
    var useTLS: Bool { didSet { defaults.set(useTLS, forKey: Key.useTLS) } }
    var username: String { didSet { defaults.set(username, forKey: Key.username) } }
    /// Whether a password is saved (the password itself is never kept in memory here).
    private(set) var hasPassword = false

    init(defaults: UserDefaults = .standard, keychain: KeychainStore = KeychainStore(service: "aut.recipe-gesture.mqtt")) {
        self.defaults = defaults
        self.keychain = keychain
        autoDiscover = defaults.object(forKey: Key.autoDiscover) as? Bool ?? true
        host = defaults.string(forKey: Key.host) ?? ""
        port = defaults.object(forKey: Key.port) as? Int ?? Self.defaultTLSPort
        useTLS = defaults.object(forKey: Key.useTLS) as? Bool ?? true
        username = defaults.string(forKey: Key.username) ?? "hfc-app"
        hasPassword = (try? keychain.password(for: username)) != nil
    }

    var isConfigured: Bool {
        !username.isEmpty && hasPassword && (autoDiscover || !host.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    func password() throws -> String? {
        try keychain.password(for: username)
    }

    func setPassword(_ password: String) throws {
        try keychain.setPassword(password, for: username)
        hasPassword = !password.isEmpty
    }

    /// Re-check the Keychain, e.g. after the username changed.
    func refreshPasswordState() {
        hasPassword = (try? keychain.password(for: username)) != nil
    }

    /// The bundled CA certificate (PEM or DER), if simulator/setup.sh has put one in the app.
    static func loadPinnedCA(bundle: Bundle = .main) -> SecCertificate? {
        for ext in ["pem", "crt", "der"] {
            guard let url = bundle.url(forResource: pinnedCAResource, withExtension: ext),
                  let data = try? Data(contentsOf: url) else { continue }
            if let certificate = certificate(fromPEMOrDER: data) { return certificate }
        }
        return nil
    }

    static func certificate(fromPEMOrDER data: Data) -> SecCertificate? {
        if let text = String(data: data, encoding: .utf8), text.contains("-----BEGIN CERTIFICATE-----") {
            let base64 = text
                .components(separatedBy: .newlines)
                .filter { !$0.hasPrefix("-----") }
                .joined()
            guard let der = Data(base64Encoded: base64) else { return nil }
            return SecCertificateCreateWithData(nil, der as CFData)
        }
        return SecCertificateCreateWithData(nil, data as CFData)
    }
}
