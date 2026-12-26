# Connect your ZTE U60 Pro and choose components

[Русский](SETUP.ru.md) · [All screenshots](images/README.md) · [Firmware support](../README.md#supported-zte-u60-pro--mu5250-firmware)

The setup wizard is part of **ZTE U60Pro Manager 1.36** for macOS and Windows.

## Connect

Join the modem’s main Wi-Fi. For first setup, also plug in a USB data cable. Windows may require a USB ADB driver. Open the modem preparation page, check the address and click **Connect**. The address `192.168.0.1` is an example. Use your own modem’s address if it differs.

![Connect on macOS](images/1.36/macos-setup-start-en.png)

- **Connected over SSH** means you can start using the modem. Choose **Modem capabilities** to check available features or **Add components** to install extras.
- **What would you like to install?** means the app recognized the original ZTE web service or verified USB access. You can review a plan before anything is installed.
- **Resume setup** appears when a previous installation was interrupted. Reconnect the same modem.
- If the modem does not respond, check the address, main Wi-Fi and cable. When SSH rejects a key, verify the device, port and key files under **Advanced**. Resolve the cause before replacing any keys. If multiple USB devices are found, disconnect the others and try again.

If the wizard finds only the ZTE panel, plug in a data cable and click **Check USB again** on the components page. A successful recheck keeps your selection. With verified USB access only the new dashboard password is required.

If ADB is offline, Manager retries once. Wait for startup, reconnect the cable and try again. If authorization is required, approve the prompt on your modem if one appears. Check host permissions and the Windows USB driver if access is denied. If Manager cannot confirm that ADB was turned off after setup, check its status under **Advanced**.

## First setup

**Back up the modem settings first.** Setup may restore settings from a backup and restart the modem. Keep power, USB and the network connected.

![Full installation on Windows](images/1.36/windows-setup-options-en.png)

1. **Full installation** includes SSH, the agent and dashboard, VPN components, display tiles and a Russian modem interface where supported. Choose **Custom** to select extras individually. Leave all three cleared for base access only.
2. Click **Next** and check the address and list. **Modem password** is the original modem admin password. If verified root USB ADB is available, this field is hidden. Choose and save a **New dashboard password**. For interrupted setup, use the same passwords if prompted.
3. Click **Back** to make changes or **Install** to begin. Each component has its own compatibility checks. If a step fails, the wizard stops. Resolve the reported issue and select only the remaining items or resume the interrupted base setup.
4. When each item reads **Ready**, choose **Open dashboard** or **Done**. The default local dashboard address is `http://192.168.0.1:8080/`.

![Review on Mac](images/1.36/macos-setup-review-en.png)

## After a factory reset

A ZTE factory reset can leave Manager files on the modem. Working SSH opens the existing management view. If the wizard offers setup, leave cleanup off for a new modem or to keep previous settings.

To start over, check **Remove previous Manager components after a reset** on the review page. Verify the address and selection, then click **Clean and install**. Manager saves and verifies a local component backup before removing old VPN profiles, display tiles and their settings. It keeps ZTE data, IMEI, SIM/eSIM profiles, TTL settings, screen localization and SSH accounts. This option does not perform a factory reset.

![Cleanup confirmation on Windows](images/1.36/windows-setup-reset-en.png)

**Back** clears confirmation. For interrupted cleanup, reconnect the same modem, click **Resume setup** and review the plan before confirming again.

## Add VPN to a connected modem

Choose **Add components**, select **VPN components** and click **Next**. Confirm that only VPN is listed, then click **Install**. When it finishes, open **VPN** to choose a profile. Existing access and the dashboard password are preserved. Use the agent tab to update the agent and dashboard together.

![Connected modem on Windows](images/1.36/windows-setup-connected-en.png)

## Check SIM and eSIM

1. Click **Modem capabilities → Check capabilities**. The two SIM rows may show **Check separately**.
2. Click **Check SIM and eSIM**. A temporary helper on the modem reads both slots without switching the active SIM. Each slot has its own result.
3. Check slot 1 for removable eUICC profile access and slot 2 for QR profile download support. Repeat after changing a card.

Full image restore is a Mac feature. It requires a separate RAM recovery environment, a verified image for this device and a dedicated restore check in Backups.

## Verification in 1.36

**macOS build 88.** We checked startup and signing, then tested connection choices, USB rechecks and cleanup confirmation with simulated devices. Testing did not include a physical reset or installation on a factory-fresh modem.

**Earlier hardware check in 1.35.1.** On one CN B31 modem, the wizard connected over SSH. After the card read, 15 of 17 checks met the requirements. The two limitations were an ordinary SIM in slot 1 and normal firmware running instead of a recovery environment. The eUICC in slot 2 reported download support. We did not install a profile or write a disk image.

**Windows 11 ARM with x64 emulation.** We started the EXE from the portable ZIP and verified that its window responded and closed normally. All 534 interface checks passed in Windows with simulated modem responses, including 24 combinations of setup routes and components. Physical USB ADB access on Windows and first installation on a factory-state modem remain untested.

Screenshots show SwiftUI on macOS and Avalonia on Windows with simulated device data. Support depends on the modem hardware and firmware.
