import Foundation

enum ExploitSupportPolicy {
    // Ranges aligned with WQFiles 0.9.93 + 3105 free path
    // WQFiles 0.9.93: 15–18 via hotd0g | 26–27.3β1 via worse_query | 27.3β2+ patched → hotd0g
    static let verifiedIOS15Range = "15.0–15.8.x"
    static let verifiedIOS16Range = "16.0–16.7.x"
    static let verifiedIOS17Range = "17.0–17.7.x"
    static let verifiedIOS18Range = "18.0–18.7.12"
    static let verifiedIOS26Range = "26.0–26.7.3"
    static let verifiedIOS27Range = "27.0–27.4.x — worse_query só até 27.3β1 (24C5037i); 27.3β2–27.4 = AirLift/kexploit"


    // Eligibility for the new backend is separate from permission to a game's
    // files. The selected game's temporary-file probe must still succeed.
    //
    // Alinhado com WQFiles: worse_query só é preferido quando a OS ainda
    // tem o backend (iOS 26+ e build NÃO patchada). Em 27.3 beta2+ (24C5049d+)
    // Apple removeu, então cai para AirLift / kexploit.
    static func prefersWorseQuery(major: Int, minor: Int, patch: Int, build: String) -> Bool {
        guard minor >= 0, patch >= 0 else { return false }
        // worse_query não existe antes de iOS 26
        guard major >= 26 else { return false }
        // Apple patchou em 27.3 beta 2 — nunca preferir nele
        if ExtendedVersionUnlock.isWorseQueryPatchedBuild(build) { return false }

        if major == 26 {
            // Em 26.x o projeto original usava bad_query free path;
            // só prefere worse_query se o caller explicitamente quiser (App Group).
            // Por padrão deixa false para manter free path.
            return false
        }
        if major == 27 {
            if minor < 2 { return true }
            if minor == 2 { return patch <= 1 }
            return isIOS273Beta1(major: major, minor: minor, patch: patch, build: build)
        }
        return false
    }

    static func isIOS273Beta1(major: Int, minor: Int, patch: Int, build: String) -> Bool {
        major == 27 && minor == 3 && patch == 0 && build == "24C5037i"
            && !ExtendedVersionUnlock.isWorseQueryPatchedBuild(build)
    }

    /// Espelho de wq_worse_query_supported_os / wq_worse_query_available do WQFiles.
    static func isWorseQueryAvailable(major: Int, build: String, hasAppGroup: Bool) -> Bool {
        guard ExtendedVersionUnlock.isWorseQuerySupportedOS(major: major, build: build) else {
            return false
        }
        // worse_query precisa de App Group para o token cache
        return hasAppGroup
    }


    static let gameBundleIDs = ["com.dts.freefireth", "com.dts.freefiremax"]

    static func normalizedAccessPath(_ path: String) -> String? {
        guard path.hasPrefix("/"), !path.utf8.contains(0),
              !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        let normalized = path.hasPrefix("/private/var/") ? String(path.dropFirst(8)) : path
        return URL(fileURLWithPath: normalized).standardizedFileURL.path
    }

    static func applicationContainerRoot(for path: String) -> String? {
        guard let normalized = normalizedAccessPath(path) else { return nil }
        let prefix = "/var/mobile/Containers/Data/Application/"
        guard normalized.hasPrefix(prefix) else { return nil }
        let suffix = normalized.dropFirst(prefix.count)
        guard let uuid = suffix.split(separator: "/").first,
              UUID(uuidString: String(uuid)) != nil else { return nil }
        return prefix + String(uuid)
    }

    static func allowsIOS273GameGrant(build: String, bundleID: String?, path: String) -> Bool {
        guard build == "24C5037i", let bundleID, gameBundleIDs.contains(bundleID),
              let normalized = normalizedAccessPath(path),
              let root = applicationContainerRoot(for: normalized) else { return false }
        return root == normalized
    }

    // Merged 3105 + project builds (incl. 24A5355q from 3105 and 24A5355c variant)
    static let verifiedIOS27Builds: [(beta: Int, publicBeta: Int?, build: String)] = [
        (1, nil, "24A5355q"),
        (1, nil, "24A5355c"),
        (2, nil, "24A5370h"),
        (3, 1, "24A5380h"),
        (4, 2, "24A5390f")
    ]

    static func iOS27BetaNumber(for build: String) -> Int? {
        verifiedIOS27Builds.first { $0.build == build }?.beta
    }

    static func iOS27PublicBetaNumber(for build: String) -> Int? {
        verifiedIOS27Builds.first { $0.build == build }?.publicBeta
    }

    /// True when the native kernel exploit path can run without AirLift.
    /// This is the free path (same coverage 3105 uses + extended).
    static func supportsKernelExploit(major: Int, minor: Int, patch: Int) -> Bool {
        guard minor >= 0, patch >= 0 else { return false }

        // WQFiles 0.9.93: hotd0g / free path desde iOS 15.0
        if major == 15 {
            return true
        }
        if major == 16 {
            return minor <= 7
        }
        if major == 17 {
            return minor <= 7
        }
        if major == 18 {
            // 3105: <= 18.7.1  |  extended: <= 18.7.12 (hotd0g)
            return minor < 7 || (minor == 7 && patch <= 12)
        }
        return false
    }

    /// Native support without AirLift (free path). Includes ExtendedVersionUnlock.
    static func isSupported(major: Int, minor: Int, patch: Int, build: String) -> Bool {
        // Prefer worse_query path for high 26/27 — still counts as supported
        if prefersWorseQuery(major: major, minor: minor, patch: patch, build: build) {
            return true
        }
        guard minor >= 0, patch >= 0 else { return false }

        // Explicit extended unlock layer (from 3105 analysis + this project)
        if ExtendedVersionUnlock.isUnlocked(major: major, minor: minor, patch: patch, build: build) {
            return true
        }

        if supportsKernelExploit(major: major, minor: minor, patch: patch) {
            return true
        }

        if major == 26 {
            return minor < 7 || (minor == 7 && patch <= 3)
        }

        // iOS 27: até 27.4 oficial (worse_query ou AirLift conforme build)
        if major == 27 {
            if minor == 0 && patch == 0 {
                return iOS27BetaNumber(for: build) != nil
            }
            // 27.1–27.2.1, 27.3.*, 27.4.*
            if minor >= 1 && minor <= 4 { return true }
            return false
        }

        return false
    }

    /// AirLift só é OBRIGATÓRIO quando a versão está fora do suporte.
    /// Em 27.3β2–27.4 (worse_query patchado) o app continua suportado e
    /// tenta path direto / kernel primeiro — sem travar em "erro de túnel".
    /// AirLift fica opcional (usa se já estiver conectado).
    static func requiresAirLift(major: Int, minor: Int, patch: Int, build: String) -> Bool {
        // Só obriga túnel fora da lista de versões liberadas
        return !isSupported(major: major, minor: minor, patch: patch, build: build)
    }

    /// Free path (sem key paga): iOS 15–18 + 26.x até 26.7.3 (WQFiles 0.9.93).
    /// iOS 27+ com worse_query continua suportado (path pago / extras).
    /// Builds 27.3 beta2+ (patched) nunca são free path de worse_query.
    static func allowsFreeAccess(major: Int, minor: Int, patch: Int, build: String) -> Bool {
        if ExtendedVersionUnlock.isWorseQueryPatchedBuild(build) { return false }
        guard major < 27 else { return false }
        if major == 26 && (minor > 7 || (minor == 7 && patch > 3)) {
            return false
        }
        return isSupported(major: major, minor: minor, patch: patch, build: build)
    }
}

