import Foundation
import Combine

enum AirLiftTransportError: LocalizedError {
    case tunnelUnavailable
    case fileOperation(String)
    case notConnected
    var errorDescription: String? {
        switch self {
        case .tunnelUnavailable: return "AirLift tunnel unavailable"
        case .fileOperation(let s): return s
        case .notConnected: return "AirLift not connected"
        }
    }
}

/// Minimal AFC filesystem surface so AirTraffic code typechecks; all ops throw.
final class AirLiftAFCFileSystem {
    func writeFile(path: String, data: Data) throws {
        throw AirLiftTransportError.tunnelUnavailable
    }
    func readFile(path: String) throws -> Data {
        throw AirLiftTransportError.tunnelUnavailable
    }
    func removeItem(path: String) throws {
        throw AirLiftTransportError.tunnelUnavailable
    }
    func createDirectory(path: String) throws {
        throw AirLiftTransportError.tunnelUnavailable
    }
    func fileExists(path: String) -> Bool { false }
    func isDirectory(path: String) -> Bool { false }
    func listDirectory(path: String) throws -> [String] {
        throw AirLiftTransportError.tunnelUnavailable
    }
}

/// Stub: AirLift tunnel/FFI not linked in WQ IPA.
/// Patch apply uses DevicePatchService → wq_grant / hotd0g only.
final class AirLiftTransport: ObservableObject {
    static let shared = AirLiftTransport()

    enum State: Equatable {
        case idle, detectingVPN, connecting, paired, connected, failed(String)
    }

    @Published var state: State = .idle
    @Published var error: String? = "AirLift not available in this build"
    @Published var rsdPort: UInt16?
    @Published var deviceUUID: String?

    private init() {}

    static func detectVPNInterface() -> (local: String, remote: String)? { nil }

    @discardableResult
    func reconnectSavedPairingIfNeeded() -> Bool {
        state = .idle
        return false
    }

    func disconnect() { state = .idle }
    func isConnected() -> Bool { false }

    @discardableResult
    func ensureConnectionForOperation(attempts: Int) -> Bool {
        _ = attempts
        return false
    }

    @discardableResult
    func connectWithRecovery(pin: String?, attempts: Int) -> Bool {
        _ = pin; _ = attempts
        state = .failed("AirLift not linked")
        return false
    }

    func writeFile(bundleID: String, relativePath: String, data: Data) throws {
        throw AirLiftTransportError.tunnelUnavailable
    }

    func readFile(bundleID: String, relativePath: String) throws -> Data {
        throw AirLiftTransportError.tunnelUnavailable
    }

    func listDirectory(bundleID: String, relativePath: String) throws -> [String] {
        throw AirLiftTransportError.tunnelUnavailable
    }

    func withAppContainer<T>(bundleID: String, _ body: (AirLiftAFCFileSystem) throws -> T) throws -> T {
        _ = bundleID
        throw AirLiftTransportError.tunnelUnavailable
    }

    func withAppDocuments<T>(bundleID: String, _ body: (AirLiftAFCFileSystem) throws -> T) throws -> T {
        _ = bundleID
        throw AirLiftTransportError.tunnelUnavailable
    }

    func withRootAFC<T>(containerPath: String, _ body: (AirLiftAFCFileSystem) throws -> T) throws -> T {
        _ = containerPath
        throw AirLiftTransportError.tunnelUnavailable
    }
}

final class AirLiftPairingStore: ObservableObject {
    static let shared = AirLiftPairingStore()
    @Published var hasPairingFile: Bool = false
    private init() {}
    func clear() {}
    func loadPairingFile() -> Data? { nil }
    func tempFilePath(for data: Data) -> String? { nil }
    func savePairingFile(_ data: Data) {}
}

final class AirLiftPairingController: ObservableObject {
    enum Step: Equatable {
        case idle, scanning, pairing, readyToUse, failed
    }
    static let shared = AirLiftPairingController()
    @Published var statusText: String = "AirLift desativado neste build"
    @Published var isBusy: Bool = false
    @Published var step: Step = .idle
    private init() {}
    func startPairing() { step = .failed; statusText = "AirLift não linkado" }
    func cancel() { step = .idle }
}

final class AirLiftPairingKeepAlive {
    static let shared = AirLiftPairingKeepAlive()
    private init() {}
    func start() {}
    func stop() {}
}

enum AirLiftConnectionCheckGate {
    static func allow() -> Bool { false }
}
