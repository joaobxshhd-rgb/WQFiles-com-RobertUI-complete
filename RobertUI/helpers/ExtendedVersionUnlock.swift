import Foundation

/// ExtendedVersionUnlock — camada de desbloqueio de versões estendidas.
///
/// Alinhado com WQFiles 0.9.93 + pedido: cobrir até iOS 27.4 oficial.
/// - iOS 15.0–18.7.x  → kernel / free
/// - iOS 26.0–26.7.3  → free / worse_query
/// - iOS 27.0–27.2.1 + 27.3 beta1 (24C5037i) → worse_query
/// - iOS 27.3 beta2+ até 27.4.* → worse_query PATCHED → AirLift / kexploit (suportado)
///
/// Consultado por ExploitSupportPolicy.isSupported / allowsFreeAccess.
enum ExtendedVersionUnlock {
    static let extendedIOS15Range = "15.0–15.8.x"
    static let extendedIOS16Range = "16.0–16.7.x"
    static let extendedIOS17Range = "17.0–17.7.x"
    static let extendedIOS18Range = "18.0–18.7.12"
    static let extendedIOS26Range = "26.0–26.7.3"
    static let extendedIOS27Range = "27.0–27.4.x (worse_query só até 27.3β1; 27.3β2–27.4 = AirLift)"

    /// Portado de WQFiles WQAccessSafety.h (WQWorseQueryPatchedBuild).
    /// Apple patchou worse_query em iOS 27.3 beta 2 (build 24C5049d).
    /// beta 1 (24C5037i) ainda funciona.
    static func isWorseQueryPatchedBuild(_ build: String) -> Bool {
        let bytes = Array(build.utf8)
        guard !bytes.isEmpty else { return false }
        var i = 0
        var major = 0
        var digits = 0
        while i < bytes.count, bytes[i] >= 48, bytes[i] <= 57 {
            major = major * 10 + Int(bytes[i] - 48)
            digits += 1
            i += 1
        }
        guard digits > 0, i < bytes.count else { return false }
        let train = bytes[i]
        guard train >= 65, train <= 90 else { return false } // A-Z
        i += 1
        var number = 0
        digits = 0
        while i < bytes.count, bytes[i] >= 48, bytes[i] <= 57, digits < 6 {
            number = number * 10 + Int(bytes[i] - 48)
            digits += 1
            i += 1
        }
        guard digits > 0 else { return false }
        if major != 24 { return major > 24 }
        if train != 67 /* 'C' */ { return train > 67 }
        // Na train 24C: patched em tudo exceto betas < 24C5049
        return !(number >= 5000 && number < 5049)
    }

    /// true se worse_query ainda existe e não foi patchado nesta build.
    static func isWorseQuerySupportedOS(major: Int, build: String) -> Bool {
        // worse_query só existe a partir de iOS 26
        guard major >= 26 else { return false }
        return !isWorseQueryPatchedBuild(build)
    }

    /// Retorna true se a versão deve ser liberada pela camada estendida (free / native path).
    static func isUnlocked(major: Int, minor: Int, patch: Int, build: String) -> Bool {
        guard minor >= 0, patch >= 0 else { return false }

        // iOS 15 — WQFiles 0.9.93: hotd0g desde 15.0 (testado 15.8.8)
        if major == 15 { return true }

        // iOS 16 / 17 / 18 — cobertura kernel / free path (igual WQFiles hotd0g range)
        if major == 16 { return minor <= 7 }
        if major == 17 { return minor <= 7 }
        if major == 18 {
            return minor < 7 || (minor == 7 && patch <= 12)
        }

        // iOS 26: até 26.7.3 (WQFiles user report 26.7.3)
        if major == 26 {
            return minor < 7 || (minor == 7 && patch <= 3)
        }

        // iOS 27
        // - worse_query válido: 27.0–27.2.1 + 27.3β1 (24C5037i)
        // - patchado (24C5049d+): ainda liberado até 27.4.* via AirLift/kexploit
        if major == 27 {
            if minor == 0 && patch == 0 {
                let verifiedBuilds: Set<String> = [
                    "24A5355q", "24A5355c",
                    "24A5370h", "24A5380h", "24A5390f"
                ]
                if verifiedBuilds.contains(build) { return true }
            }
            // 27.1, 27.2, 27.2.1
            if minor == 1 || (minor == 2 && patch <= 1) { return true }
            // 27.3 beta 1 (worse_query) OU qualquer 27.3 / 27.4 (AirLift path)
            if minor == 3 || minor == 4 { return true }
            // 27.3β1 explícito já coberto por minor==3
            return false
        }

        return false
    }

    /// true = pode usar path nativo/AirLift nesta versão (não significa worse_query).
    static func supportsThrough274(major: Int, minor: Int) -> Bool {
        if major < 27 { return true }
        if major == 27 { return minor <= 4 }
        return false
    }

    static func displaySummary() -> String {
        return "iOS 15.0–18.7.12 · 26.0–26.7.3 · 27.0–27.4 (worse_query ≤27.3β1; 27.3β2–27.4 = hotd0g)"
    }
}
