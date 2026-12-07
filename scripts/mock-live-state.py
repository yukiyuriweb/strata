#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11"
# dependencies = []
# ///
"""Mock live-state generator for Strata development.

Atomically updates /tmp/pumpkin_live_state.json every second with simulated
players moving through the overworld and nether so the macOS app can be tested
without a running PumpkinMC server.
"""

from __future__ import annotations

import argparse
import json
import math
import os
import signal
import sys
import time
from pathlib import Path

DEFAULT_OUTPUT = Path("/tmp/pumpkin_live_state.json")
DEFAULT_WORLD = "/Users/yuki/foundry/pumpkin-server/JOIN THIS WORLD"
DEFAULT_SEED = 1234567890123456789


def compute_yaw_degrees(dx: float, dz: float) -> float:
    """Convert movement vector (dx, dz) to Minecraft yaw in degrees [-180, 180)."""
    # In Minecraft: yaw 0 = +Z (south), 90 = -X (west), 180/-180 = -Z (north), -90 = +X (east).
    yaw = math.degrees(math.atan2(-dx, dz))
    return round(yaw, 2)


def build_snapshot(t: float, world_path: str, seed: int) -> dict:
    # Player 1: Orbiting around origin in overworld
    angle1 = t * 0.15
    radius1 = 180.0
    x1 = radius1 * math.cos(angle1)
    z1 = radius1 * math.sin(angle1)
    y1 = 68.0 + 14.0 * math.sin(angle1 * 2.0)
    yaw1 = compute_yaw_degrees(-math.sin(angle1), math.cos(angle1))

    # Player 2: Figure-eight scouting path in overworld
    angle2 = t * 0.10 + 1.2
    x2 = 240.0 * math.sin(angle2)
    z2 = 140.0 * math.sin(angle2 * 2.0) - 220.0
    y2 = 72.0 + 8.0 * math.cos(angle2)
    dx2 = 240.0 * math.cos(angle2)
    dz2 = 280.0 * math.cos(angle2 * 2.0)
    yaw2 = compute_yaw_degrees(dx2, dz2)

    # Player 3: Exploring the nether
    angle3 = t * 0.12
    x3 = 90.0 * math.cos(angle3) - 45.0
    z3 = 90.0 * math.sin(angle3) + 60.0
    y3 = 54.0 + 6.0 * math.sin(angle3 * 1.5)
    yaw3 = compute_yaw_degrees(-math.sin(angle3), math.cos(angle3))

    return {
        "updated_at": int(time.time()),
        "world_path": world_path,
        "seed": seed,
        "players": [
            {
                "uuid": "550e8400-e29b-41d4-a716-446655440000",
                "name": "Steve",
                "dimension": "overworld",
                "x": round(x1, 2),
                "y": round(y1, 2),
                "z": round(z1, 2),
                "yaw": yaw1,
            },
            {
                "uuid": "550e8400-e29b-41d4-a716-446655440001",
                "name": "Alex",
                "dimension": "overworld",
                "x": round(x2, 2),
                "y": round(y2, 2),
                "z": round(z2, 2),
                "yaw": yaw2,
            },
            {
                "uuid": "550e8400-e29b-41d4-a716-446655440002",
                "name": "BlazeRunner",
                "dimension": "nether",
                "x": round(x3, 2),
                "y": round(y3, 2),
                "z": round(z3, 2),
                "yaw": yaw3,
            },
        ],
    }


def write_atomic(output_path: Path, payload: dict) -> None:
    output_path.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = output_path.with_suffix(".tmp")
    encoded = json.dumps(payload, indent=2) + "\n"
    with open(tmp_path, "w", encoding="utf-8") as fh:
        fh.write(encoded)
        fh.flush()
        os.fsync(fh.fileno())
    os.replace(tmp_path, output_path)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Generate mock /tmp/pumpkin_live_state.json snapshots for Strata."
    )
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT, help="Output JSON path")
    parser.add_argument("--world", type=str, default=DEFAULT_WORLD, help="World directory path")
    parser.add_argument("--seed", type=int, default=DEFAULT_SEED, help="World seed (int64)")
    parser.add_argument("--interval", type=float, default=1.0, help="Update interval in seconds")
    parser.add_argument("--once", action="store_true", help="Write one snapshot and exit")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    running = True

    def handle_signal(_signum: int, _frame: object) -> None:
        nonlocal running
        running = False

    signal.signal(signal.SIGINT, handle_signal)
    signal.signal(signal.SIGTERM, handle_signal)

    start = time.monotonic()
    while running:
        elapsed = time.monotonic() - start
        snapshot = build_snapshot(elapsed, args.world, args.seed)
        write_atomic(args.output, snapshot)
        if args.once:
            print(f"Wrote single snapshot to {args.output}")
            return 0
        time.sleep(max(0.05, args.interval))

    print("\nStopped mock live-state generator.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
