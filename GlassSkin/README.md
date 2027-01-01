# Liquid Glass skin for Tuna

A see-through glass theme for the [Tuna](https://tunaformac.com) launcher window, with animated auroras that move like a thick liquid when you press Tab.

![The skin with Aurora Waves](../docs/images/glass-skin.png)

*Shown with sample data.*

## Install

**[Download Liquid Glass Skin 0.1.1](https://github.com/gambithunt/tuna-extensions/releases/download/glass-skin-v0.1.1/Liquid-Glass-Skin-0.1.1.dmg)**, open it, and double-click **Install Liquid Glass Skin**. When Tuna restarts, choose **Liquid Glass** in its theme settings. If Tuna asks whether to trust the extension, approve it.

You need:

- macOS 26 or later, on Apple silicon or Intel
- **Tuna Pro**: the free version only allows the Default theme
- Tuna 0.121 or later (the version it was tested with)

The download is signed and notarized by Apple.

**To update**, download the newer version and open the installer again.

**To remove it**, choose another theme in Tuna, then open the installer again and choose **Remove**. Or quit Tuna, delete `GlassSkin.framework` from `~/Library/Application Support/Tuna/ExtensionsDev`, and reopen Tuna.

## Install with an AI agent

Paste this into Claude Code, Codex, or any agent that can run commands on your Mac:

```text
Install the Liquid Glass skin for Tuna on this Mac. The guide is
https://github.com/gambithunt/tuna-extensions/blob/main/GlassSkin/README.md

1. Check for macOS 26 or later and Tuna 0.121 or later in /Applications. Ask me whether
   I have Tuna Pro: without it Tuna can't use this skin, so stop.
2. Download this into a new temporary folder:
   https://github.com/gambithunt/tuna-extensions/releases/download/glass-skin-v0.1.1/Liquid-Glass-Skin-0.1.1.dmg
3. Mount it with hdiutil attach -nobrowse -readonly. Run spctl --assess --type execute
   --verbose=2 on "Install Liquid Glass Skin.app" inside it. If it doesn't say
   "accepted" and "Notarized Developer ID", stop and tell me.
4. The skin is inside that app at Contents/Frameworks/GlassSkin.framework. If
   ~/Library/Application Support/Tuna/ExtensionsDev/GlassSkin.framework exists, delete
   only that. Then copy the new one there with ditto, creating the folder if needed.
5. Unmount the image and delete your temporary folder.
6. Ask me before restarting Tuna. Then tell me to approve the extension if Tuna asks,
   and to choose "Liquid Glass" in Tuna's theme settings.

Do not use sudo, change security settings, or edit files inside Tuna.app. If a step
fails, show me the error instead of working around it.
```

## Settings

| Setting | Choices | Default |
|---|---|---|
| Glass | Frosted, Clear | Frosted |
| Highlight | Blue, Ice, Teal, Green, Amber, Rose, Violet, Graphite, Aurora, Aurora Edge, Aurora Waves, Aurora Pixel | Aurora Waves |
| Top gradient | Off, Soft, Deep | Soft |
| Tile darkness (auroras only) | Full, Half, Clear | Half |
| Liquid reaction (auroras only) | Gentle, Medium, Off | Gentle |
| Animations | On, Off | On |

Reduce Motion, or turning off Tuna's own animations, also stops the movement.

## Build it yourself

This needs Xcode.

```sh
git clone https://github.com/gambithunt/tuna-extensions.git
cd tuna-extensions
./GlassSkin/build.sh
./GlassSkin/install.sh
```

The install script restarts Tuna; add `--no-restart` to do that yourself. To update, run `git pull`, then build and install again.

## Code

- `Info.plist`: the theme's name, window class and settings. Keep it in step with `SkinSettings.swift`.
- `GlassSkinWindow.swift`: window, position, open and close animation.
- `SkinView.swift`: tray, highlight, aurora and results panel. The list itself is TunaKit's `ResultsView`.
- `Tiles.swift`: search, text editing, dictation and combo tiles.
- `SkinStyle.swift` and `Aurora.swift`: sizes, colours, timings and the auroras. The design mock in `Mock/` uses them too.
- `Installer/InstallerApp.swift`: the installer in the download.
- `release.sh`: for maintainers. Builds, signs and notarizes the download; it needs a Developer ID certificate and a saved `notarytool` profile, and publishes nothing.

## Checking it without Tuna

`build.sh` ends with a load test against the TunaKit inside the installed Tuna. The preview shows every state with sample data:

```sh
.build/GlassSkin/preview GlassSkin/Dist/GlassSkin.framework --steps idle,action,results -CatalogSetting.com.delon.tuna.themes.glass.Highlight "Aurora Pixel"
```

## Good to know

- Tuna doesn't officially support custom themes yet, so a Tuna update may break this one. If that happens, remove it as above.
- Auroras use some power while the window is open, and pause when it is hidden. Pick a plain colour or turn Animations off to avoid that.
- The skin and its installer use no network and collect nothing. Building from source downloads TunaKit from its GitHub releases.
