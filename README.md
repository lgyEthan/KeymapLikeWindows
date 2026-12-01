<h1 align="center">Keymap Like Windows</h1>

<p align="center">
  <strong>Familiar keyboard layouts and Home / End shortcuts on your Mac.</strong><br>
  Save two modifier layouts and switch to a game profile in one click.
</p>

<p align="center">
  <strong>English</strong> · <a href="README.ko.md">한국어</a>
</p>

<p align="center">
  <a href="https://github.com/lgyEthan/KeymapLikeWindows/releases/latest"><strong>Download for macOS</strong></a><br>
  macOS 13 or later · Apple Silicon and Intel · Apple notarized
</p>

<p align="center">
  <img src="docs/App-preview.png" width="480" alt="Keymap Like Windows main window showing Preset-GL in slot A, an empty slot B, Game, Test Keys, and the Home / End switch.">
</p>

## Quick start

1. Download and open the DMG under **Assets**. [Latest release](https://github.com/lgyEthan/KeymapLikeWindows/releases/latest)
2. Copy **Keymap Like Windows** to **Applications**, then eject the disk image.
3. Open the app and click **A** to apply the default **Preset-GL** layout. You can also find the app in Spotlight or Alfred.

## Choose a keyboard layout

Save a Control, Option, and Command layout to **A** or **B**, then click that slot to switch to it. **B** starts empty.

1. Click **+** on an empty slot or the **pencil** on a configured slot.
2. Choose one of the six cards. The top row shows the physical keys. The bottom row shows what macOS receives. Use **PC / Mac** to switch the labels and positions in the preview.
3. Click **Use in A** or **Use in B** to save and apply the layout immediately.

<p align="center">
  <img src="docs/Layout-picker.png" width="480" alt="Six layout cards compare physical keycaps with macOS output. The Preset-GL card is highlighted in blue.">
</p>

If your keyboards have different layouts, set model-specific assignments for Control, Option, Command, Home, and End under **Settings → Preferences → Keyboard-specific overrides**.

## Move within a line and test input

- Turn on **Home / End to line edges** to jump to the start or end of the current line. Hold **Shift** to extend the selection.
- If you see **Allow Accessibility…**, grant the app access in macOS **Accessibility** settings. Live Home/End works in text fields such as Finder’s rename field, the Slack message composer, and Notion’s editor.
- Open **Test Keys…** to see the key combination macOS received, the caret position, and the effective mappings for connected keyboards.

## Why use Game mode?

**Game** grew out of two problems during League of Legends matches on macOS. Wi-Fi ping spiked repeatedly, and AirPods could switch to an iPhone or iPad when a video started there, cutting out the Mac’s game audio.

### Wi-Fi ping spikes

In the original LoL Mode test, ping spikes persisted with AirDrop receiving turned off. **Disable AWDL** temporarily pauses Apple Wireless Direct Link, the peer-to-peer Wi-Fi connection used by AirDrop and other nearby-device features. [Apple’s explanation of peer-to-peer Wi-Fi latency](https://developer.apple.com/forums/thread/45210)

> On the test Mac and network, 95th-percentile round-trip time to the local router was **70.6 ms** with AWDL on, **6.8 ms** with it off, and **77.9 ms** after it was turned back on.

Pausing AWDL can affect AirDrop and Continuity. macOS may ask for administrator approval to pause or restore it.

### AirPods switching mid-match

**Keep selected AirPods output active** plays a silent stream through AirPods selected as your Mac’s output to help keep game audio playing through them. You can also adjust automatic switching in the AirPods settings on your iPhone or iPad. [Apple’s AirPods switching guide](https://support.apple.com/en-gb/104988)

### How to use Game

Click **Game** before a match. It temporarily reverts the app’s key remaps, turns off mouse acceleration on supported mice, disables Hot Corners and AirDrop receiving, and quits Magnet if it’s running.

Both Wi-Fi and AirPods options are off by default. Enable them under **Settings → Preferences → Game options**, or adjust them in the main window while **Game** is active.

After the match, choose a saved preset (**A** or **B**) or click **Return to original**. The app restores the settings changed by Game and reopens Magnet if it was running before the match.

## Reapply at login

Enable **Settings → Preferences → Reapply at login and keyboard reconnect** to restore the selected layout when you log in or reconnect a keyboard. Allow the login item if macOS asks.

## Restore or uninstall

- **Return to original** restores the settings in place before the app applied its profile.
- **Settings → Mac Defaults** lets you review and reset Mac keyboard customizations. The app backs up the current values before resetting them.
- To uninstall, run **Settings → Preferences → Restore & Prepare to Remove…**, then move the app to the Trash.

## Contributors

- **Codex** (OpenAI)
