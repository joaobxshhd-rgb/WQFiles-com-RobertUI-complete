# RobertUI → WQ Files integration

## Xcode / Theos notes

1. Add all files under `RobertUI/` to the WQFiles target (Swift + `helpers/WQAccessShims.m` + `helpers/KernelExploitShims.m`).
2. Set **Objective-C Bridging Header** to `RobertUI/Bridging-Header.h`.
3. Enable modules / Swift; link `NetworkExtension` if Proxy tab is included.
4. Entry: `main.m` already calls `WQRobertUIRoot.makeRootViewController` when the class is linked. App boots: calculadora → login → game select → patches.
5. AirLift / kexploit / MCM are **stubbed**. Patch apply uses:
   - `ContainerStore.resolveAppContainerPathViaWQ` (`wq_ls_container_paths` + `wq_bundle_id_for_container`)
   - `wq_grant` / `wq_hotdog_token`
   - `PatchTransaction` direct path under the game data container
6. Do not link Robert `AirliftFFI` / kexploit objects unless you intentionally restore that path.
7. Free Fire bundle IDs: `com.dts.freefireth`, `com.dts.freefiremax`.

## License API

- Base: `https://painel.proxysystem.org/catalogo/patches76`
- `POST .../api/mobile/license/check` body `{"key","deviceId"}`
