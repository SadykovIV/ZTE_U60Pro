# Connect your ZTE U60 Pro and choose components

[Русский](SETUP.ru.md) · [All screenshots](images/README.md) · [Firmware support](../README.md#supported-zte-u60-pro--mu5250-firmware)

The setup wizard is part of **ZTE U60Pro Manager 1.35** for macOS and Windows. The 1.33 download has an earlier setup screen.

## Connect

Join the modem’s main Wi-Fi. For first setup, also plug in a USB data cable. Windows may require a USB ADB driver. Open the modem preparation page, check the address and click **Connect**. The address `192.168.0.1` is an example. Use your own modem’s address if it differs.

![Connect on macOS](images/1.35/macos-setup-start-en.png)

- **Connected over SSH** means you can start using the modem. Choose **Modem capabilities** to check available features or **Add components** to install extras.
- **What would you like to install?** means the app recognized the original ZTE web service or verified USB access. You can review a plan before anything is installed.
- **Resume setup** appears when a previous installation was interrupted. Reconnect the same modem.
- If the modem does not respond, check the address, main Wi-Fi and cable. When SSH rejects a key, verify the device, port and key files under **Advanced**. Resolve the cause before replacing any keys. If multiple USB devices are found, disconnect the others and try again.

## First setup

**Back up the modem settings first.** Setup may restore settings from a backup and restart the modem. Keep power, USB and the network connected.

![Full installation on Windows](images/1.35/windows-setup-options-en.png)

1. **Full installation** includes SSH, the agent and dashboard, VPN components, display tiles and a Russian modem interface where supported. Choose **Custom** to select extras individually. Leave all three cleared for base access only.
2. Click **Next** and check the address and list. **Modem password** is the original modem admin password. If verified root USB ADB is available, this field is hidden. Choose and save a **New dashboard password**. For interrupted setup, use the same passwords if prompted.
3. Click **Back** to make changes or **Install** to begin. Each component has its own compatibility checks. If a step fails, the wizard stops. Resolve the reported issue and select only the remaining items or resume the interrupted base setup.
4. When each item reads **Ready**, choose **Open dashboard** or **Done**. The default local dashboard address is `http://192.168.0.1:8080/`.

![Review on Mac](images/1.35/macos-setup-review-en.png)

## Add VPN to a connected modem

Choose **Add components**, select **VPN components** and click **Next**. Confirm that only VPN is listed, then click **Install**. When it finishes, open **VPN** to choose a profile. Existing access and the dashboard password are preserved. Use the agent tab to update the agent and dashboard together.

![Connected modem on Windows](images/1.35/windows-setup-connected-en.png)

## Verification in 1.35

On a Mac running build 86 with a B31 modem, we verified one-click SSH connection, a VPN-only plan, back navigation and read-only capability checks. Fourteen of 17 checks confirmed readiness. Full image restore and two eSIM checks returned insufficient data. No modem components were reinstalled.

First setup, error handling and selection were tested with fixtures. The x64 package was built and its Avalonia interface was tested on macOS. A native Windows run and first installation on a factory-state modem remain unverified.

Screenshots show the SwiftUI and Avalonia interfaces with simulated device data. Hardware support depends on the modem and firmware.
