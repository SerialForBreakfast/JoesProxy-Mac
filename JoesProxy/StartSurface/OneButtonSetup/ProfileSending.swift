import AppKit

/// Sends the iPhone/iPad settings file (a .mobileconfig profile) to a device.
/// AirDrop comes first: the device receives the file without a browser. Apple documents profile
/// install from Safari and Mail; install by AirDrop is not documented, so the Silicon checklist
/// tests it on iOS 17, 18 and 26 before the setup depends on it alone.
@MainActor
enum ProfileSending {
    /// Opens the AirDrop window with the file. Returns false when AirDrop is not available,
    /// so the caller can show the QR code and the link instead.
    @discardableResult
    static func sendWithAirDrop(_ fileURL: URL) -> Bool {
        guard let service = NSSharingService(named: .sendViaAirDrop),
              service.canPerform(withItems: [fileURL]) else { return false }
        service.perform(withItems: [fileURL])
        return true
    }
}
