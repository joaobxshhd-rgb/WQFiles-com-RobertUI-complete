# RobertUI → WQ Files

## Compile sources (required)
- All `RobertUI/**/*.swift`
- `RobertUI/helpers/WQAccessShims.m`
- `RobertUI/helpers/KernelExploitShims.m`
- `RobertUI/helpers/AirLiftFFIShims.m`

## Bridging Header
`RobertUI/Bridging-Header.h`

## AirLift
**Not linked.** Full stub surface so `PatchTransaction.swift` typechecks:
- `AirLiftAFCFileSystem` (info, digestFile, removePath, writeAtomically, …)
- `withExclusiveAirTrafficWrite`, `withFileService`, `withRootAFC`, …
- C: `al_exploit_write_dir`, `al_find_app_container`, `al_string_free`, …

AirLift calls fail at runtime and `DevicePatchService` falls through to **WQ direct path** (`wq_grant` / hotd0g + LaunchServices).

## Entry
`main.m` → `WQRobertUIRoot.makeRootViewController` when linked.

## Bypass Hora
UI + HTTP sync included. PacketTunnel.appex is **not** in this tree — VPN tunnel needs that extension in the Xcode target if you want full bypass network path.
