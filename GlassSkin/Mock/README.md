# Tuna glass skin (mock)

The design mock behind the real skin in [`GlassSkin/`](../README.md). It is a standalone app with sample data: it does not load or change Tuna. Needs macOS 26 or later.

```sh
./GlassSkin/Mock/build.sh && open "GlassSkin/Mock/Dist/Tuna Skin Mock.app"
```

## Options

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

- `../Sources/SkinStyle.swift`: every size, colour, strength and timing.
- `../Sources/Aurora.swift`: the four auroras, in Core Animation.
- `MockView.swift`: tray, tiles and results panel.
- `MockState.swift`, `SkinMockApp.swift`: mock only (keys, sample rows, window, test arguments).
