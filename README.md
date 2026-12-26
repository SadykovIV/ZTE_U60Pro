# ZTE U60Pro Manager

**English** · [Русский](README.ru.md) &nbsp; · &nbsp; [Downloads](#downloads) · [Compatibility](#supported-zte-u60-pro--mu5250-firmware) · [Quick start](#quick-start) · [Screenshots](#screenshots) · [Acknowledgements](#acknowledgements)

Manage your **ZTE U60 Pro (MU5250)** from macOS, Windows or a browser. Check your firmware, set up a separate network with VPN, configure IPv4 TTL, view eSIM profiles and back up your modem.

**[Stable 1.36](https://github.com/SadykovIV/ZTE_U60Pro/releases/tag/v1.36)** · [Build from source](docs/BUILD.md) · [Changes](CHANGELOG.md) · [All releases](https://github.com/SadykovIV/ZTE_U60Pro/releases)

**Setup wizard 1.36** · Click **Connect**. Manager checks SSH, USB ADB and the ZTE panel. If you connect the cable later, click **Check USB again** on the components page.

**After a reset**, old components may still be on the modem. To start over, enable cleanup on the review page and click **Clean and install**. Manager saves and verifies a local component backup first. Leave cleanup off for a new modem.

[Setup guide with screenshots](docs/SETUP.md) · [Illustrated PDF in Russian](docs/setup/Setup-1.36-ru.pdf)

![Connect in ZTE U60Pro Manager 1.36 on macOS](docs/images/1.36/macos-setup-start-en.png)

## Downloads

Choose the ZIP for your computer. It includes the wizard, agent, dashboard and VPN components. The separate agent archive is for manual updates.

| Platform | Stable 1.36 |
| --- | --- |
| macOS 13+ · Apple Silicon | [ZIP · build 88](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.36/ZTE-U60Pro-Manager-1.36-macOS-arm64.zip) |
| Windows x64 · portable | [ZIP · 1.36.0.0](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.36/ZTE-U60Pro-Manager-1.36-Windows-x64-portable.zip) |
| Agent and dashboard · Linux ARM64 | [2.14.0](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.36/ZTE-Agent-2.14.0-aarch64-linux-musl.tar.gz) |
| Setup guide | [PDF in Russian](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.36/Setup-1.36-ru.pdf) |
| SHA-256 | [SHA256SUMS](https://github.com/SadykovIV/ZTE_U60Pro/releases/download/v1.36/SHA256SUMS) |

Verify the SHA-256 checksum first. The macOS app is ad hoc signed without Apple notarization. The unsigned Windows package includes .NET 10. USB ADB on Windows may require a driver.

## Quick start

1. Extract the ZIP and open **ZTE U60Pro Manager**. On Windows, keep the `Resources` directory next to the EXE.
2. Join the modem’s main Wi-Fi. For first setup, connect a USB data cable as well. Click **Connect** and follow the [setup wizard](docs/SETUP.md).
3. Open **About modem → Capabilities → Check capabilities**. Click **Check SIM and eSIM** to identify both cards and check for profile download support. Back up the modem before changing settings.
4. For browser access, update **the agent and dashboard together**. Set your own password. Open the dashboard at `http://192.168.0.1:8080` by default, then choose **System → Capabilities**. Keep the dashboard and API (port 9090) on a trusted local network.

### Use VPN over USB

![VPN preset and USB network selection](docs/images/1.34/web-vpn-en.png)

*Dashboard 2.14.0 and controller 1.10.0 with demo data.*

1. In Manager, update the **agent and dashboard** to 2.14.0. Then open **VPN** and install or update the VPN components. Confirm that the controller reports **1.10.0**.
2. Join the modem’s **main Wi-Fi**. In the dashboard open **Network → VPN**, apply a [preset](docs/VPN-PRESETS.md) and wait for the connection.
3. Turn on **Network over USB cable** and confirm the switch to the guest network. Set the computer’s USB adapter to obtain its address via DHCP. Reconnect the cable if the link stays down. The guest network blocks management access over USB. To switch back, open the dashboard on the main Wi-Fi and turn the option off.

If you only see one feature, check the controller version. Version 1.8.1 supports USB selection and 1.9.0 supports presets. Updating the agent alone leaves the existing controller in place.

## Supported ZTE U60 Pro / MU5250 firmware

The confirmed model is **ZTE U60 Pro (MU5250)**. The rows below cover firmware variants of this router. Match both version strings in the device information. Two devices labeled B29 can have different components.

| Family | Software version | Modem firmware | Verified scope |
| --- | --- | --- | --- |
| **CN B31** | `CN_ZTE_MU5250V1.0.0B31` | `BD_CNMU5250V1.0.0B31` | On one device, 1.35.1 verified SSH and both SIM slots. The 1.34 checks covered updates, a VPN preset, USB switching in both directions, DHCP, DNS and HTTPS over USB. eUICC reads and outbound TTL were tested with 1.32.1. |
| **FLY B11 / B27** | `FLY_CN_MU5250V1.0.0B11` | `BD_FLYMODEMMU5250V1.0.0B27` | Earlier hardware run confirmed setup and agent installation. Adapters tested offline. |
| **FLY B13 / B28** | `FLY_CN_MU5250V1.0.0B13` | `BD_FLYMODEMMU5250V1.0.0B28` | VPN adapter tested against captured firmware components. |
| **FLY B14 / B29** | `FLY_CN_MU5250V1.0.0B14` | `BD_FLYMODEMMU5250V1.0.0B29` | VPN, IPv4 TTL and display translation checked against firmware files. |
| **XCBZ HK B04** | `XCBZ_HK_MU5250V1.0.0B04` | `BD_XCBZHKMU5250V1.0.0B04` | Reports confirm the agent and Launcher. Offline VPN tests only. IMEI writes remain unverified on hardware. |
| **STD PL B02** | `STD_PL_MU5250V1.0.0B02` | `BD_STDPLMU5250V1.0.0B02` | Limited to preparation and diagnostics. VPN unavailable. |

On other firmware, start with the read-only SSH check. Manager checks the requirements again before applying each change. [Compatibility by feature](docs/FIRMWARE-COMPATIBILITY.md) · [B31 test results in Russian](docs/MODEM-CAPABILITIES.ru.md).

The desktop checks 17 features on macOS and 16 on Windows. The extra macOS check covers full image restoration. The agent checks 10 readings and installed components. The capabilities view summarizes the card check. Open **eSIM** to view and manage profiles.

## Modem requirements

- **Power and access.** Use stable power and keep space free in `/data`. Desktop operations use SSH. The web dashboard requires the permanent agent. Update Launcher separately for the modem display.
- **SIM and eSIM.** Manager recognizes an ordinary SIM, a removable eUICC (slot 1) and a compatible replacement internal eUICC (slot 2). Custom profiles cannot be provisioned on the stock ZTE chip. If two eUICCs are present, choose one explicitly. Select that SIM for mobile service in the modem settings before enabling a profile. [Card configurations](docs/UNIFIED-SIM.md).
- **VPN and USB.** VPN needs the guest Wi-Fi interfaces. Disable Mesh and conflicting proxies. VPN and TTL require software packet processing. Presets use Mihomo. IKEv2 routes private networks and DNS through the VPN. Public IPv4 uses LTE.
- **Backups.** Modem changes can cause data loss or damage. Windows supports eMMC image creation and verification. Restoring an image requires macOS and a separate recovery environment, which is not included. Live snapshots are non-atomic and exclude RPMB and OTP.

**Verification** · [Setup 1.36](docs/RELEASE-1.36.md) · [B31 modem and Windows 11](docs/RELEASE-1.35.1.md) · [VPN and USB networking](docs/RELEASE-1.34.md). Check diagnostic archives for personal data before sharing.

## Screenshots

<details>
<summary>Earlier versions for macOS, Windows and the browser</summary>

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

</details>

## Documentation and source

[macOS · SwiftUI](MacIMEI/) · [Windows · Avalonia](Windows_x64/) · [Agent · Rust / React](ModemAgent/) · [Build](docs/BUILD.md) · [Discovery contract](docs/DEVICE-DISCOVERY-CONTRACT.md) · [Changelog](CHANGELOG.md)

Project code uses the [MIT license](LICENSE). Dependencies have their own terms, including GPLv3 for Mihomo, AGPLv3 for lpac and LGPLv2.1 for libeuicc. [License scope](LICENSE-SCOPE.md) · [Third-party notices](THIRD_PARTY_NOTICES.md).

## Acknowledgements

Thank you to **Jesther Silvestre** for [open-u60-pro](https://github.com/jesther-ai/open-u60-pro) and the original MU5250 research, **David Klasens** for [MU5250-OpenUI](https://github.com/dklasens/MU5250-OpenUI), the basis for the agent and dashboard, and **MlgmXyysd** for [openadb_MU5250](https://github.com/MlgmXyysd/openadb_MU5250) as an ADB reference. Manager implements its own USB checks. No openadb_MU5250 code or binaries are included.

We also thank the maintainers of the components and tools behind Manager.

| Area | Projects |
| --- | --- |
| Device access | [Android Debug Bridge](https://developer.android.com/tools/adb), [OpenSSH](https://www.openssh.com/), [Win32-OpenSSH](https://github.com/PowerShell/Win32-OpenSSH), [Dropbear](https://github.com/mkj/dropbear), [LibTomCrypt](https://github.com/libtom/libtomcrypt), [LibTomMath](https://github.com/libtom/libtommath), [OpenDoas](https://github.com/Duncaen/OpenDoas) |
| VPN and eSIM | [MetaCubeX/Mihomo](https://github.com/MetaCubeX/mihomo), [lpac and libeuicc](https://github.com/estkme-group/lpac), [jsQR](https://github.com/cozmo/jsQR), [ZXing.Net](https://github.com/micjahn/ZXing.Net) |
| Modem services | [OpenWrt](https://openwrt.org/) · uhttpd, netifd, UCI, ubus, opkg, uclient, usign, libubox, ca-bundle · [BusyBox](https://busybox.net/), [Mbed TLS](https://github.com/Mbed-TLS/mbedtls), [musl](https://musl.libc.org/), [GCC](https://gcc.gnu.org/), [ncurses](https://invisible-island.net/ncurses/) |
| Diagnostics | [htop](https://github.com/htop-dev/htop), [mtr](https://github.com/traviscross/mtr), [iPerf3](https://github.com/esnet/iperf), [tcpdump and libpcap](https://www.tcpdump.org/), [xterm.js and addon-fit](https://github.com/xtermjs/xterm.js) |
| Desktop apps | [Swift](https://www.swift.org/), [.NET](https://github.com/dotnet/runtime), [Avalonia](https://github.com/AvaloniaUI/Avalonia), [SSH.NET](https://github.com/sshnet/SSH.NET), [SkiaSharp](https://github.com/mono/SkiaSharp), [HarfBuzz](https://github.com/harfbuzz/harfbuzz), [Bouncy Castle](https://github.com/bcgit/bc-csharp) |
| Agent and dashboard | [Rust](https://www.rust-lang.org/), [React, React DOM, Scheduler](https://github.com/facebook/react), [TypeScript](https://github.com/microsoft/TypeScript), [Vite](https://vite.dev/), [Tailwind CSS](https://tailwindcss.com/), [Roboto](https://github.com/googlefonts/roboto) |
| Build and guides | [Python](https://www.python.org/), [PowerShell](https://github.com/PowerShell/PowerShell), [Node.js](https://nodejs.org/), [ReportLab](https://www.reportlab.com/), [pypdf](https://github.com/py-pdf/pypdf), [Onest](https://fonts.google.com/specimen/Onest), [Poppler](https://poppler.freedesktop.org/) |

[All locked Cargo, npm and NuGet packages](docs/PACKAGES.md) · [Rust licenses](licenses/Rust-dependencies.txt) · [eSIM sources](third_party/ESIM-SOURCES.md) · [Third-party notices](THIRD_PARTY_NOTICES.md)

<details>
<summary>ZTE projects, version references and additional sources</summary>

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
