# Liquid Glass skin for Tuna

A see-through glass theme for the [Tuna](https://tunaformac.com) launcher window, with animated auroras that move like a thick liquid when you press Tab.

![The skin with Aurora Waves](../docs/images/glass-skin.png)

*Shown with sample data.*

## You need

- macOS 26 or later
- **Tuna Pro**: the free version only allows the Default theme
- Tuna 0.121 or later (the version it was tested with)
- Xcode

## Install with an AI agent

Paste this into Claude Code, Codex, or any agent that can run commands on your Mac:

```text
Install the Liquid Glass skin for Tuna from https://github.com/gambithunt/tuna-extensions on this Mac.

1. Check the requirements: macOS 26 or later, Tuna 0.121 or later in /Applications, and
   Xcode. Ask me whether I have Tuna Pro: without it Tuna can't use this skin, so stop.
   Tell me what is missing and ask before installing anything.
2. Clone the repo into a folder I choose. If it is already there, update it without
   discarding local changes.
3. Read GlassSkin/README.md, build.sh and install.sh. Tell me briefly what they do.
4. Run ./GlassSkin/build.sh. It downloads TunaKit if needed and must end with "Passed".
5. Run ./GlassSkin/install.sh --no-restart
6. Ask me before restarting Tuna. Then tell me to approve the extension if Tuna asks,
   and to choose "Liquid Glass" in Tuna's theme settings.

Do not use sudo, change security settings, or edit files inside Tuna.app. If a step
fails, show me the error instead of working around it.
```

## Install it yourself

```sh
git clone https://github.com/gambithunt/tuna-extensions.git
cd tuna-extensions
./GlassSkin/build.sh
./GlassSkin/install.sh
```

The installer restarts Tuna; add `--no-restart` to do that yourself. Approve the extension if Tuna asks, then choose **Liquid Glass** in Tuna's theme settings.

**To update**, run `git pull`, then build and install again.

**To remove it**, choose another theme, quit Tuna, delete `GlassSkin.framework` from `~/Library/Application Support/Tuna/ExtensionsDev`, and reopen Tuna.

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

## Code

- `Info.plist`: the theme's name, window class and settings. Keep it in step with `SkinSettings.swift`.
- `GlassSkinWindow.swift`: window, position, open and close animation.
- `SkinView.swift`: tray, highlight, aurora and results panel. The list itself is TunaKit's `ResultsView`.
- `Tiles.swift`: search, text editing, dictation and combo tiles.
- `SkinStyle.swift` and `Aurora.swift`: sizes, colours, timings and the auroras. The design mock in `Mock/` uses them too.

## Checking it without Tuna

`build.sh` ends with a load test against the TunaKit inside the installed Tuna. The preview shows every state with sample data:

```sh
.build/GlassSkin/preview GlassSkin/Dist/GlassSkin.framework --steps idle,action,results -CatalogSetting.com.delon.tuna.themes.glass.Highlight "Aurora Pixel"
```

## Good to know

- Tuna doesn't officially support custom themes yet, so a Tuna update may break this one. If that happens, remove it as above.
- Auroras use some power while the window is open, and pause when it is hidden. Pick a plain colour or turn Animations off to avoid that.
- The skin uses no network and collects nothing. The build downloads TunaKit from its GitHub releases.
