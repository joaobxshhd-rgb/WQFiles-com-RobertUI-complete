import Foundation

/// hotd0g sandbox escape (WQFiles / lostfnm) — fallback when worse_query
/// is unavailable (iOS 15–18, no App Group, or iOS 27.3 beta 2+ / 27.4).
enum HotdogAccess {
    /// true when hotd0g should be tried (worse_query not the active path).
    static var shouldUse: Bool {
        if WorseQueryAccess.isRequired { return false }
        return true
    }

    static func supports(_ path: String) -> Bool {
        wq_hotdog_supports(path)
    }

    /// Grant sandbox extension for path. Returns handle >= 0 or nil.
    /// Caller must release with worse_query_release (same as worse_query tokens).
    @discardableResult
    static func grant(path: String) -> Int64? {
        let canonical: String
        if path.hasPrefix("/private/var/") {
            canonical = path
        } else if path.hasPrefix("/var/") {
            canonical = "/private" + path
        } else {
            canonical = path
        }
        guard wq_hotdog_supports(canonical) else { return nil }
        let handle = wq_hotdog_token(canonical)
        if handle >= 0 {
            NSLog("[hotd0g] grant ok path=%@ handle=%lld", canonical, handle)
            return handle
        }
        NSLog("[hotd0g] grant failed path=%@ code=%lld status=%@", canonical, handle, wq_hotdog_status())
        return nil
    }

    static func statusText() -> String {
        wq_hotdog_status()
    }

    static func carrierState() -> WQHotdogCarrierState {
        wq_hotdog_carrier_state()
    }
}
