import CryptoKit
import Foundation

/// Manual device setup steps the app cannot observe directly, such as turning on certificate
/// trust on an iPhone. The user confirms them in the setup guide.
enum DeviceSetupConfirmationID: String, CaseIterable, Codable {
    case iosProfileInstalled = "ios.profileInstalled"
    case iosCertificateTrusted = "ios.certificateTrusted"
    case iosProxyConfigured = "ios.proxyConfigured"
    case tvosProfileInstalled = "tvos.profileInstalled"
    case tvosCertificateTrusted = "tvos.certificateTrusted"
}

/// What a confirmation depended on when the user made it. If any of these facts changes, the
/// confirmation no longer describes the device and reads as stale. For example, a new root
/// certificate needs trusting again, and a new Mac address or port needs new proxy settings.
struct DeviceSetupConfirmationContext: Equatable {
    var certificateFingerprint: String?
    var proxyHost: String?
    var proxyPort: UInt16?

    init(certificateFingerprint: String? = nil, proxyHost: String? = nil, proxyPort: UInt16? = nil) {
        self.certificateFingerprint = certificateFingerprint
        self.proxyHost = proxyHost
        self.proxyPort = proxyPort
    }

    /// A one-way digest of the context. Only this is saved, so the Mac's address and the
    /// certificate fingerprint never sit in preferences as plain text.
    var digest: String {
        let fields = [certificateFingerprint ?? "", proxyHost ?? "", proxyPort.map(String.init) ?? ""]
        let bytes = Data(fields.joined(separator: "\u{0}").utf8)
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
}

enum DeviceSetupConfirmationState: Equatable {
    case notConfirmed
    case confirmed(Date)
    /// Confirmed earlier, but the certificate, Mac address or port has changed since.
    case stale(Date)

    var isConfirmed: Bool {
        if case .confirmed = self { return true }
        return false
    }
}

/// Keeps the user's manual setup confirmations across launches, so reopening a setup guide
/// shows the steps already done. Each confirmation is stored with a digest of its context and
/// compared with the current context when read.
@MainActor
final class DeviceSetupConfirmationStore: ObservableObject {
    struct Record: Codable, Equatable {
        var confirmedAt: Date
        var contextDigest: String
    }

    static let defaultsKey = "deviceSetupConfirmations.v2"

    @Published private(set) var records: [DeviceSetupConfirmationID: Record]
    private let defaults: UserDefaults
    private let now: () -> Date

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
        if let data = defaults.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode([String: Record].self, from: data) {
            records = Dictionary(uniqueKeysWithValues: decoded.compactMap { key, value in
                DeviceSetupConfirmationID(rawValue: key).map { ($0, value) }
            })
        } else {
            records = [:]
        }
    }

    func state(_ id: DeviceSetupConfirmationID,
               context: DeviceSetupConfirmationContext) -> DeviceSetupConfirmationState {
        guard let record = records[id] else { return .notConfirmed }
        return record.contextDigest == context.digest ? .confirmed(record.confirmedAt) : .stale(record.confirmedAt)
    }

    func confirm(_ id: DeviceSetupConfirmationID, context: DeviceSetupConfirmationContext) {
        records[id] = Record(confirmedAt: now(), contextDigest: context.digest)
        persist()
    }

    func clear(_ id: DeviceSetupConfirmationID) {
        guard records.removeValue(forKey: id) != nil else { return }
        persist()
    }

    private func persist() {
        let encoded = Dictionary(uniqueKeysWithValues: records.map { ($0.key.rawValue, $0.value) })
        if let data = try? JSONEncoder().encode(encoded) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }
}
