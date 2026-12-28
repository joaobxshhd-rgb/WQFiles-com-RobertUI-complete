import Foundation
import Combine

// MARK: - Errors

enum AirLiftTransportError: LocalizedError {
    case tunnelUnavailable
    case fileOperation(String, String, String)
    case fileServiceOperation(String, String, String)
    case notConnected
    case fileServiceUnavailable(String, String)
    case pairingMissing

    var errorDescription: String? {
        switch self {
        case .tunnelUnavailable: return "AirLift tunnel unavailable (not linked in this WQ build)"
        case .fileOperation(let operation, let path, let reason):
            return "AirLift file operation \(operation) [\(path)]: \(reason)"
        case .fileServiceOperation(let operation, let path, let reason):
            return "AirLift FileService operation \(operation) [\(path)]: \(reason)"
        case .notConnected: return "AirLift not connected"
        case .fileServiceUnavailable(let bid, let reason): return "FileService \(bid): \(reason)"
        case .pairingMissing: return "AirLift pairing file missing"
        }
    }
}

// MARK: - AFC filesystem surface (stub — all ops throw; DevicePatch uses WQ path)

final class AirLiftAFCFileSystem {
    enum EntryKind: Equatable {
        case directory, regularFile, symbolicLink, other
    }

    struct Entry {
        let kind: EntryKind
        let size: UInt64
        let creationTime: Int64
    }

    private let bundleID: String
    private let pathPrefix: String?

    fileprivate init(bundleID: String, pathPrefix: String? = nil) {
        self.bundleID = bundleID
        self.pathPrefix = pathPrefix
    }

    private func unavailable(_ op: String, _ path: String) -> Error {
        AirLiftTransportError.fileOperation(op, path, "AirLift AFC unavailable (stub)")
    }

    func info(path: String) throws -> Entry? {
        throw unavailable("info", path)
    }

    func rootCreationTime() throws -> Int64 {
        throw unavailable("rootCreationTime", "/")
    }

    func digestFile(path: String) throws -> Data? {
        throw unavailable("digestFile", path)
    }

    func copyFileToLocal(path: String, destination: URL) throws -> Data? {
        _ = destination
        throw unavailable("copyFileToLocal", path)
    }

    func makeDirectory(path: String) throws {
        throw unavailable("makeDirectory", path)
    }

    func removePath(path: String) throws {
        throw unavailable("removePath", path)
    }

    func writeAtomically(data: Data, to path: String) throws {
        _ = data
        throw unavailable("writeAtomically", path)
    }

    func writeAtomically(from source: URL, to path: String) throws {
        _ = source
        throw unavailable("writeAtomically", path)
    }

    func readFileIfPresent(path: String) throws -> Data? {
        throw unavailable("readFileIfPresent", path)
    }

    func readFile(path: String) throws -> Data {
        throw unavailable("readFile", path)
    }

    func listDirectory(path: String) throws -> [String] {
        throw unavailable("listDirectory", path)
    }
}

/// Minimal FileService client stub for withFileService call sites.
final class AirLiftFileServiceClient {
    let bundleID: String
    init(bundleID: String) { self.bundleID = bundleID }

    func readFile(path: String) throws -> Data {
        throw AirLiftTransportError.fileServiceUnavailable(bundleID, "stub")
    }

    func readFileIfPresent(path: String) throws -> Data? {
        _ = path
        throw AirLiftTransportError.fileServiceUnavailable(bundleID, "stub")
    }

    func writeFile(path: String, data: Data) throws {
        _ = path; _ = data
        throw AirLiftTransportError.fileServiceUnavailable(bundleID, "stub")
    }
}

// MARK: - Transport stub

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

    static func consumeError(_ ptr: UnsafeMutablePointer<CChar>?, fallback: String) -> String {
        if let ptr {
            let s = String(cString: ptr)
            al_string_free(ptr)
            return s.isEmpty ? fallback : s
        }
        return fallback
    }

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

    func withExclusiveAirTrafficWrite<T>(_ operation: () throws -> T) throws -> T {
        throw AirLiftTransportError.tunnelUnavailable
    }

    func withAppContainer<T>(
        bundleID: String,
        operation: (AirLiftAFCFileSystem) throws -> T
    ) throws -> T {
        _ = bundleID
        throw AirLiftTransportError.tunnelUnavailable
    }

    func withAppDocuments<T>(
        bundleID: String,
        operation: (AirLiftAFCFileSystem) throws -> T
    ) throws -> T {
        _ = bundleID
        throw AirLiftTransportError.tunnelUnavailable
    }

    func withRootAFC<T>(
        containerPath: String? = nil,
        operation: (AirLiftAFCFileSystem) throws -> T
    ) throws -> T {
        _ = containerPath
        throw AirLiftTransportError.tunnelUnavailable
    }

    func withFileService<T>(
        bundleID: String,
        operation: (AirLiftFileServiceClient) throws -> T
    ) throws -> T {
        _ = bundleID
        throw AirLiftTransportError.fileServiceUnavailable(bundleID, "AirLift FFI not linked")
    }

    func writeFile(bundleID: String, relativePath: String, data: Data) throws {
        _ = relativePath; _ = data
        throw AirLiftTransportError.tunnelUnavailable
    }

    func readFile(bundleID: String, relativePath: String) throws -> Data {
        _ = relativePath
        throw AirLiftTransportError.tunnelUnavailable
    }

    func listDirectory(bundleID: String, relativePath: String) throws -> [String] {
        _ = relativePath
        throw AirLiftTransportError.tunnelUnavailable
    }
}

// MARK: - Pairing stubs

final class AirLiftPairingStore: ObservableObject {
    static let shared = AirLiftPairingStore()
    @Published var hasPairingFile: Bool = false
    private init() {}
    func clear() { hasPairingFile = false }
    func loadPairingFile() -> Data? { nil }
    func tempFilePath(for data: Data) -> String? { nil }
    func savePairingFile(_ data: Data) { _ = data }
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
    func startPairing() {
        step = .failed
        statusText = "AirLift não linkado — patches usam path WQ"
    }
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
