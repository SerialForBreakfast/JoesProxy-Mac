import Foundation
import Combine
import Security

/// Screenshot fixture: no Security calls, even if Unlock is clicked.
final class UITestDeniedCAKeychain: CertificateKeychainAccessing {
    func addCertificate(_ certificate: SecCertificate, label: String) throws {}
    func deleteCertificate(_ certificate: SecCertificate, label: String) throws {}
    func retrieveCertificate(withLabel label: String) throws -> SecCertificate? { nil }
    func retrieveCertificates(withLabel label: String) throws -> [SecCertificate] { [] }
    func saveData(_ data: Data, service: String, account: String) throws {}
    func deleteData(service: String, account: String) throws {}
    func retrieveData(service: String, account: String, interactive: Bool) throws -> Data? {
        throw CertificateAuthorityError.keychainAccessFailed("Simulated Keychain denial")
    }
}

final class UITestCertificateAuthority: CertificateAuthorityProviding {
    private(set) var currentIdentity: RootCertificateIdentity?

    init(currentIdentity: RootCertificateIdentity?) {
        self.currentIdentity = currentIdentity
    }

    func currentRootCertificate() -> RootCertificateIdentity? {
        currentIdentity
    }

    func loadOrCreateRootCertificate() throws -> RootCertificateIdentity {
        if let currentIdentity {
            return currentIdentity
        }

        let createdIdentity = Self.demoIdentity
        currentIdentity = createdIdentity
        return createdIdentity
    }

    func issueLeafCertificate(for host: String) throws -> IssuedLeafCertificate {
        throw CertificateAuthorityError.unsupportedOperation("UI-test certificate authority does not issue leaf certificates.")
    }

    static let demoIdentity = RootCertificateIdentity(
        label: CertificateNaming.productionRootCA,
        subjectSummary: "JoesProxy Root CA",
        // Public synthetic certificate, valid 2026–2031; no usable private signing key.
        certificateData: Data(base64Encoded: "MIIDEzCCAfugAwIBAgIUZ/nWZD6QBH59Cb+DFfpKSR3HFLUwDQYJKoZIhvcNAQELBQAwGTEXMBUGA1UEAwwOSm9lc1Byb3h5IFRlc3QwHhcNMjYwNjEwMTU1NDIxWhcNMzEwNjA5MTU1NDIxWjAZMRcwFQYDVQQDDA5Kb2VzUHJveHkgVGVzdDCCASIwDQYJKoZIhvcNAQEBBQADggEPADCCAQoCggEBAKmljhg6KGVogS38xnnxMRMLg9nb78IcklDC7OKgrAUAa3EBWG130CCXxD1Rr+eoJmqccJnEfXuTe/cmIHYpIPKmS8ly/8xRLRy30dCAqIlFbbduUrC7G6q2IHrzEZp+nI1oqAv3TlOZ5/e6SsjtyoLB3jM/YwrtIVJAXyfoP5bsyH9g69CMXtbICl0BLG7lt9Ufy5HibIlqBvjBIiGqB/KfJX26opoEjmY4eyzWE2wwAKZdoAV2jHX+jB/jQZLDXGSFAw+CJhxaRrVFOvPUIWjCnZYwSbZd2ZPjNcIF9JpG/0PaqsGJFGLNBUnxJOO4uFR+HArhw4y9TMfwDFMHXlUCAwEAAaNTMFEwHQYDVR0OBBYEFLwEHshGlWmyigrn4+1cqQaV7myQMB8GA1UdIwQYMBaAFLwEHshGlWmyigrn4+1cqQaV7myQMA8GA1UdEwEB/wQFMAMBAf8wDQYJKoZIhvcNAQELBQADggEBAHS392tjhl0UxA1bWLqDr1kUqJ6XijD/wQkaKHL7y5gwzLeHM0eWyWeaFWqPLqHnY4/IjGgAYaDutGOcali5YoiNMOeKoWn/wOymYAkDz9gmcp0AYsPt6v3wqdvPOE6jq/mV7xxo+EFo94YeI5cQgADbq/tUdG4zSiL82+D+S7fs3vywOPymMDoJ7yAzbaCSbJg/Vg+Tn5yqlSET6/nVUbxEJw/rQTJ5tMJNhzYIQ/DQ8bCnh012du4AGpaLd17xr6IOM5MXhUJafcVjcbazVHy/p5mCRwmlBE3q+LW7lEYQHrQNGGeXGB6nf8KjEevvWlqP7NfgMAWVQIEqJTSsJDk=")!,
        privateKeyData: Data([0x03, 0x04, 0x05])
    )
}

final class UITestCertificateStore: CertificateStore {
    var identity: RootCertificateIdentity?

    init(identity: RootCertificateIdentity?) {
        self.identity = identity
    }

    func loadRootCertificate(label: String) -> RootCertificateIdentity? {
        guard identity?.label == label else {
            return nil
        }
        return identity
    }

    func saveRootCertificate(_ identity: RootCertificateIdentity) throws {
        self.identity = identity
    }

    func removeRootCertificate(label: String) throws {
        if identity?.label == label {
            identity = nil
        }
    }
}

final class UITestTrustInstaller: TrustInstalling {
    var status: TrustInstallationStatus

    init(status: TrustInstallationStatus) {
        self.status = status
    }

    func installationStatus(for label: String) -> TrustInstallationStatus {
        status
    }

    func install(_ identity: RootCertificateIdentity) throws {
        status = .trustRequired(reason: "Not trusted")
    }

    func removeCertificate(label: String) throws {
        status = .notInstalled
    }
}

@MainActor
final class UITestProxyRuntime: ProxyRuntime {
    private let stateSubject: CurrentValueSubject<ProxyRuntimeState, Never>
    private let configuredPort: UInt16

    init(initialState: ProxyRuntimeState, configuredPort: UInt16) {
        stateSubject = CurrentValueSubject(initialState)
        self.configuredPort = configuredPort
    }

    var currentState: ProxyRuntimeState {
        stateSubject.value
    }

    var statePublisher: AnyPublisher<ProxyRuntimeState, Never> {
        stateSubject.eraseToAnyPublisher()
    }

    func start() async {
        stateSubject.send(.running(port: portForCurrentState))
    }

    func stop() async {
        stateSubject.send(.stopped)
    }

    func sdkEventServerStatus() async -> SDKEventServerStatus {
        .stopped
    }

    private var portForCurrentState: UInt16 {
        switch currentState {
        case .starting(let port), .running(let port):
            return port
        case .stopped, .stopping, .failed:
            return configuredPort
        }
    }
}
