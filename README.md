<h1 align="center">Keymap Like Windows</h1>

<p align="center">
  <strong>Remap Ctrl, Option, and Command on your Mac.</strong><br>
  Save two layouts, use Home and End to move within a line, and switch to Game in one click.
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

1. Download the DMG from **Assets** and open it. [Latest release](https://github.com/lgyEthan/KeymapLikeWindows/releases/latest)
2. Drag **Keymap Like Windows** to **Applications**, then eject the disk image.
3. Open the app from **Applications**, Spotlight, or Alfred. Click **A** to apply **Preset-GL**. When the layout is in place, the app shows **Modifier keys verified**.

## Choose a keyboard layout

**A** comes with **Preset-GL**, and **B** is empty to start. Click either saved slot to use its layout.

1. Click **+** to add a layout or the **pencil** to change one.
2. Choose **Preset-GL** for the built-in and external mappings shown, or choose one of the six fixed layouts to apply the same assignments on both sides. On each fixed layout card, the top row shows what you press and the bottom row shows what macOS gets. **PC / Mac** switches the keycap preview.
3. Click **Use in A** or **Use in B** to save the layout and switch to it.

Earlier versions also labeled a fixed layout **Preset-GL**. If your saved slot now shows **Cycle via Cmd** or **Ctrl ↔ Cmd**, choose **Preset-GL** to use the keyboard-specific base mappings.

<p align="center">
  <img src="docs/Layout-picker.png" width="480" alt="The layout picker shows Preset-GL and six fixed modifier layouts.">
</p>

### Use more than one keyboard

If you use **Preset-GL** with an external keyboard, go to **Settings → Preferences → Preset-GL external keys**. Choose the order printed on your keyboard, **Ctrl · Win · Alt** or **Ctrl · Option · Cmd**.

To change a few keys for one model, connect the keyboard and open **Settings → Preferences → Keyboard-specific overrides**. Pick the slot and model, then change any of Control, Option, Command, Home, or End. The app uses the slot’s layout with those changes for that model.

If you use a PC keyboard and an external Mac keyboard together, choose **Preset-GL key order** for each model in the same panel. Individual key overrides take precedence over that model’s order.

Click **Save**, then click the slot again to apply the changes.

Clearing the last assignment or Home / End setting in active slot B restores Original. If Game was set to return to B, it will return to Original when B is empty.

## Move within a line and test input

1. Select **A** or **B** and turn on **Home / End to line edges**. Press **Home** or **End** to go to the start or end of the current line. Hold **Shift** to select the text along the way.
2. For Finder’s rename field, Slack, or Notion, click **Enable Live…** if you see it. If macOS asks, allow Keymap Like Windows in **Accessibility** or **Input Monitoring**. Once you see **Live Home / End active**, try it in your open editor.
3. Open **Test Keys…** and press a few keys in the sample. It shows what macOS received, where the cursor moved, and the modifier and Home / End mappings for each connected keyboard.

Live Home / End handles editable text in Finder, TextEdit, Slack, and Notion. Terminal apps receive native Home and End input. Shells and console editors handle those keys through their own key bindings.

If a key behaves differently than expected, check the layout and helper status under **Settings → Details**.

### Fn+Left and Fn+Right in a terminal shell

1. Open **Settings → Preferences → Terminal Home / End**, select the shell you use, and click **Install Home / End** for that shell. The app manages zsh (`~/.zshrc`), Bash (`~/.inputrc`), and fish (`~/.config/fish/config.fish`) separately. If the displayed path differs from the file your shell uses, click **Choose Configuration File…**. An earlier iTerm-only zsh setup can be migrated with **Update zsh Home / End**.
2. Open a new tab in iTerm2 or another emulator that sends Home and End as terminal keys. In macOS Terminal, click **Open macOS Terminal Profile…** in Keymap Like Windows. Select **Keymap Like Windows Home End** for new windows, or make it the default under **Terminal → Settings → Profiles**.
3. Type some text at the shell prompt and press **Fn+←** and **Fn+→** to move to the beginning and end of the line. The terminal sends standard Home and End sequences. Vim, password prompts, and shells without an integration handle those sequences through their own settings.

The app backs up existing shell configurations. Select a shell and click **Remove Home / End** for that shell to remove the app’s section. Open a new shell to pick up the change.

## Why use Game mode?

**Game** started with two problems in League of Legends on a Mac. Wi-Fi ping would spike mid-match, and AirPods sometimes switched to an iPhone or iPad when a video started there, cutting out the game audio.

### Wi-Fi ping spikes

Ping was still spiking in the LoL Mode test with AirDrop receiving off. **Disable AWDL** temporarily turns off Apple Wireless Direct Link. It’s the direct Wi-Fi link that AirDrop and other nearby-device features use. [Apple’s notes on peer-to-peer Wi-Fi latency](https://developer.apple.com/forums/thread/45210)

> With AWDL off, ping to the router dropped from **70.6 ms to 6.8 ms**. It jumped to **77.9 ms** when AWDL came back on. *(95th percentile of response times)*

Turning AWDL off can affect AirDrop and Continuity. macOS may ask for admin approval when you turn it off or back on.

### AirPods switching mid-match

Select your AirPods as the Mac’s sound output and turn on **Keep selected AirPods output active**. It plays a silent stream to help keep the AirPods on the Mac. You can also change automatic switching in the AirPods settings on your iPhone or iPad. [Apple’s AirPods switching guide](https://support.apple.com/en-gb/104988)

### How to use Game

Click **Game** before a match. It suspends the app’s key remaps, turns off mouse acceleration on supported mice, switches off Hot Corners and AirDrop receiving, and quits Magnet if it’s running.

The AWDL and AirPods options are off by default. Turn them on in the main window while **Game** is active, or set them under **Settings → Preferences → Game options** and click **Save**.

When you’re done, choose a saved layout (**A** or **B**) or click **Return to original**. The app restores the settings that Game changed and reopens Magnet if it was running before the match.

#### Game shortcut

Turn on **Physical Ctrl + Option + G shortcut** under **Settings → Preferences → Background helper**, then click **Save**. The table shows the left-hand keys to press, using the labels printed on each keyboard.

| Keyboard | With the initial Preset-GL | In Game with the standard key layout |
| --- | --- | --- |
| Mac | **Ctrl + Option + G** | **Ctrl + Option + G** |
| PC set to Ctrl · Win · Alt | **Ctrl + Win + G** | **Ctrl + Alt + G** |

On the right side of a PC keyboard, use **right Ctrl + right Alt + G** with the initial Preset-GL. If you picked one of the six fixed layouts, use **Ctrl + Option + G** on a Mac keyboard or **Ctrl + Alt + G** on a PC keyboard. The app registers the combination those keys send to macOS. If your connected keyboards need different combinations, use the app to switch modes. Check shortcut status under **Settings → Details**.

If you use **Disable AWDL**, switch modes in the app so macOS can ask for admin approval.

## Reconnect keyboards and reapply at login

Once you’ve applied a layout, you can close the main window. During the current login session, the keyboard helper applies the active preset to newly connected keyboards and keeps Live Home / End working when enabled.

To start the helper automatically after signing in, open **Settings → Preferences → Background helper**, turn on **Reapply at login**, and click **Save**. Allow the login item if macOS asks.

## Restore or uninstall

- Click **Return to original** to go back to the settings you had before applying a preset or Game.
- To clear macOS keyboard customizations, open **Settings → Mac Defaults**. Click **Scan Keyboard Settings** or **Restore Original & Scan** to see what the reset will clear, including active key maps, saved modifier settings, and custom key bindings. **Reset Keyboard Defaults…** backs up those settings before clearing them. You can restore the backup manually.
- To uninstall, go to **Settings → Preferences → Restore & Prepare to Remove…**. Once the restore finishes, move the app to the Trash.

## Contributors

- **Codex** (OpenAI)
