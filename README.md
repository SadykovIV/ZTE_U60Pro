# ZTE U60Pro Manager — desktop apps and modem agent

**English** · [Русский](README.ru.md)

ZTE U60Pro Manager is a local management app for the **ZTE U60 Pro (MU5250)** mobile router. It runs on Apple Silicon Macs with macOS 13 or later and on Windows x64. Over SSH you can configure VPN Wi-Fi, change IPv4 TTL, select a SIM, manage profiles on compatible eSIM cards, back up the modem and collect diagnostics. The on-device agent lets you check network status and switch VPN profiles from a browser.

**[Download ZTE U60Pro Manager 1.32 and Agent 2.12.0](https://github.com/SadykovIV/ZTE_U60Pro/releases/tag/v1.32)** · [Quick start](#quick-start) · [Changes in 1.32](docs/RELEASE-1.32.md)

**New in 1.32.** If the connection drops before NV writing starts, you can cancel the IMEI operation and keep the journal and backup. If writing has already started, reconnect the same modem and resume the operation.

## Supported ZTE U60 Pro / MU5250 firmware

| Family | Software version | Modem firmware | Support and verification |
| --- | --- | --- | --- |
| CN B31 | `CN_ZTE_MU5250V1.0.0B31` | `BD_CNMU5250V1.0.0B31` | VPN, Wi-Fi, TTL, display and agent tested on a modem in earlier releases. |
| FLY B11 / B27 | `FLY_CN_MU5250V1.0.0B11` | `BD_FLYMODEMMU5250V1.0.0B27` | Preparation and agent confirmed on hardware. VPN adapter tested against measured components. |
| FLY B13 / B28 | `FLY_CN_MU5250V1.0.0B13` | `BD_FLYMODEMMU5250V1.0.0B28` | VPN adapter tested against captured firmware components. |
| FLY B14 / B29 | `FLY_CN_MU5250V1.0.0B14` | `BD_FLYMODEMMU5250V1.0.0B29` | VPN, IPv4 TTL and display translation for the measured component set. Verified against captures. |
| XCBZ HK B04 | `XCBZ_HK_MU5250V1.0.0B04` | `BD_XCBZHKMU5250V1.0.0B04` | Reports confirm agent and launcher. VPN adapter tested against captured components. The additional EFS file modes in 1.32 were tested on synthetic data. IMEI writes on this firmware still need a hardware test. |
| STD PL B02 | `STD_PL_MU5250V1.0.0B02` | `BD_STDPLMU5250V1.0.0B02` | Limited support for preparation and diagnostics. VPN unavailable. |

Installation checks the components on each modem. Chinese and European units with the same B29 label can have different components. [Compatibility by operation](docs/FIRMWARE-COMPATIBILITY.md).

## SIM and eUICC

- The existing eSIM menu manages a confirmed removable eUICC in slot 1 or a real
  eUICC SIM card soldered in place of the original internal Chinese eSIM in slot 2.
- Fresh card detection and explicit targets bind operations to the chosen card.
  The physical SIM slot remains usable; the app does not remap slots or change
  the selected network SIM automatically. Two eUICCs require a user selection.
- The original ZTE card retains stock modem operation; custom profile provisioning
  on that chip remains unsupported. No dual-active mobile connection is claimed.
- On the measured B31 UI/SDK, Launcher shows the registered operator name instead
  of a stored Chinese label. Update the agent first, then the eSIM screen page.

The [1.29 B31 hardware run](docs/UNIFIED-SIM-LIVE-20261101.md) verified installation,
three replacement-eUICC profiles, physical YOTA SIM HTTPS, operator names and
startup after reboot. Internal LTE/5G registration returned after reboot; HTTP
redirected to `unblock.t2.ru`, while HTTPS remained unverified. Profile mutations,
other firmware families and native Windows were not hardware-tested. See the
release `VERIFICATION.json` for the exact scope and remaining limits.

## Inherited changes in 1.27.2

- Separate adapters for the captured FLY B27/B11 components: VPN/IPA, TTL,
  ADB, screen localization, Launcher and physical-eUICC radio operations.
- The existing firmware export includes installation runtime dependencies and
  preserves startup permissions. An offline tool verifies and compares captures.
- The web agent can rename eSIM profiles on the card, including Unicode names.

The supplied B27 logs confirm successful preparation and agent installation in
1.27.1. The new adapters are validated offline; an on-device B27 installation,
traffic and screen trial is still required. [Release details](docs/RELEASE-1.27.2.md).

## Changes introduced in 1.27

- Preparation and bundled-agent installation share automatic replacement of the
  agent, SSH and dashboard. There are no separate clean/forced-install checkboxes;
  a configured SSH connection is reused without USB bootstrap.
- Previous executables and interrupted journals are retained before replacement.
  Unknown old scripts are never executed. VPN profiles, keys and optional-component
  settings are preserved.
- Retry checks the recorded stage. A dashboard failure does not reinstall an
  already-confirmed core deployment.
- Firmware requirements are detected per operation. Known B04 devices without
  `modem.b16` gain measured IMEI and physical-eUICC switching paths. Unsupported
  components can be captured with the existing firmware-adaptation export.

[Changes and verification scope](docs/RELEASE-1.27.md) ·
[Function/firmware compatibility](docs/FIRMWARE-COMPATIBILITY.md).

## Features introduced in 1.26

- IKEv2 with the modem's native strongSwan, EAP-MSCHAPv2 and server CA verification.
  Private IPv4 networks and profile DNS use VPN; public IPv4 uses LTE.
  Credentials are entered in the agent or desktop app, with manual phone push confirmation.
- VPN Wi-Fi now controls the selected connection. Repeated enable preserves the
  running connection; guest AP recovery restores an enabled interface after readiness checks.
- The modem screen has one compact status/switch row and a vertically scrolling
  profile list. Unsupported emoji use readable text. Subscription refresh stays
  in the agent and desktop clients.
- Preparation accepts validated known startup scripts with ordinary protected
  file permissions, and distinguishes recovery blockers and missing installer state.
  Unknown startup formats and unverified interrupted operations remain blocked.
- The web dashboard shows the reported ZTE firmware separately from the Linux kernel.

[Full changes and verification limits](docs/RELEASE-1.26.md) · [IKEv2 setup](docs/IKEV2.md).

Live VPN checks used **CN_ZTE_MU5250V1.0.0B31 / BD_CNMU5250V1.0.0B31**.
B28/B04 hardware, native Windows execution and fresh preparation on the reported
friend devices remain unverified. The supplied logs establish preparation failures,
not general firmware incompatibility.
[Operation requirements](docs/OPERATION-DEPENDENCIES.md) ·
[Collect firmware adaptation data](docs/FIRMWARE-ADAPTATION-DATA.md).

## Earlier preparation improvements

- Faster SSH control: two short requests on connection; agent, VPN, screen, and
  other components are checked on demand.
- Preparation uses observed device capabilities, with fixes for legacy ADB
  responses and long commands. Each operation checks the components it needs.
- Recovery of VPN and extra screen-page services after a reset, better VPN error
  handling on the modem screen, and specific screen-localization failures.
  Independent actions are not blocked by unrelated preparation or IMEI journals.
- Ordinary SIM and physical eUICC classification uses a verified card read;
  an error alone does not identify an ordinary SIM. Card checks stay on the
  dedicated eSIM page. The original ZTE eSIM is not supported; profile management requires a confirmed eUICC in one of the two supported positions.
- Diagnostics is grouped under Preparation; firmware requirements are detected
  automatically for each operation.

## Overview

The project includes two desktop applications and a standalone modem agent:

| Component | Platform | Purpose |
| --- | --- | --- |
| **ZTE U60Pro Manager** | Apple Silicon Mac, macOS 13+ | Modem preparation, component installation and updates, IMEI, TTL, backups, eSIM, and diagnostics |
| **ZTE U60Pro Manager Windows** | Windows x64 | Self-contained portable package: prepare SSH through ADB, manage the modem over SSH, Launcher, VPN, applications, Terminal, IMEI, eSIM, and backups |
| **ZTE Agent** | Linux ARM64 on the modem | RU/EN web dashboard, modem and network status, VPN profile selection and import, and selected-slot eUICC management; downloading a profile requires the modem's internet connection |

Select multiple VPN profiles to delete them together. Removing a subscription also removes every profile it owns. Update the modem’s VPN components to controller 1.7.0 to use these actions.

### Historical tested system before the internal-eUICC modification

| Item | Verified value |
| --- | --- |
| Modem | **ZTE U60 Pro / MU5250** |
| Firmware | **CN_ZTE_MU5250V1.0.0B31** |
| Inner firmware | **BD_CNMU5250V1.0.0B31** |
| Modem platform | Linux ARM64 |
| Physical eUICC | Removable **9eSIM V0** in physical slot 1 was tested previously; replacement slot-2 eUICC reads were verified separately in local 1.28 (see dated report) |

On this B31 device, the **1.25** audit verified component updates, dashboard
access, applying/restoring TTL settings, VPN enable/disable, Launcher page order
and screen localization. AWG 2/3.1 carried HTTPS through the core's local SOCKS
listener; subscriptions refreshed without changing the active selection. IMEI
read/backup and configuration, radio-partition and `/data` copies passed their
checks. All 15 desktop read/status operations passed; two outgoing packets had
TTL 64. After a normal reboot, SSH reconnect and ADB disable were checked.
After fixing VPN startup, two further reboots preserved enabled and disabled
Wi-Fi states, the selected profile, core/network readiness, current-boot IPA
state, firewall rules and HTTPS through the local proxy.
The final catalogue, including AWG 2/3.1 and three subscriptions, was kept on
the modem with the user's selected active profile. The Launcher model accepted
all 72 profiles. On **14 October 2026**, the owner confirmed internet access from
a phone on Wi-Fi with VPN with mobile data disabled, AWG/subscription profiles
on the modem screen, and the absence of the previous agent VPN error.

These results do not verify throughput, every imported profile, incoming TTL,
fresh factory-reset preparation, IMEI writes, full-image restore or eUICC writes
in this audit. B28/B04 hardware and native Windows execution remain untested.
Diagnostic archives prioritize main journals; large historical exports can be
partial, with the omissions listed in the archive.
[Full verification scope](docs/RELEASE-1.25.md#what-was-checked).

**[Unified SIM/eUICC guide](docs/UNIFIED-SIM.md)** ·
[Historical standard releases](https://github.com/SadykovIV/ZTE_U60Pro/releases) ·
[Application guide](docs/APPLICATION.md) · [Agent guide](docs/AGENT.md) ·
[Build from source](docs/BUILD.md)

The interface supports Russian and English. The application was developed with
support from [uFactor](https://usergate.com/ufactor), the expert division of
[UserGate](https://usergate.com).

## Screenshots

### Diagnostics

In the current interface, **Modem preparation → Diagnostics** is a single page
for device checks, firmware research, and export. Connection methods are grouped
in a compact disclosure section on the **Connection** tab. The activity log stays
under Administration, and diagnostic utilities stay under Applications.

The following screenshots show the earlier **macOS build 42 / Windows 1.24.4.1**
candidate:

| macOS · 1.24.4 build 42 | Windows UI · 1.24.4.1 |
| --- | --- |
| ![Connection methods on macOS](docs/images/1.24.4-build42/macos-connection-methods-en.png) | ![Connection methods in the Windows UI](docs/images/1.24.4-build42/windows-connection-methods-en.png) |
| ![Unified diagnostics on macOS](docs/images/1.24.4-build42/macos-diagnostics-en.png) | ![Unified diagnostics in the Windows UI](docs/images/1.24.4-build42/windows-diagnostics-en.png) |

These images were rendered by the application with separate synthetic data. The
Windows UI was tested on macOS; these screenshots do not demonstrate execution
on Windows. [RU/EN screenshots and their sources](docs/images/README.md#подключение-и-единая-диагностика-1244-build-42).
Screenshots of the earlier **build 41**, with three diagnostic groups, are
[preserved as history](docs/images/README.md#диагностика-1244).

The eSIM, Launcher, and connection images below are retained from 1.23.2.

### eSIM

Install a profile from a QR code or LPA string, or use separate **SM-DP+ Address**
and **Activation code** fields. View profiles and select the active one. This
uses a confirmed **eUICC in physical slot 1 or the internal eSIM position**.
The images show the historical removable-card interface; they are not proof of
testing the modified hardware. The original ZTE eSIM remains unsupported.

| macOS | Windows UI |
| --- | --- |
| ![eSIM on macOS](docs/images/macos-esim-en.png) | ![eSIM in the Windows UI](docs/images/windows-esim-en.png) |

### Modem screen pages

Use checkboxes to select Information, VPN, and eSIM pages; use the arrows to
change their order.

| macOS | Windows UI |
| --- | --- |
| ![Launcher on macOS](docs/images/macos-launcher-en.png) | ![Launcher in the Windows UI](docs/images/windows-launcher-en.png) |

<details>
<summary>Connection and modem preparation</summary>

| macOS | Windows UI |
| --- | --- |
| ![Connection on macOS](docs/images/macos-connection-en.png) | ![Connection in the Windows UI](docs/images/windows-connection-en.png) |

</details>

These are real application screens with demonstration data. The Windows UI was
rendered through Avalonia on macOS; this is not a Windows runtime test.
[All RU/EN screenshots and provenance](docs/images/README.md).

## Modem requirements

### Sources and acknowledgments — read before installation

Development draws on the following ZTE projects and materials. Linking to a
source does not imply that its authors endorse this build.

1. **[jesther-ai/open-u60-pro](https://github.com/jesther-ai/open-u60-pro)** — original U60 Pro research, APIs, device access, and agent foundation. Author: **Jesther Silvestre**. Backup key discussion: **[issue #8](https://github.com/jesther-ai/open-u60-pro/issues/8)**.
2. **[dklasens/MU5250-OpenUI](https://github.com/dklasens/MU5250-OpenUI)** — foundation for the Rust agent, web dashboard, safe process execution, and device preparation. Author: **David Klasens**. Based on **[v2.4](https://github.com/dklasens/MU5250-OpenUI/releases/tag/v2.4)**, commit `fabaf8b53678dc50e3c3fa2fa3de8b51061967cc`; the ADB preparation protocol was cross-checked against **[zunlock.py](https://github.com/dklasens/MU5250-OpenUI/blob/v2.4/scripts/zunlock.py)**. MIT notices are retained.
3. **[4PDA: ZTE U60 Pro MU5250 5G](https://4pda.to/forum/index.php?showtopic=1108605)** — modem discussion thread. A specific SSClash installation procedure from this thread has not been verified; our installer is not presented as a copy of a forum solution.
4. **[OpenWrt 23.05.4](https://downloads.openwrt.org/releases/23.05.4/)** — Dropbear and uhttpd packages, plus UCI/ubus and network service documentation. [Full dependency, version, and license list](THIRD_PARTY_NOTICES.md).
5. VPN uses **[MetaCubeX/Mihomo v1.19.31](https://github.com/MetaCubeX/mihomo/tree/v1.19.31)**. **[SSClash-Go](https://github.com/zerolabnet/SSClash-Go)** is a separate optional application. It is not currently in the verified catalog, and its executable is not included in the published package.
6. eSIM uses **[estkme-group/lpac v2.3.0](https://github.com/estkme-group/lpac/tree/c2fcf5e4b21c712d54e35a11da2ad9ad134fb821)** with pinned stdio patches. [eSIM component builds](third_party/ESIM-SOURCES.md), [licenses](THIRD_PARTY_NOTICES.md).

The NV550/EFS format, B31 firmware restrictions, Russian screen localization, and
screen page integration were also researched on our own device. A locally
provided tool, “ZTE U60 Pro (MU5250) — Professional Device Manager”, was used as
an API reference. Its author and original source could not be established, so
its code and archive are not distributed here. ZTE firmware, complete stock UI
executables, and device dumps are not published.

### Verified configuration

- **ZTE U60 Pro / MU5250**, firmware **CN_ZTE_MU5250V1.0.0B31**.
- Linux ARM64 on the modem. Additional packages use the OpenWrt **23.05.4** base,
  `aarch64_cortex-a53`; this does not replace the firmware with OpenWrt.
- Access to the modem's local network; its default address is **192.168.0.1**.
- A new SSH installation requires root USB ADB and a password for the new agent.
  Enabling ADB through the stock web interface requires its password. Existing
  working SSH can be reused without installing the agent. Preparation checks
  working SSH, root USB ADB, stock USB debug through the web interface, and the
  backup method, in that order. The known platform key is tested against a fresh
  archive regardless of the firmware name; restore is allowed only after the
  archive and stock USB boot block are validated. **Backup-key suffix** is an
  optional manual override; an incorrect supplied value stops preparation.
  Owner passwords and SSH trust are configured for the owner's device.
- Stable power and free space in `/data`; the installer checks the required space.
- VPN uses the guest interfaces on both Wi-Fi bands. Mesh and conflicting
  third-party proxies must be disabled; TTL/VPN require the software packet path.

Earlier and other MU5250 firmware versions use the same preparation sequence.
Available root USB ADB allows SSH installation to be assessed against the actual
Linux ARM64 environment. IMEI, radio cycling, and screen extension compatibility
are checked separately; successful preparation does not verify those features.

**Modem changes are made at your own risk. Data loss and device damage are
possible.** Full hardware validation of other firmware versions is not complete.
The application offers a firmware-check override with a warning; it resets when
the application closes. NV/EFS structure, backup integrity, and exact screen
extension compatibility checks remain enabled.

## Check the device before installation

After connecting over SSH, use **Modem preparation → Diagnostics → Firmware
adaptation data**. One ZIP contains a fresh device survey and available firmware
files. Detailed checks, missing inputs and failure reasons stay in the archive.
Unknown firmware does not prevent reading; each later write operation checks its
own requirements. Firmware research uses SSH without the permanent agent.

If SSH is not yet available, the separate access preparation flow uses root USB
ADB and an internal device survey before installation. Its selected USB device
and identity checks remain in place; ordinary diagnostics do not bypass them.

Access installation rechecks the current device. With working root USB ADB,
SSH and the agent can be prepared without the stock web API. This
installer supports an observed Linux ARM64 environment with a verified `/data`
layout, Dropbear, and startup through procd/rc.local. Other environments can still
be surveyed but need an appropriate installer. Firmware research belongs to the
desktop application over SSH. The agent provides information and controls for
its web panel and modem pages. Each operation checks its required components;
there is no global diagnostic mode. IMEI, eSIM, Launcher, VPN, and restore
compatibility are checked separately.
[Contract and verification limits](docs/DEVICE-DISCOVERY-CONTRACT.md).

General diagnostic actions share one **Diagnostics** page without additional
tabs. Connection checks and the ADB checkbox are under **Connection → Available
connection methods**. About the modem retains information and memory views. The
activity log remains under Administration alongside access and backups, and the
global log shortcut still opens it. Diagnostic utilities remain under
Applications. eSIM card checks and VPN actions stay on their own pages.

**Logs and journals** exports preparation, connection and operation logs. When
SSH is connected, available modem logs are included. Without SSH, it saves local
logs and the reason modem logs could not be read. **Firmware adaptation data**
collects the technical survey and component files. The persistent Windows journal
starts with 1.24.4; earlier closed sessions cannot be recovered.
[Collection details](docs/FIRMWARE-ADAPTATION-DATA.md).

### USB ADB checkbox

**Enable ADB** reads and changes state through SSH on the measured B31/B28/B04
USB configurations. It changes the ADB function link and the application's exact
ADB autostart entry, with a backup of `rc.local`; unrelated startup lines remain.
Other USB functions are checked before and after the operation. USB connectivity,
including networking, may be interrupted briefly. Without confirmation over SSH,
the modem attempts to restore the original USB and startup state after 60 seconds.
An unknown result blocks another write. **Disable ADB and autostart** is also
available separately. Preparation attempts this step only after SSH is verified.
Unknown state is shown separately from disabled state; other USB layouts need
adaptation before switching is allowed.

## Quick start

1. Use the Manager ZIP for your OS. On Mac, open the included `.app`. On Windows, extract the entire archive and run its Manager EXE, keeping the `Resources` folder alongside it. No separate .NET installation is needed; USB ADB may require a modem driver.
2. Open **Modem preparation → Connection** and connect over SSH. If SSH is not configured, use the separate preparation action: working root USB ADB first; otherwise, stock USB debug through the web interface, followed by the verified backup method. Web methods require the stock web password; the manual backup key is optional. The SSH key is created on the computer, and device binding is checked over USB. Working SSH does not require preparation again. All ordinary application operations use SSH; Web and Agent buttons open a browser. For firmware adaptation, use **Diagnostics → Firmware adaptation data** after connecting. [Methods, commands, and recovery after interruption](docs/ADB-PREPARATION.md).
3. Save a backup before making changes. IMEI operations create their mandatory backup automatically.
4. Install the components you need. Use **VPN** to install its components and manage profiles directly in the application or the agent web dashboard. Install and configure screen pages in **Launcher**. The verified catalog includes htop and experimental opkg; its list is updated separately from GitHub. Terminal opens an SSH session automatically. Installed applications outside the catalog can also be removed.
5. On the existing **eSIM** page, detect and select the intended eUICC, then read its profiles. Card operations retain that target without changing the network SIM. Before enabling a profile, select the corresponding SIM in the stock modem settings. Desktop downloads use the computer's internet; web downloads use the modem's connection. [Details](docs/UNIFIED-SIM.md).
6. Open the agent with the application's button or at `http://192.168.0.1:8080`. The API uses port **9090**. Set the agent password during preparation; the build has no shared agent password.

After a failed setup or factory reset, use the ordinary preparation button and
enter the agent password in the existing preparation fields. The app archives
previous files, replaces the agent and SSH, and installs the current dashboard.
Bundled-agent updates retain validated access settings on the modem; the password
is not downloaded to the computer. If those settings cannot be recovered as data,
enter a new password in preparation. VPN profiles, stock settings, IMEI and SIM/eSIM
data are preserved. Retry the same action after interruption: the recorded result
is checked before the remaining stage is run. Active NV/FOTA writes or another
running installer must finish before replacement.

The Mac application is **ad-hoc signed** and is not notarized by Apple. If macOS
blocks it, use Open or **Privacy & Security → Open Anyway** for the verified file
you downloaded. Do not disable Gatekeeper globally. The Windows EXE is not
certificate-signed; checksums are in `SHA256SUMS`.

## Repository contents

- `MacIMEI/` — SwiftUI sources, modem C helpers, installers, and tests.
- `Windows_x64/` — Avalonia/.NET sources, resources, tests, and Windows build scripts.
- `ModemAgent/` — Rust agent, VPN controller, React dashboard, and launcher extension.
- `Catalog/` — signed catalog of verified applications; `Branding/` — the icon and its creation notes.
- `docs/` — usage and build documentation; `tools/` — dependency preparation, releases, and audits.

The repository contains no personal SSH keys, owner logins, backups, working VPN
profiles, servers, or device-specific configurations. Test values and
`example.com` are synthetic; test profiles are never installed. Standard system
names such as `root` remain where required by the protocol. Authors' names and
original project URLs are retained for attribution.

## Licenses and verification limits

Original code and derivatives of MIT projects use the [MIT license](LICENSE),
with upstream notices retained. Dependencies have their own licenses, including
GPLv3 for Mihomo, AGPLv3 for lpac, and LGPLv2.1 for libeuicc; see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Baseline features were tested on B31. The public build is rebuilt after
sanitization and checked with local tests. Changes to network naming and key or
SSClash acquisition do not constitute new validation on every firmware version.
The diagnostic ZIP helps investigate compatibility, but review it before sharing:
automatic redaction cannot recognize every unknown form of personal data.

Windows has been checked through builds, synthetic tests, and Avalonia UI tests.
Execution on a physical Windows system and modem installation from Windows have
not been verified. Windows can create and verify full eMMC images but cannot
restore them. macOS restore requires a separate recovery environment; no image
of that environment is included in the release. Full snapshots of a running
system are not atomic and do not include RPMB/OTP.
