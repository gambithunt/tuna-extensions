# Tuna glass skin (mock)

A design mock of a Liquid Glass skin for the Tuna launcher window. It is a standalone app with sample data: it does not load or change Tuna. Needs macOS 26 or later.

```sh
./SkinMock/build.sh && open "SkinMock/Dist/Tuna Skin Mock.app"
```

## Options to carry into the real skin

| Option | Choices | Default | Key |
|---|---|---|---|
| Glass | Frosted, Clear | Frosted | 3, 2 |
| Highlight | Blue, Ice, Teal, Green, Amber, Rose, Violet, Graphite, Aurora, Aurora Edge, Aurora Waves, Aurora Pixel | Aurora Waves | ← → |
| Top gradient | Off, Soft, Deep | Soft | G |
| Tile darkness (auroras only) | Full, Half, Clear | Half | D |
| Liquid reaction | Gentle, Medium, Off | Gentle | L |
| Animations | On, Off | On | S |

Keys 1 and 4 show Tuna's current look and a compact size, for comparison only. Tab moves the highlight, ↓ opens the results, H hides the caption and Esc closes.

## Design decisions

- The highlight joins both tiles as it crosses, and the results panel grows down from below the tray.
- An aurora reacts to Tab like a thick liquid: a small lag, a slow return and no overshoot.
- Waves and Pixel stay in the bottom third. Each layer has a bright top border, with colour fading downward from it.
- "Type..." stays where it is, over the top wave.
- Reduce Motion stops all movement. Auroras also pause while the window is hidden.

## Code

- `SkinStyle.swift`: every size, colour, strength and timing.
- `Aurora.swift`: the four auroras, in Core Animation. Reusable as is.
- `MockView.swift`: tray, tiles and results panel.
- `MockState.swift`, `SkinMockApp.swift`: mock only (keys, sample rows, window, test arguments).

## Turning it into a skin

1. Tuna Pro is required: the free tier only allows the Default theme.
2. Build a bare theme first, to prove Tuna loads one. This is untested. Built-in themes are frameworks whose `Info.plist` has a `TKTheme` dictionary (`Identifier`, `Name`, `WindowClass`, `Settings`), and whose window class subclasses TunaKit's `MainWindow`.
3. Replace the sample data with TunaKit's `ThemeScene`, and the keys with `ThemeActionSink`.
4. Expose the options above through `TKTheme` `Settings`. Built-in themes use `String` and `Bool` settings.
5. Check dictation, combo mode, text editing and the status indicators, which the mock leaves out.

Tuna says public theme development is not released yet, so an update may break the skin.

Cost: the original Aurora added roughly 30% of one CPU core to the Mac's display process while its window was open. Waves and Pixel have no reliable measurement yet. Consider letting auroras settle after a few seconds, or capping them at 30 frames a second.
