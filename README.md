# Strata

Native macOS tactical map viewer for [PumpkinMC](https://pumpkinmc.org/) worlds, featuring real-time player tracking, nearest-structure guidance, and 2D / 2.5D isometric terrain views with Y-level slicing.

All computations run locally without external AI APIs.

## Repository Layout

```
Strata/
├── Package.swift                 # SwiftPM macOS 26+ app package
├── build.sh                      # Builds build/Strata.app (--install copies to ~/Applications)
├── Localization/                 # en / ja Localizable.strings
├── Sources/Strata/               # macOS native SwiftUI app
├── Tests/StrataTests/            # Swift unit tests
├── scripts/
│   ├── make-icon.swift           # App icon generator
│   └── mock-live-state.py        # Mock live-state JSON generator (run with uv)
└── pumpkin-tracker-plugin/       # PumpkinMC coordinate-export plugin (Rust / wasm32-wasip2)
```

## Live State Protocol

`pumpkin-tracker-plugin` (or `scripts/mock-live-state.py`) atomically writes `/tmp/pumpkin_live_state.json` by writing `/tmp/pumpkin_live_state.tmp` and renaming it into place every second (20 ticks):

```json
{
  "updated_at": 1733572000,
  "world_path": "/path/to/pumpkin/world",
  "seed": 1234567890123456789,
  "players": [
    {
      "uuid": "550e8400-e29b-41d4-a716-446655440000",
      "name": "Player1",
      "dimension": "overworld",
      "x": 124.5,
      "y": 64.0,
      "z": -310.2,
      "yaw": 135.0
    }
  ]
}
```

## Quick Start

### Run the mock live-state generator

```sh
uv run scripts/mock-live-state.py --world /Users/yuki/foundry/pumpkin-server/world
```

Pass `--once` to write a single snapshot and exit.

### Build & test the PumpkinMC plugin

```sh
cd pumpkin-tracker-plugin
cargo test
```

### Build the macOS app

```sh
./build.sh
# Or build and install to ~/Applications:
./build.sh --install
```

## Development Phases

- **Phase 1**: Repository scaffolding, `pumpkin-tracker-plugin`, live-state JSON protocol, and mock generator.
- **Phase 2**: SwiftUI 3-pane UI, `level.dat` / `.mca` Anvil parser, 2D top-down map renderer, and live player tracking.
- **Phase 3**: `cubiomes` integration, predicted biome backdrop, nearest-structure search, dashed map guides, and inspector panel.
- **Phase 4**: 2.5D isometric renderer with 3-face shading, 90-degree rotation, and Y-level slicing.
