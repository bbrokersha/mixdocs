<div align="center">

<img src="docs/icon.png" width="128" height="128" alt="Mixdocs icon">

# Mixdocs

**Per-app volume mixer that lives in your macOS menu bar.**

Turn Spotify down while Discord stays loud. Mute a noisy app. Boost a quiet one to 200%.<br>
No virtual audio drivers. No kernel extensions. Just Core Audio.

[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-000000?style=flat-square&logo=apple&logoColor=white)](#requirements)
[![Swift 6](https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org)
[![SwiftUI](https://img.shields.io/badge/UI-SwiftUI-0A84FF?style=flat-square)](https://developer.apple.com/xcode/swiftui/)
[![License: MIT](https://img.shields.io/badge/License-MIT-34C759?style=flat-square)](LICENSE)
[![No drivers](https://img.shields.io/badge/drivers-none-8E8E93?style=flat-square)](#how-it-works)

[Install](#install) · [Features](#features) · [Shortcuts](#shortcuts) · [Build](#build) · [How it works](#how-it-works) · [Themes](#themes)

<br>

<img src="docs/screenshots/glass.svg" width="420" alt="Mixdocs — Glass theme">&nbsp;&nbsp;<img src="docs/screenshots/pixel.svg" width="420" alt="Mixdocs — Pixel theme">

</div>

---

<a id="features"></a>

## ✨ Features

|   |   |
| --- | --- |
| 🎚️ **Per-app volume** | 0–100% for every app that's playing, with an optional **boost up to 200%** (soft limiter keeps it clean). |
| 🔇 **Mute & VU meters** | One-click mute and a live level meter on every row. |
| 🧩 **Smart grouping** | Helper processes are grouped under their app: Chrome, Discord, Spotify, Electron apps, Safari/WebKit. |
| 💾 **Remembers you** | Volume and mute are saved per app (by bundle ID) and restored next time the app plays. |
| 🎧 **Device switching** | Pick the output from the mixer. Taps follow AirPods, speakers or USB headsets with a cross-fade, so there are no clicks or gaps. |
| 🔊 **Master volume** | System volume at the top, or hide it and keep only the apps. |
| ⌨️ **Hotkeys & mouse** | Global, rebindable shortcuts plus an optional mouse-button trigger. |
| 🎨 **Themes** | *Glass* (Liquid Glass, light & dark) and *Pixel* (retro pixel font, segmented meters). |
| 🪶 **Lightweight** | Menu bar only, no Dock icon. Apps at 100% aren't touched at all: zero latency, zero CPU. |
| 🔒 **Private** | Audio is processed in real time on your Mac and never recorded or sent anywhere. No network access. |

<a id="install"></a>

## 📦 Install

1. Download **`Mixdocs-<version>.dmg`** from [Releases](https://github.com/bbrokersha/mixdocs/releases) (or [build it yourself](#build)).
2. Open the disk image and drag **Mixdocs** onto **Applications**.
3. Launch Mixdocs from Applications or Spotlight. Its icon appears in the menu bar.
4. Open the mixer and click **Allow Access** (see [Permissions](#permissions)).
5. *Optional:* Settings → General → **Launch at login**.

> [!NOTE]
> Builds aren't notarized yet. If macOS says the developer can't be verified, right-click Mixdocs in Applications → **Open** → **Open**.

<a id="requirements"></a>

### Requirements

- macOS **26 Tahoe** or later, on Apple Silicon or Intel
- To build from source: **Xcode 26+** (Swift 6)

<a id="shortcuts"></a>

## ⌨️ Shortcuts

| Action | Default | Rebindable |
| --- | --- | :---: |
| Show / hide mixer | <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>V</kbd> | ✅ (+ alternate shortcut) |
| Show / hide mixer with the mouse | off | ✅ middle / button 4 / button 5, optional modifier |
| Open Settings (from anywhere) | <kbd>⌥</kbd> <kbd>⌘</kbd> <kbd>,</kbd> | ✅ |
| Open Settings (mixer open) | <kbd>⌘</kbd> <kbd>,</kbd> | — |

Change them in **Settings → Shortcuts**.

<a id="permissions"></a>

## 🔐 Permissions

Mixdocs needs **System Audio Recording** access to capture other apps' audio.

1. Open the mixer and click **Allow Access**. macOS shows the prompt.
2. If you denied it earlier, go to **System Settings → Privacy & Security → Screen & System Audio Recording** and enable Mixdocs under **System Audio Recording Only**. The *Open System Settings* button in the mixer takes you there.

<a id="build"></a>

## 🛠 Build from source

```bash
git clone https://github.com/bbrokersha/mixdocs.git
cd Mixdocs
open Mixdocs.xcodeproj        # then ⌘R
```

Swift Package Manager fetches the dependencies automatically.

**Make the installer:**

```bash
scripts/build-dmg.sh             # universal Release build → dist/Mixdocs-<version>.dmg
scripts/build-dmg.sh --install   # …and install into /Applications, then launch
```

<details>
<summary><b>Project generation, signing & troubleshooting</b></summary>

<br>

**XcodeGen.** `Mixdocs.xcodeproj` is generated from [`project.yml`](project.yml) and committed, so you don't need XcodeGen just to build. If you add or move files or change build settings, edit `project.yml` and run:

```bash
brew install xcodegen && xcodegen generate
```

**Code signing.** The project signs *to run locally* (ad-hoc), so no Apple Developer account is needed. With ad-hoc signing, macOS treats each rebuild as a new app and **asks for the audio permission again**. Set your Team in *Signing & Capabilities* (or `DEVELOPMENT_TEAM` in `project.yml`) to avoid that.

**"resource fork, Finder information, or similar detritus not allowed".** Folders synced by iCloud Drive (e.g. `~/Documents`) add extended attributes that break codesign. Keep DerivedData outside the synced folder (Xcode's default location is fine); `scripts/build-dmg.sh` already does this.

**App icon.** It's rendered by `scripts/make-icon.swift`. Run `swift scripts/make-icon.swift` after editing it.

</details>

<a id="how-it-works"></a>

## 🧠 How it works

Mixdocs uses the Core Audio **process tap** API (`AudioHardwareCreateProcessTap` + `CATapDescription`, macOS 14.2+, extended in macOS 26):

```mermaid
flowchart LR
    A["🎵 App audio<br/>(app + helpers)"] -->|process tap<br/>mutedWhenTapped| T["Tap"]
    T --> AG["Private aggregate device"]
    AG -->|IOProc: gain · soft limit · peak| O["🎧 Current output device"]
    AG -.->|peak level| UI["Mixer VU meter"]
```

- **Only when needed.** A processing tap exists only while an app isn't at 100% or is muted. At 100% the app plays untouched. While the mixer is open, apps at 100% get a lightweight *meter-only* tap that drives the VU meter and outputs nothing.
- **Follows helpers.** On macOS 26+ taps target apps **by bundle ID** with process restore, so helpers that restart (browser tabs, Electron renderers) stay covered.
- **Real-time safe.** The IOProc does no locking and no allocation. The UI talks to it through atomics, and gain changes are ramped to avoid zipper noise.
- **Plays where the app plays.** Processed audio goes to the device the app itself outputs to (`kAudioProcessPropertyDevices`), so an app set to a specific output (e.g. Discord → speakers while the system uses headphones) stays there. Apps playing to several devices at once get one device-filtered tap per device.
- **Survives device changes.** When an app moves to another device, the system default changes, a device's sample rate or channel layout changes (e.g. AirPods switching to the headset profile), or a device disappears, the affected taps are rebuilt make-before-break with a ~25 ms cross-fade.
- **Detection.** Playing apps are found via `kAudioHardwarePropertyProcessObjectList` plus polling of `kAudioProcessPropertyIsRunningOutput`, because change notifications for the latter aren't delivered reliably.

<details>
<summary><b>Project layout</b></summary>

```
Mixdocs/
├── App/           App entry, AppState (glue), menu bar & settings window plumbing
├── Audio/         Core Audio helpers, process monitor, app grouping, taps, engine, devices, permission
├── Models/        AudioApp (a mixer row), per-app volume persistence
├── Hotkeys/       Keyboard shortcuts and mouse trigger
├── Themes/        Theme definition, Glass, Pixel, bundled font registration
├── UI/Mixer/      Menu bar window views and controls
├── UI/Settings/   Settings tabs: General, Shortcuts, Themes, About
├── Debug/         Debug-only self-test and preview tooling (not in Release builds)
└── Resources/     App icon, bundled pixel font + license
scripts/
├── build-dmg.sh   Release build → drag-to-Applications disk image
└── make-icon.swift  Renders the app icon
```

</details>

<details>
<summary><b>Debug tooling</b></summary>

<br>

Debug builds accept a few launch arguments:

| Argument | What it does |
| --- | --- |
| `--selftest <out.json>` | Plays a tone, routes it through a tap at several gains and measures the real output (expects −6 / −12 / +6 dB, silence when muted). |
| `--preview-window [--theme pixel]` | Shows the mixer in a regular window. |
| `--snapshot <out.png>` | With `--preview-window`, renders the window to a PNG. |
| `--selftest-routing <out.json> [deviceUID] [secondUID]` | Plays a tone on a non-default device from a helper process and checks the tap follows it: correct device, exact gain, rebuild after a sample-rate change (temporarily switches the device's rate and restores it), and following the app to `secondUID`. |
| `--ui-test <out.txt>` | Exercises toggling the mixer and opening Settings. |

</details>

<a id="themes"></a>

## 🎨 Themes

| Glass | Pixel |
| --- | --- |
| Liquid Glass (`.glassEffect()`), system font, native sliders, follows light & dark mode. | Dark background, bundled pixel font, green → yellow → red block sliders and meters, square buttons. |

Pick one in **Settings → Themes**. It applies instantly.

<details>
<summary><b>Add your own theme in one file</b></summary>

```swift
// Mixdocs/Themes/MyTheme.swift
import SwiftUI

extension Theme {
    static let myTheme = Theme(
        id: "my-theme",
        displayName: "My Theme",
        colors: Colors(accent: .pink, primaryText: .primary, secondaryText: .secondary,
                       sectionFill: .pink.opacity(0.08), track: .primary.opacity(0.12),
                       meterLow: .green, meterMid: .yellow, meterHigh: .red, mutedTint: .gray),
        background: .glass,            // or .solid(Color)
        slider: .native,               // or .segmented(count: 20)
        meter: .capsule,               // or .segmented(count: 20)
        cornerRadius: 16,
        controlCornerRadius: 8,
        colorScheme: nil,              // nil = follow system
        fontProvider: { size, weight in .system(size: size, weight: weight, design: .rounded) }
    )
}
```

Then add `.myTheme` to `Theme.all` in `Theme.swift`.

</details>

## ⚠️ Known limitations

- Apps that play audio through a system service may show up as that service rather than the app.
- The mixer window's outer corners are drawn by macOS and stay rounded in the Pixel theme.
- Toggling the menu bar window from a hotkey relies on [MenuBarExtraAccess](https://github.com/orchetect/MenuBarExtraAccess), which uses private AppKit behavior that may change between macOS releases.

## 🙏 Credits

- [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) by Sindre Sorhus · MIT
- [MenuBarExtraAccess](https://github.com/orchetect/MenuBarExtraAccess) by Steffan Andrews · MIT
- [Pixelify Sans](https://github.com/eifetx/Pixelify-Sans) by the Pixelify Sans Project Authors · SIL Open Font License 1.1 ([`OFL.txt`](Mixdocs/Resources/Fonts/OFL.txt))

## 📄 License

Mixdocs is released under the [MIT License](LICENSE). Bundled and third-party components are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
