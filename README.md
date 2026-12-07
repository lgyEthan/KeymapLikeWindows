<h1 align="center">Keymap Like Windows</h1>

<p align="center">
  <strong>Use Windows-style keyboard shortcuts on your Mac.</strong><br>
  Copy and paste with Ctrl+C and Ctrl+V, swap modifier keys on built-in and external keyboards, and move to line edges with Home and End.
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
  <a href="#quick-start">Install</a> · <a href="#choose-a-keyboard-layout">Key layouts</a> · <a href="#home-and-end">Home / End</a> · <a href="#fnleft-and-fnright-in-a-terminal-shell">Terminal</a> · <a href="#game-mode">Game</a>
</p>

## Quick start

1. Download and open the `.dmg` from **Assets**. [Latest release](https://github.com/lgyEthan/KeymapLikeWindows/releases/latest)
2. Drag **Keymap Like Windows** into **Applications** and open it there.
3. Click **A** to apply **Preset-GL**. The physical Ctrl key now sends Command, so Ctrl+C and Ctrl+V work in Mac apps.

## Choose a keyboard layout

**A** starts with **Preset-GL**. Save a second layout in **B**, then click either slot to switch.

1. Click **+** to add a layout or the **pencil** to change one.
2. Choose **Preset-GL** for the built-in and external mappings shown, or choose one of the six fixed layouts to apply the same assignments on both sides. On each fixed layout card, the top row shows what you press and the bottom row shows what macOS gets. **PC / Mac** switches the keycap preview.
3. Click **Use in A** or **Use in B** to save the layout and switch to it.

<p align="center">
  <img src="docs/Layout-picker.png" width="480" alt="The layout picker shows Preset-GL and six fixed modifier layouts.">
</p>

### Use more than one keyboard

For an external keyboard in **Preset-GL**, choose the order printed on its keys under **Settings → Preferences → Preset-GL external keys**. Pick **Ctrl · Win · Alt** for a PC layout or **Ctrl · Option · Cmd** for a Mac layout.

To change a few keys for one model, connect the keyboard and open **Settings → Preferences → Keyboard-specific overrides**. Pick the slot and model, then change any of Control, Option, Command, Home, or End. The app uses the slot’s layout with those changes for that model.

If you use both types of external keyboard, set **Preset-GL key order** for each model in that panel. Individual key overrides take precedence.

Click **Save**, then click the slot again to apply the changes.

## Home and End

1. Select **A** or **B** and turn on **Home / End to line edges**. Press **Home** or **End** to go to the start or end of the current line. Hold **Shift** to select the text along the way.
2. For editable text in Finder, TextEdit, Slack, and Notion, use **Live Home / End**. Click **Enable Live…** if shown and allow **Accessibility** or **Input Monitoring** if macOS asks.

Open **Test Keys…** to see what macOS receives when you press a key. **Settings → Details** shows the active mappings and helper status.

### Fn+Left and Fn+Right in a terminal shell

1. Open **Settings → Preferences → Terminal Home / End**. Choose **zsh**, **Bash**, or **fish**, then click that shell’s **Install Home / End** button. Use **Choose Configuration File…** if your shell uses a custom file.
2. Open a new tab in iTerm2 or another emulator that sends Home and End as terminal keys. In macOS Terminal, click **Open macOS Terminal Profile…** in Keymap Like Windows. Select **Keymap Like Windows Home End** for new windows, or make it the default under **Terminal → Settings → Profiles**.
3. Type some text at the shell prompt and press **Fn+←** and **Fn+→** to move to the beginning and end of the line. The terminal sends standard Home and End sequences. Vim, password prompts, and shells without an integration handle those sequences through their own settings.

The app backs up existing shell configurations. Select a shell and click **Remove Home / End** for that shell to remove the app’s section. Open a new shell to pick up the change.

## Game mode

Click **Game** before a match. It suspends the app’s key remaps, turns off mouse acceleration on supported mice, switches off Hot Corners and AirDrop receiving, and quits Magnet if it’s running.

The optional **Keep selected AirPods output active** setting helps keep your AirPods connected to the Mac. **Disable AWDL** temporarily turns off the peer-to-peer Wi-Fi used by AirDrop and some Continuity features. macOS may ask for admin approval. Find both options in the Game window or under **Settings → Preferences → Game options**.

When you’re done, choose a saved layout (**A** or **B**) or click **Return to original**. The app restores the settings that Game changed and reopens Magnet if it was running before the match.

### Game shortcut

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
