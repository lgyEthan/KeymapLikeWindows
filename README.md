<h1 align="center">Keymap Like Windows</h1>

<p align="center">
  <strong>Make Ctrl, Option, and Command work the way you want on your Mac.</strong><br>
  Save two key layouts, use Home / End to navigate text, and switch to Game in one click.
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

<p align="center">
  <a href="#quick-start">Install</a> · <a href="#choose-a-keyboard-layout">Key layouts</a> · <a href="#move-within-a-line-and-test-input">Home / End</a> · <a href="#why-use-game-mode">Game</a>
</p>

## Quick start

1. Download and open the DMG under **Assets**. [Latest release](https://github.com/lgyEthan/KeymapLikeWindows/releases/latest)
2. Drag **Keymap Like Windows** to **Applications**, then eject the disk image.
3. Open the installed app from **Applications**, Spotlight, or Alfred. Click **A** to apply **Preset-GL**. **Modifier keys verified** confirms the connected keyboards match the selected layout.

## Choose a keyboard layout

**A** starts with **Preset-GL**. **B** starts empty. Save a Control, Option, and Command layout in either slot, then click the slot to switch to it.

1. Click **+** on an empty slot or the **pencil** on a configured slot.
2. Choose one of the six layouts. The top row shows the physical keys and the bottom row shows what macOS receives. **PC / Mac** changes the keycaps shown in the preview.
3. Click **Use in A** or **Use in B** to save and apply the layout immediately.

<p align="center">
  <img src="docs/Layout-picker.png" width="480" alt="Six layout cards compare physical keycaps with macOS output. The Preset-GL card is highlighted in blue.">
</p>

### Use more than one keyboard

For the default **Preset-GL**, match your external keyboard’s keycaps under **Settings → Preferences → Preset-GL external keys**. Choose **Ctrl · Win · Alt** or **Ctrl · Option · Cmd**.

To customize a specific model, connect it and open **Settings → Preferences → Keyboard-specific overrides**. Choose the slot and keyboard model, then set its Control, Option, Command, Home, and End assignments. The keys you change take precedence over the slot’s base layout for that model.

After changing either setting, click **Save**, then select the slot to apply it.

## Move within a line and test input

1. With **A** or **B** active, turn on **Home / End to line edges**. **Home** and **End** move to the start or end of the current line. Hold **Shift** to select to that edge.
2. For Finder rename fields, Slack, and Notion, use **Live Home / End**. Click **Enable Live…** if it appears. If asked, allow Keymap Like Windows in macOS **Accessibility** or **Input Monitoring** settings. **Live Home / End active** means line movement is ready in open editors.
3. Open **Test Keys…** and press keys in the sample. You can see the actual key combination macOS received, where Home and End move the cursor, and the effective assignments for each connected keyboard.

Check **Settings → Details** for the current layout verification and keyboard helper status.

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

Both Wi-Fi and AirPods options are off by default. Enable them under **Settings → Preferences → Game options** and click **Save**, or adjust them in the main window while **Game** is active.

After the match, choose a saved preset (**A** or **B**) or click **Return to original**. The app restores the settings changed by Game and reopens Magnet if it was running before the match.

To switch into and out of Game with a shortcut, turn on **Physical Ctrl + Option + G shortcut** under **Settings → Preferences → Background helper** and click **Save**. Use the **Game** button for AWDL changes that need administrator approval.

## Reapply at login

You can close the main window after applying a layout. Live Home / End runs through a keyboard helper.

To reapply the selected layout at login or when a keyboard reconnects, turn on **Reapply at login and keyboard reconnect** under **Settings → Preferences → Background helper** and click **Save**. Allow the login item if macOS asks.

## Restore or uninstall

- **Return to original** restores the settings in place before the app applied a preset or Game.
- To clear existing macOS keyboard customizations, open **Settings → Mac Defaults**. Use **Scan Keyboard Settings** or **Restore Original & Scan** to review active mappings, saved modifier settings, and custom key bindings. **Reset Keyboard Defaults…** clears the reviewed settings after saving a backup for manual restoration.
- To uninstall, choose **Settings → Preferences → Restore & Prepare to Remove…** and complete the restore. Then move the app to the Trash.

## Contributors

- **Codex** (OpenAI)
