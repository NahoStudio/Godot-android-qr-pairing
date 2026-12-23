# Android QR Pairing

A Godot editor plugin that pairs Android devices over Wi-Fi using
ADB QR codes.

## Installation

1. Download the zip file from the [repository](../../releases/latest) section and extract it.
2. Copy `addons/android_qr_pairing/` into your Godot project.
3. In Godot, open **Project → Project Settings → Plugins** and enable
   **Android QR Pairing**.
4. Make sure Godot is set up for Android development and that
   **Android SDK Platform-Tools** (including ADB) are installed.
5. In Godot, open **Remote Deploy → Android QR Pairing**
   to display the QR code.
6. On your Android phone:
   - If **Developer options** is hidden, open **Settings → About phone**,
     find **Build number**, and tap it seven times. The exact location may
     vary by device.
   - Connect your phone and computer to the same network. In your
     phone's **Developer options**, turn on **Wireless debugging**.
   - Open **Wireless debugging → Pair device with QR code** and scan the
     QR code shown by the plugin in Godot.

## Godot versions

Tested on Godot 4.1, 4.3, 4.5, 4.7.2, and 4.8. Versions in between should work too, but haven’t been tested.


<img width="2560" height="1370" alt="demo" src="https://github.com/user-attachments/assets/73282dff-404e-4a85-902e-97ec9f79c4e5" />



## License

MIT — see [LICENSE](LICENSE). Copyright (c) 2026 Naho Studio.
A link back to this repository is appreciated but not required.
