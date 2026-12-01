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

**Game** grew out of LoL Mode for League of Legends. It gives you a temporary setup for a match, with optional controls for Wi-Fi ping spikes and AirPods switching.

| During a match | What Game changes |
| --- | --- |
| Your everyday modifier remaps affect in-game controls | Temporarily reverts the key remaps applied by Keymap Like Windows. |
| Faster mouse movements make the pointer travel farther | Turns off acceleration on supported mice for a consistent pointer response. |
| Hot Corners or Magnet’s window actions interrupt play | Disables Hot Corners and quits Magnet if it is running. |

After a match, click **A**, **B**, or **Return to original**. The app restores the settings that Game changed and reopens Magnet if it was running when you started.

Both options below are off by default. Find them in **Settings → Preferences** or in the main window while **Game** is active.

### Wi-Fi ping spikes

The original LoL Mode tests recorded recurring Wi-Fi ping spikes even with AirDrop receiving turned off. On the test Mac and network, the 95th-percentile ping to the local router fell from **70.6 ms to 6.8 ms** when AWDL was turned off, then climbed back to **77.9 ms** when it was restored.

Game turns off AirDrop receiving by default. **Disable AWDL** also pauses Apple Wireless Direct Link, the peer-to-peer Wi-Fi connection used by nearby-device features. Pausing it can affect AirDrop and Continuity. macOS may ask for administrator approval to pause or restore it. [Apple’s explanation of peer-to-peer Wi-Fi latency](https://developer.apple.com/forums/thread/45210)

### AirPods switching mid-match

In the original LoL Mode testing, starting a video on a nearby iPhone or iPad could make AirPods switch away from the Mac and cut out the game audio. **Keep selected AirPods output active** plays a silent stream through the AirPods selected on the Mac to help keep the game audio on them. You can also control automatic switching in your device settings. [Apple’s AirPods switching guide](https://support.apple.com/en-gb/104988)

## Reapply at login

Enable **Settings → Preferences → Reapply at login and keyboard reconnect** to restore the selected layout when you log in or reconnect a keyboard. Allow the login item if macOS asks.

## Restore or uninstall

- **Return to original** restores the settings in place before the app applied its profile.
- **Settings → Mac Defaults** lets you review and reset Mac keyboard customizations. The app backs up the current values before resetting them.
- To uninstall, run **Settings → Preferences → Restore & Prepare to Remove…**, then move the app to the Trash.

## Contributors

- **Codex** (OpenAI)
