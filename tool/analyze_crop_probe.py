#!/usr/bin/env python3
"""Compare painted crop-frame movement with touch movement from crop probes."""

from __future__ import annotations

import argparse
import bisect
import re
from dataclasses import dataclass
from pathlib import Path

PROBE_RE = re.compile(r"\[crop-probe\]\s+(\d+)\s+([\w-]+)\s*(.*)")
RECT_RE = re.compile(
    r"Rect\.fromLTRB\(([-\d.]+),\s*([-\d.]+),\s*([-\d.]+),\s*([-\d.]+)\)"
)
SIZE_RE = re.compile(r"Size\(([-\d.]+),\s*([-\d.]+)\)")
VECTOR_RE = re.compile(r"\[([-\d.]+),\s*([-\d.]+),\s*([-\d.]+)\]")
OFFSET_RE = re.compile(r"Offset\(([-\d.]+),\s*([-\d.]+)\)")
IMAGE_RE = re.compile(r"image=(\d+)x(\d+)")
TOTAL_RE = re.compile(r"total=([-\d.]+).*build=([-\d.]+).*raster=([-\d.]+)")


@dataclass(frozen=True)
class Gesture:
    time_us: int
    translation_y: float
    focal_y: float
    focal_delta_y: float
    source_top: float


@dataclass(frozen=True)
class Paint:
    time_us: int
    source_top: float
    frame_width: float
    frame_height: float
    image_width: int
    image_height: int

    @property
    def display_scale(self) -> float:
        """Logical screen pixels occupied by one source-image pixel."""
        return max(
            self.frame_width / self.image_width,
            self.frame_height / self.image_height,
        )


def _rect_top(text: str) -> float | None:
    match = RECT_RE.search(text)
    return float(match.group(2)) if match else None


def parse(path: Path) -> tuple[list[Gesture], list[Paint], list[tuple[int, float, float, float]]]:
    gestures: list[Gesture] = []
    paints: list[Paint] = []
    frames: list[tuple[int, float, float, float]] = []
    for line in path.read_text(errors="replace").splitlines():
        probe = PROBE_RE.search(line)
        if not probe:
            continue
        time_us = int(probe.group(1))
        event = probe.group(2)
        details = probe.group(3)

        if event == "gesture-update":
            translation = VECTOR_RE.search(details)
            focal = OFFSET_RE.search(details)
            focal_delta = re.search(r"focalDelta=Offset\(([-\d.]+),\s*([-\d.]+)\)", details)
            source_top = _rect_top(details)
            if translation and focal and focal_delta and source_top is not None:
                gestures.append(
                    Gesture(
                        time_us=time_us,
                        translation_y=float(translation.group(2)),
                        focal_y=float(focal.group(2)),
                        focal_delta_y=float(focal_delta.group(2)),
                        source_top=source_top,
                    )
                )
        elif event == "painter":
            size = SIZE_RE.search(details)
            image = IMAGE_RE.search(details)
            source_top = _rect_top(details)
            if size and image and source_top is not None:
                paints.append(
                    Paint(
                        time_us=time_us,
                        source_top=source_top,
                        frame_width=float(size.group(1)),
                        frame_height=float(size.group(2)),
                        image_width=int(image.group(1)),
                        image_height=int(image.group(2)),
                    )
                )
        elif event == "frame":
            timing = TOTAL_RE.search(details)
            if timing:
                frames.append(
                    (
                        time_us,
                        float(timing.group(1)),
                        float(timing.group(2)),
                        float(timing.group(3)),
                    )
                )
    return gestures, paints, frames


def analyze(gestures: list[Gesture], paints: list[Paint], threshold: float) -> list[dict[str, float | str]]:
    gesture_times = [gesture.time_us for gesture in gestures]
    rows: list[dict[str, float | str]] = []
    previous_paint: Paint | None = None
    previous_gesture_index: int | None = None
    previous_screen_dy: float | None = None
    previous_hand_dy: float | None = None

    for paint in paints:
        current_gesture_index = bisect.bisect_right(gesture_times, paint.time_us) - 1
        if previous_paint is None or current_gesture_index < 0 or previous_gesture_index is None:
            previous_paint = paint
            previous_gesture_index = current_gesture_index
            continue

        current_gesture = gestures[current_gesture_index]
        previous_gesture = gestures[previous_gesture_index]
        hand_dy = sum(
            gesture.focal_delta_y
            for gesture in gestures[previous_gesture_index + 1 : current_gesture_index + 1]
        )
        matrix_dy = current_gesture.translation_y - previous_gesture.translation_y
        source_dy = paint.source_top - previous_paint.source_top
        screen_dy = -source_dy * paint.display_scale
        frame_gap_ms = (paint.time_us - previous_paint.time_us) / 1000
        direction_reversed = (
            previous_screen_dy is not None
            and abs(screen_dy) >= threshold
            and abs(previous_screen_dy) >= threshold
            and screen_dy * previous_screen_dy < 0
            and abs(hand_dy) > 0.05
            and previous_hand_dy is not None
            and hand_dy * previous_hand_dy > 0
        )
        rows.append(
            {
                "time_ms": paint.time_us / 1000,
                "gap_ms": frame_gap_ms,
                "hand_dy": hand_dy,
                "matrix_dy": matrix_dy,
                "source_dy": source_dy,
                "screen_dy": screen_dy,
                "residual": screen_dy - matrix_dy,
                "direction_reversed": direction_reversed,
            }
        )
        previous_screen_dy = screen_dy
        previous_hand_dy = hand_dy
        previous_paint = paint
        previous_gesture_index = current_gesture_index
    return rows


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("log", type=Path)
    parser.add_argument("--threshold", type=float, default=0.2)
    parser.add_argument("--tail", type=int, default=60)
    parser.add_argument("--all", action="store_true")
    args = parser.parse_args()

    gestures, paints, frames = parse(args.log)
    rows = analyze(gestures, paints, args.threshold)
    shown = rows if args.all else rows[-args.tail :]
    print(
        f"gestures={len(gestures)} painted_frames={len(paints)} "
        f"compared_frames={len(rows)}"
    )
    print(
        "relative_ms  gap_ms  hand_dy  matrix_dy  source_dy  screen_dy  residual  flag"
    )
    for row in shown:
        print(
            f"{row['time_ms'] % 100000:9.3f}  "
            f"{row['gap_ms']:6.2f}  "
            f"{row['hand_dy']:7.2f}  "
            f"{row['matrix_dy']:9.2f}  "
            f"{row['source_dy']:9.2f}  "
            f"{row['screen_dy']:9.2f}  "
            f"{row['residual']:8.2f}  "
            f"{'REVERSE' if row['direction_reversed'] else ''}"
        )

    reversals = sum(bool(row["direction_reversed"]) for row in rows)
    long_gaps = sum(float(row["gap_ms"]) > 20 for row in rows)
    print(f"reversals={reversals} frame_gaps_over_20ms={long_gaps}")
    if frames:
        slowest = max(frames, key=lambda frame: frame[1])
        print(
            "slowest_flutter_frame "
            f"total={slowest[1]:.2f}ms build={slowest[2]:.2f}ms raster={slowest[3]:.2f}ms"
        )


if __name__ == "__main__":
    main()
