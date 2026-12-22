# ZTE U60Pro Manager

**English** · [Русский](README.ru.md) &nbsp; · &nbsp; [Downloads](#downloads) · [Compatibility](#supported-zte-u60-pro--mu5250-firmware) · [Quick start](#quick-start) · [Screenshots](#screenshots)

Manage a **ZTE U60 Pro (MU5250)** from macOS, Windows or a browser. Check what your firmware supports, set up a separate Wi-Fi network with VPN, configure IPv4 TTL, read profiles on compatible eUICCs and back up the modem. The web dashboard runs on the router.

**[Stable 1.32](https://github.com/SadykovIV/ZTE_U60Pro/releases/tag/v1.32)** · [Pre-release 1.32.1](https://github.com/SadykovIV/ZTE_U60Pro/releases/tag/v1.32.1) · [Release notes](docs/RELEASE-1.32.1.md) · [All releases](https://github.com/SadykovIV/ZTE_U60Pro/releases)

![VPN profiles, subscriptions and USB network in ZTE U60Pro Manager for macOS](docs/images/1.32.1/macos-vpn-en.png)

*Manager 1.32.1 with demo data. The USB network indicator requires a compatible 1.8.1 controller.*

## Downloads

Download the ZIP for your computer. It includes both the agent and the dashboard. Choose 1.32.1 for the new Capabilities tab.

| Platform | 1.32 · stable | 1.32.1 · pre-release |
| --- | --- | --- |
| macOS 13+ · Apple Silicon | [ZIP · build 82](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.32/ZTE-U60Pro-Manager-1.32-macOS-arm64.zip) | [ZIP · build 83](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.32.1/ZTE-U60Pro-Manager-1.32.1-macOS-arm64.zip) |
| Windows x64 · portable | [ZIP · 1.32.0.0](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.32/ZTE-U60Pro-Manager-1.32-Windows-x64-portable.zip) | [ZIP · 1.32.1.0](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.32.1/ZTE-U60Pro-Manager-1.32.1-Windows-x64-portable.zip) |
| Agent and dashboard for the modem · Linux ARM64 | [2.12.0](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.32/ZTE-Agent-2.12.0-aarch64-linux-musl.tar.gz) | [2.13.0-preview.2](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.32.1/ZTE-Agent-2.13.0-preview.2-aarch64-linux-musl.tar.gz) |

Check the [SHA-256 for 1.32.1](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.32.1/SHA256SUMS) before launch. The macOS app is ad hoc signed and has no Apple notarization. The unsigned Windows package includes .NET 10. USB ADB on Windows may require a driver.

## Supported ZTE U60 Pro / MU5250 firmware

The confirmed model is **ZTE U60 Pro (MU5250)**. The rows below cover firmware variants of this router. Match both version strings in the device information. Two devices labeled B29 can have different components.

| Family | Software version | Modem firmware | Verified scope |
| --- | --- | --- | --- |
| **CN B31** | `CN_ZTE_MU5250V1.0.0B31` | `BD_CNMU5250V1.0.0B31` | One device with 1.32.1. Agent, dashboard, eUICC reads, VPN, outbound TTL rule and local USB connectivity tested. |
| **FLY B11 / B27** | `FLY_CN_MU5250V1.0.0B11` | `BD_FLYMODEMMU5250V1.0.0B27` | Earlier hardware run confirmed setup and agent installation. Adapters tested offline. |
| **FLY B13 / B28** | `FLY_CN_MU5250V1.0.0B13` | `BD_FLYMODEMMU5250V1.0.0B28` | VPN adapter tested against captured firmware components. |
| **FLY B14 / B29** | `FLY_CN_MU5250V1.0.0B14` | `BD_FLYMODEMMU5250V1.0.0B29` | VPN, IPv4 TTL and display translation checked against firmware files. |
| **XCBZ HK B04** | `XCBZ_HK_MU5250V1.0.0B04` | `BD_XCBZHKMU5250V1.0.0B04` | Reports confirm the agent and Launcher. Offline VPN tests only. IMEI writes remain unverified on hardware. |
| **STD PL B02** | `STD_PL_MU5250V1.0.0B02` | `BD_STDPLMU5250V1.0.0B02` | Limited to preparation and diagnostics. VPN unavailable. |

On other firmware, start with the read-only SSH check. Manager checks the requirements again before applying each change. [Compatibility by feature](docs/FIRMWARE-COMPATIBILITY.md) · [B31 test results in Russian](docs/MODEM-CAPABILITIES.ru.md).

## Quick start

1. Extract the ZIP and open **ZTE U60Pro Manager**. On Windows, keep the `Resources` directory next to the EXE.
2. Join the router's local network. In **Modem preparation**, use an existing SSH connection. For first-time setup, attach USB and follow the [access setup guide](docs/ADB-PREPARATION.md). Setup requires root USB ADB. Enabling USB debug through the stock web interface requires its password.
3. In 1.32.1, open **About modem → Capabilities → Check capabilities**. Expand a row to see limitations. Back up the modem before changing settings.
4. For browser access, update **the agent and dashboard together**. Set your own password. Open the dashboard at `http://192.168.0.1:8080` by default, then choose **System → Capabilities**. Keep the dashboard and API (port 9090) on a trusted local network.

## Screenshots

Manager 1.32.1 and Agent 2.13.0-preview.2 with synthetic data. Click any image for a closer look. [Скриншоты на русском](README.ru.md#скриншоты).

| macOS · capability results | Windows · capability results |
| :---: | :---: |
| ![macOS · capability results](docs/images/1.32.1/macos-capabilities-en.png) | ![Windows · capability results](docs/images/1.32.1/windows-capabilities-en.png) |

| macOS · eUICC and profile selection | macOS · IPv4 TTL rules |
| :---: | :---: |
| ![macOS · eUICC and profile selection](docs/images/1.32.1/macos-esim-en.png) | ![macOS · IPv4 TTL rules](docs/images/1.32.1/macos-ttl-en.png) |

| Windows · diagnostics | Dashboard · readings and components |
| :---: | :---: |
| ![Windows · diagnostics](docs/images/1.32.1/windows-diagnostics-en.png) | ![Dashboard · readings and components](docs/images/1.32.1/web-capabilities-en.png) |

The desktop checks 17 features on macOS and 16 on Windows. The extra macOS check covers full image restoration. The agent checks 10 readings and installed components. Use **eSIM** for a separate check of card profiles.

## Modem requirements

- **Power and access.** Use stable power and keep space free in `/data`. Desktop operations use SSH. The web dashboard requires the permanent agent. Update Launcher separately for the modem display.
- **SIM and eSIM.** Manager recognizes an ordinary SIM, a removable eUICC (slot 1) and a compatible replacement internal eUICC (slot 2). Custom profiles cannot be provisioned on the stock ZTE chip. If two eUICCs are present, choose one explicitly. Select that SIM for mobile service in the modem settings before enabling a profile. [Card configurations](docs/UNIFIED-SIM.md).
- **VPN and USB.** VPN uses the guest Wi-Fi interfaces. Disable Mesh and conflicting proxies. VPN and TTL require the software packet path. Manager bundles controller 1.7.0 and preserves an existing verified build of 1.8.1. With 1.8.1 the dashboard can switch USB networks.
- **Backups.** Modem changes can cause data loss or damage. Windows supports eMMC image creation and verification. Restoring an image requires macOS and a separate recovery environment, which is not included. Live snapshots are non-atomic and exclude RPMB and OTP.

**Test scope for 1.32.1.** On B31 the modem received an HTTPS response over VPN and the Mac reached the dashboard over USB. Inbound TTL rule hits, internet access from the Mac over USB and a reboot remain unverified. The Windows build was cross-compiled and checked on macOS with the same readings and Avalonia tests. Native Windows execution remains unverified. Inspect diagnostic archives before sharing because automated redaction can miss personal data.

## Documentation and source

[macOS · SwiftUI](MacIMEI/) · [Windows · Avalonia](Windows_x64/) · [Agent · Rust / React](ModemAgent/) · [Build](docs/BUILD.md) · [Discovery contract](docs/DEVICE-DISCOVERY-CONTRACT.md) · [Changelog](CHANGELOG.md)

Project code uses the [MIT license](LICENSE). Dependencies have their own terms, including GPLv3 for Mihomo, AGPLv3 for lpac and LGPLv2.1 for libeuicc. [License scope](LICENSE-SCOPE.md) · [Third-party notices](THIRD_PARTY_NOTICES.md).

<details>
<summary>Sources and acknowledgments</summary>

Development draws on the following ZTE projects and materials. Linking to a
source does not imply that its authors endorse this build.

1. **[jesther-ai/open-u60-pro](https://github.com/jesther-ai/open-u60-pro)** — original U60 Pro research, APIs, device access, and agent foundation. By **Jesther Silvestre**. Backup key discussion in **[issue #8](https://github.com/jesther-ai/open-u60-pro/issues/8)**.
2. **[dklasens/MU5250-OpenUI](https://github.com/dklasens/MU5250-OpenUI)** — foundation for the Rust agent, web dashboard, safe process execution, and device preparation. By **David Klasens**. Based on **[v2.4](https://github.com/dklasens/MU5250-OpenUI/releases/tag/v2.4)**, commit `fabaf8b53678dc50e3c3fa2fa3de8b51061967cc`. The ADB preparation protocol was cross-checked against **[zunlock.py](https://github.com/dklasens/MU5250-OpenUI/blob/v2.4/scripts/zunlock.py)**. MIT notices are retained.
3. **[4PDA · ZTE U60 Pro MU5250 5G](https://4pda.to/forum/index.php?showtopic=1108605)** — modem discussion thread. A specific SSClash installation procedure from this thread has not been verified. Our installer is not presented as a copy of a forum solution.
4. **[OpenWrt 23.05.4](https://downloads.openwrt.org/releases/23.05.4/)** — Dropbear and uhttpd packages, plus UCI/ubus and network service documentation. [Full dependency, version, and license list](THIRD_PARTY_NOTICES.md).
5. VPN uses **[MetaCubeX/Mihomo v1.19.31](https://github.com/MetaCubeX/mihomo/tree/v1.19.31)**. **[SSClash-Go](https://github.com/zerolabnet/SSClash-Go)** is a separate optional application. It is not currently in the verified catalog, and its executable is not included in the published package.
6. eSIM uses **[estkme-group/lpac v2.3.0](https://github.com/estkme-group/lpac/tree/c2fcf5e4b21c712d54e35a11da2ad9ad134fb821)** with pinned stdio patches. [eSIM component builds](third_party/ESIM-SOURCES.md), [licenses](THIRD_PARTY_NOTICES.md).

The NV550/EFS format, B31 firmware restrictions, Russian screen localization, and
screen page integration were also researched on our own device. A locally
provided tool, “ZTE U60 Pro (MU5250) — Professional Device Manager”, was used as
an API reference. Its author and original source could not be established, so
its code and archive are not distributed here. ZTE firmware, complete stock UI
executables, and device dumps are not published.

</details>
