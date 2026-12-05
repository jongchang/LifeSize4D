#!/usr/bin/env python3
"""Plot LifeSize4D tracking-hold console logs (tracking state, object X/Z, floor height).

Parses Xcode console logs containing `[LifeSize4D]` lines (or plain unprefixed lines)
for `tracking:`, `placement:`, and `frame` records. Requires matplotlib for PNG output.
"""

import argparse
from dataclasses import dataclass
from math import isfinite
from pathlib import Path
import re

TRACKING_RE = re.compile(
    r"^tracking:\s+(tracked|limited|noAnchor|notSupported)(?:\s+(.*))?$"
)
PLACEMENT_RE = re.compile(
    r"^placement:\s+variant\s+(\S+)\s+\|\s+"
    r"object\s+\(\s*([+-]?\d+(?:\.\d+)?)\s*,\s*([+-]?\d+(?:\.\d+)?)\s*,\s*([+-]?\d+(?:\.\d+)?)\s*\)\s+"
    r"yaw\s+([+-]?\d+(?:\.\d+)?)°.*?\|\s+"
    r"floor\s+y\s+([+-]?\d+(?:\.\d+)?)\s+\(([^)]+)\).*?\|\s+"
    r"frame\s+(\d+)\b(.*)$"
)
FRAME_RE = re.compile(
    r"^frame\s+(\d+)\s+\|.*?\|\s+"
    r"floor\s+([+-]?\d+(?:\.\d+)?)\s+\(([^)]+)\)"
    r"(?:\s+planes\s+(\d+)\s+meshes\s+(\d+))?.*?\|\s+"
    r"head\s+\([^)]+\)\s+(\S+)"
)

STATE_LEVEL = {
    "tracked": 2,
    "limited": 1,
    "noAnchor": 0,
    "notSupported": 1,
}

HOLD_STATES = {"limited", "noAnchor"}
PREFIX = "[LifeSize4D] "


@dataclass(frozen=True)
class TrackingEvent:
    line_no: int
    frame: int
    state: str
    note: str


@dataclass(frozen=True)
class PlacementSample:
    line_no: int
    frame: int
    variant: str
    x: float
    y: float
    z: float
    yaw_deg: float
    floor_y: float
    floor_source: str
    tail: str


@dataclass(frozen=True)
class FloorSample:
    line_no: int
    frame: int
    floor_y: float
    floor_source: str
    origin: str  # "placement" or "frame"


@dataclass(frozen=True)
class HoldInterval:
    index: int
    state: str
    start_frame: int
    end_frame: int
    recovered: bool
    recovery_placement: PlacementSample | None
    return_frame: int | None
    return_floor_y: float | None
    spike_frames: int | None


@dataclass(frozen=True)
class TrackingLogData:
    source_name: str
    tracking_events: list[TrackingEvent]
    placements: list[PlacementSample]
    floor_samples: list[FloorSample]
    holds: list[HoldInterval]
    max_frame: int


def normalize_line(raw: str) -> str:
    stripped = raw.strip()
    if stripped.startswith(PREFIX):
        return stripped[len(PREFIX):].strip()
    return stripped


def deduplicate_app_lines(lines: list[str]) -> list[tuple[int, str]]:
    """Return (1-based line_no, normalized message) without Xcode dual-print duplicates."""
    result: list[tuple[int, str]] = []
    prev_msg: str | None = None
    for idx, raw in enumerate(lines, start=1):
        msg = normalize_line(raw)
        if not msg:
            continue
        if not (
            msg.startswith("tracking:")
            or msg.startswith("placement:")
            or msg.startswith("frame ")
        ):
            continue
        if msg == prev_msg:
            continue
        prev_msg = msg
        result.append((idx, msg))
    return result


def parse_tracking_log(path: Path, spike_threshold_m: float = 0.10) -> TrackingLogData:
    raw_lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    app_lines = deduplicate_app_lines(raw_lines)

    raw_records: list[tuple[str, int, object]] = []
    for line_no, msg in app_lines:
        m_track = TRACKING_RE.match(msg)
        if m_track:
            note = re.sub(r"^[—-]+\s*", "", (m_track.group(2) or "").strip())
            raw_records.append(("tracking", line_no, (m_track.group(1), note)))
            continue
        m_place = PLACEMENT_RE.match(msg)
        if m_place:
            sample = PlacementSample(
                line_no=line_no,
                frame=int(m_place.group(8)),
                variant=m_place.group(1),
                x=float(m_place.group(2)),
                y=float(m_place.group(3)),
                z=float(m_place.group(4)),
                yaw_deg=float(m_place.group(5)),
                floor_y=float(m_place.group(6)),
                floor_source=m_place.group(7).strip(),
                tail=m_place.group(9).strip(),
            )
            raw_records.append(("placement", line_no, sample))
            continue
        m_frame = FRAME_RE.match(msg)
        if m_frame:
            fs = FloorSample(
                line_no=line_no,
                frame=int(m_frame.group(1)),
                floor_y=float(m_frame.group(2)),
                floor_source=m_frame.group(3).strip(),
                origin="frame",
            )
            raw_records.append(("frame", line_no, fs))

    tracking_events: list[TrackingEvent] = []
    placements: list[PlacementSample] = []
    floor_samples: list[FloorSample] = []

    last_frame = 0
    max_frame = 0
    for idx, (kind, line_no, payload) in enumerate(raw_records):
        if kind == "placement":
            assert isinstance(payload, PlacementSample)
            last_frame = max(last_frame, payload.frame)
            max_frame = max(max_frame, payload.frame)
            placements.append(payload)
            floor_samples.append(
                FloorSample(
                    line_no=payload.line_no,
                    frame=payload.frame,
                    floor_y=payload.floor_y,
                    floor_source=payload.floor_source,
                    origin="placement",
                )
            )
        elif kind == "frame":
            assert isinstance(payload, FloorSample)
            last_frame = max(last_frame, payload.frame)
            max_frame = max(max_frame, payload.frame)
            floor_samples.append(payload)
        elif kind == "tracking":
            state, note = payload  # type: ignore[misc]
            frame_for_event = last_frame
            # If recovering to `tracked` and the very next record is a placement,
            # use that recovery placement's exact frame number.
            if state == "tracked" and idx + 1 < len(raw_records):
                next_kind, _, next_payload = raw_records[idx + 1]
                if next_kind == "placement":
                    assert isinstance(next_payload, PlacementSample)
                    frame_for_event = next_payload.frame
            max_frame = max(max_frame, frame_for_event)
            tracking_events.append(
                TrackingEvent(line_no=line_no, frame=frame_for_event, state=state, note=note)
            )

    if not tracking_events and not placements and not floor_samples:
        raise ValueError(f"{path}: no tracking, placement, or frame lines found")

    floor_samples.sort(key=lambda s: (s.frame, s.line_no))
    placements.sort(key=lambda s: (s.frame, s.line_no))

    holds: list[HoldInterval] = []
    open_hold: TrackingEvent | None = None
    for idx, ev in enumerate(tracking_events):
        if ev.state in HOLD_STATES and open_hold is None:
            open_hold = ev
        elif ev.state == "tracked" and open_hold is not None:
            next_track_line = (
                tracking_events[idx + 1].line_no
                if idx + 1 < len(tracking_events)
                else None
            )
            rec_placement = next(
                (
                    p for p in placements
                    if p.line_no > ev.line_no
                    and p.frame >= ev.frame
                    and (next_track_line is None or p.line_no < next_track_line)
                ),
                None,
            )
            end_frame = rec_placement.frame if rec_placement is not None else max(ev.frame, open_hold.frame)
            # Check for a floor height spike immediately at recovery and when it settles.
            return_frame: int | None = None
            return_floor_y: float | None = None
            spike_frames: int | None = None
            if rec_placement is not None:
                prior_floors = [f.floor_y for f in floor_samples if f.frame <= open_hold.frame]
                baseline_y = prior_floors[-1] if prior_floors else 0.0
                if abs(rec_placement.floor_y - baseline_y) >= spike_threshold_m:
                    for fs in floor_samples:
                        if fs.frame > rec_placement.frame and abs(fs.floor_y - baseline_y) < spike_threshold_m:
                            return_frame = fs.frame
                            return_floor_y = fs.floor_y
                            spike_frames = fs.frame - rec_placement.frame
                            break
            holds.append(
                HoldInterval(
                    index=len(holds) + 1,
                    state=open_hold.state,
                    start_frame=open_hold.frame,
                    end_frame=end_frame,
                    recovered=True,
                    recovery_placement=rec_placement,
                    return_frame=return_frame,
                    return_floor_y=return_floor_y,
                    spike_frames=spike_frames,
                )
            )
            open_hold = None

    if open_hold is not None:
        holds.append(
            HoldInterval(
                index=len(holds) + 1,
                state=open_hold.state,
                start_frame=open_hold.frame,
                end_frame=max(max_frame, open_hold.frame),
                recovered=False,
                recovery_placement=None,
                return_frame=None,
                return_floor_y=None,
                spike_frames=None,
            )
        )

    return TrackingLogData(
        source_name=path.name,
        tracking_events=tracking_events,
        placements=placements,
        floor_samples=floor_samples,
        holds=holds,
        max_frame=max_frame,
    )


def render_summary(data: TrackingLogData, hz: float) -> str:
    recovered = [h for h in data.holds if h.recovered]
    trailing = [h for h in data.holds if not h.recovered]
    no_anchor_rec = sum(1 for h in recovered if h.state == "noAnchor")
    limited_rec = sum(1 for h in recovered if h.state == "limited")

    rec_placements = [h.recovery_placement for h in recovered if h.recovery_placement is not None]
    lines = [
        "# Tracking hold & floor recovery timeline summary",
        "",
        f"- 원본 콘솔 로그: `{data.source_name}` (전체 로그는 git 제외, 요약과 그래프만 저장)",
        f"- 타임라인 범위: frame 0 .. {data.max_frame} (약 {data.max_frame / hz:.1f} s, {hz:g} Hz 기준)",
        f"- 회복 완료된 추적 보류 구간: **{len(recovered)}회** (`noAnchor` {no_anchor_rec}회, `limited` {limited_rec}회)",
    ]
    if trailing:
        trail_frames = ", ".join(f"frame {h.start_frame} ({h.state})" for h in trailing)
        lines.append(f"- 세션 종료 시 미회복 보류: {len(trailing)}건 ({trail_frames})")
    if rec_placements:
        xs = [p.x for p in rec_placements]
        zs = [p.z for p in rec_placements]
        yaws = [p.yaw_deg for p in rec_placements]
        lines.append(
            f"- 회복 시 오브젝트 수평 위치·방향 ({len(rec_placements)}회): "
            f"X {min(xs):.2f}..{max(xs):.2f} m, Z {min(zs):.2f}..{max(zs):.2f} m, "
            f"yaw {min(yaws):.1f}..{max(yaws):.1f}°"
        )
        non_spike_floors = [
            h.recovery_placement.floor_y
            for h in recovered
            if h.recovery_placement is not None and h.spike_frames is None
        ]
        if non_spike_floors:
            lines.append(
                f"- 정상 회복 바닥 높이 ({len(non_spike_floors)}회): "
                f"{min(non_spike_floors):+.3f} .. {max(non_spike_floors):+.3f} m"
            )

    lines.extend([
        "",
        "## 추적 보류 및 회복 기록",
        "",
        "| # | State | Last frame before hold | Recovery frame | Est. time (s) | Object (X, Z) m | Yaw (°) | Recovery floor y (m) | Floor spike note |",
        "| ---: | --- | ---: | ---: | ---: | --- | ---: | ---: | --- |",
    ])
    for hold in data.holds:
        if not hold.recovered:
            lines.append(
                f"| {hold.index} | `{hold.state}` | {hold.start_frame} | — | {hold.start_frame / hz:.1f} | — | — | — | 세션 종료(미회복) |"
            )
            continue
        p = hold.recovery_placement
        pos_str = f"({p.x:.2f}, {p.z:.2f})" if p else "—"
        yaw_str = f"{p.yaw_deg:.1f}" if p else "—"
        fy_str = f"{p.floor_y:+.3f}" if p else "—"
        if p is None:
            spike_note = "회복 배치 미확인"
        elif hold.spike_frames is not None and hold.return_frame is not None and hold.return_floor_y is not None:
            spike_note = (
                f"튐 {p.floor_y:+.3f} m → frame {hold.return_frame}에서 "
                f"{hold.return_floor_y:+.3f} m 복귀 ({hold.spike_frames}프레임, 약 {hold.spike_frames / hz:.2f} s)"
            )
        else:
            spike_note = "—"
        lines.append(
            f"| {hold.index} | `{hold.state}` | {hold.start_frame} | {hold.end_frame} | "
            f"{hold.end_frame / hz:.1f} | {pos_str} | {yaw_str} | {fy_str} | {spike_note} |"
        )

    return "\n".join(lines) + "\n"


def render_plot(data: TrackingLogData, hz: float, output_dir: Path) -> Path:
    import matplotlib

    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    from matplotlib.patches import Patch

    fig, axes = plt.subplots(
        3, 1, figsize=(12.0, 7.6), sharex=True,
        gridspec_kw={"height_ratios": [1.05, 1.35, 1.55]},
        layout="constrained",
    )
    ax_state, ax_xz, ax_floor = axes

    t_max = max(data.max_frame / hz, 1.0)
    recovered = [h for h in data.holds if h.recovered]
    trailing = [h for h in data.holds if not h.recovered]

    # Shared shaded vertical bands across all three panels for hold intervals.
    min_band_s = max(t_max * 0.004, 0.35)
    for hold in data.holds:
        t0 = hold.start_frame / hz
        t1 = max(hold.end_frame / hz, t0 + min_band_s)
        band_color = "#d64541" if hold.state == "noAnchor" else "#e08e0b"
        alpha = 0.16 if hold.recovered else 0.10
        for ax in axes:
            ax.axvspan(t0, t1, color=band_color, alpha=alpha, linewidth=0, zorder=1)

    # Panel 1: tracking: state timeline.
    state_t: list[float] = []
    state_v: list[int] = []
    if data.tracking_events:
        for ev in data.tracking_events:
            state_t.append(ev.frame / hz)
            state_v.append(STATE_LEVEL.get(ev.state, 1))
        state_t.append(t_max)
        state_v.append(state_v[-1])
        ax_state.step(state_t, state_v, where="post", color="#1c7c6c", linewidth=1.8, zorder=3)
    for hold in recovered:
        t_mid = (hold.start_frame + hold.end_frame) / (2.0 * hz)
        y_lvl = STATE_LEVEL.get(hold.state, 0)
        ax_state.scatter([t_mid], [y_lvl], color="#c0392b" if hold.state == "noAnchor" else "#d9822b", s=28, zorder=4)
        ax_state.text(
            t_mid, y_lvl + 0.34, str(hold.index),
            ha="center", va="bottom", fontsize=7.8, fontweight="bold", color="#922b21",
            bbox={"facecolor": "white", "alpha": 0.85, "edgecolor": "none", "pad": 0.6},
            zorder=5,
        )
    for hold in trailing:
        t0 = hold.start_frame / hz
        ax_state.text(
            t0 - t_max * 0.006, 0.24, "end",
            ha="right", va="bottom", fontsize=7.5, color="#7f8c8d",
        )

    no_anchor_n = sum(1 for h in recovered if h.state == "noAnchor")
    limited_n = sum(1 for h in recovered if h.state == "limited")
    ax_state.set_yticks([0, 1, 2])
    ax_state.set_yticklabels(["noAnchor", "limited", "tracked"])
    ax_state.set_ylim(-0.45, 2.55)
    ax_state.grid(axis="y", linestyle=":", alpha=0.4)
    ax_state.set_title(
        f"1. ARKit tracking state (recovered holds: {len(recovered)} — noAnchor: {no_anchor_n}, limited: {limited_n})"
    )
    legend_handles = [
        Patch(facecolor="#d64541", alpha=0.25, label="noAnchor hold"),
    ]
    if any(h.state == "limited" for h in data.holds):
        legend_handles.append(Patch(facecolor="#e08e0b", alpha=0.25, label="limited hold"))
    ax_state.legend(handles=legend_handles, loc="lower left", frameon=True, fontsize=8.5)

    # Panel 2: Penguin world X and Z (m).
    if data.placements:
        px_t = [p.frame / hz for p in data.placements] + [t_max]
        px_v = [p.x for p in data.placements] + [data.placements[-1].x]
        pz_v = [p.z for p in data.placements] + [data.placements[-1].z]
        ax_xz.step(px_t, px_v, where="post", color="#1e5799", linewidth=1.8, label="Object X (m)", zorder=3)
        ax_xz.step(px_t, pz_v, where="post", color="#c2591a", linewidth=1.8, label="Object Z (m)", zorder=3)
        ax_xz.scatter([p.frame / hz for p in data.placements], [p.x for p in data.placements],
                      color="#1e5799", s=22, zorder=4)
        ax_xz.scatter([p.frame / hz for p in data.placements], [p.z for p in data.placements],
                      color="#c2591a", s=22, zorder=4)

        rec_placements = [h.recovery_placement for h in recovered if h.recovery_placement is not None]
        if rec_placements:
            xs = [p.x for p in rec_placements]
            zs = [p.z for p in rec_placements]
            yaws = [p.yaw_deg for p in rec_placements]
            if max(xs) - min(xs) < 0.015 and max(zs) - min(zs) < 0.015:
                note = f"All {len(rec_placements)} recoveries steady: X = {xs[0]:.2f} m, Z = {zs[0]:.2f} m, yaw = {yaws[0]:.1f}°"
            else:
                note = f"{len(rec_placements)} recoveries: X {min(xs):.2f}..{max(xs):.2f}, Z {min(zs):.2f}..{max(zs):.2f} m"
            ax_xz.text(
                0.985, 0.50, note,
                transform=ax_xz.transAxes, ha="right", va="center", fontsize=8.8,
                bbox={"facecolor": "white", "alpha": 0.9, "edgecolor": "#cccccc", "pad": 3.5},
                zorder=5,
            )
    ax_xz.axhline(0.0, color="0.5", linewidth=0.7, linestyle=":")
    ax_xz.set_ylabel("World X / Z (m)")
    ax_xz.set_title("2. Penguin horizontal placement (world X, Z)")
    ax_xz.grid(axis="y", linestyle=":", alpha=0.4)
    ax_xz.legend(loc="center left", bbox_to_anchor=(0.14, 0.50), frameon=True, fontsize=8.5)

    # Panel 3: Floor height y (m) with spike callout.
    if data.floor_samples:
        ft = [s.frame / hz for s in data.floor_samples] + [t_max]
        fy = [s.floor_y for s in data.floor_samples] + [data.floor_samples[-1].floor_y]
        ax_floor.step(ft, fy, where="post", color="#2c3e50", linewidth=1.6, label="Applied floor y (m)", zorder=3)
        rec_pts = [
            (h.recovery_placement.frame / hz, h.recovery_placement.floor_y, h)
            for h in recovered
            if h.recovery_placement is not None
        ]
        normal_pts = [pt for pt in rec_pts if pt[2].spike_frames is None]
        spike_pts = [pt for pt in rec_pts if pt[2].spike_frames is not None]
        if normal_pts:
            ax_floor.scatter(
                [pt[0] for pt in normal_pts],
                [pt[1] for pt in normal_pts],
                color="#1c7c6c",
                s=34, zorder=4, label="Recovery floor y (normal)",
            )
        if spike_pts:
            ax_floor.scatter(
                [pt[0] for pt in spike_pts],
                [pt[1] for pt in spike_pts],
                color="#c0392b",
                s=40, zorder=5, label="Recovery floor y (spike)",
            )
        ax_floor.axhspan(-0.03, 0.03, color="#1c7c6c", alpha=0.10, zorder=1, label="±3 cm band")
        ax_floor.axhline(0.0, color="0.5", linewidth=0.7, linestyle=":")

        for hold in recovered:
            if hold.spike_frames is not None and hold.recovery_placement is not None:
                t_spike = hold.recovery_placement.frame / hz
                y_spike = hold.recovery_placement.floor_y
                dur_s = hold.spike_frames / hz
                ret_y = hold.return_floor_y if hold.return_floor_y is not None else 0.0
                # Place annotation to the left if spike is past midpoint, else right.
                offset_x = -t_max * 0.24 if t_spike > t_max * 0.52 else t_max * 0.07
                ax_floor.annotate(
                    f"Recovery #{hold.index} floor spike: {y_spike:.3f} m\n"
                    f"(~{dur_s:.1f} s / {hold.spike_frames} frames → {ret_y:.3f} m)",
                    xy=(t_spike, y_spike),
                    xytext=(max(2.0, min(t_max - 2.0, t_spike + offset_x)), y_spike * 0.80),
                    fontsize=8.8,
                    fontweight="bold",
                    color="#922b21",
                    bbox={"facecolor": "#fff5f5", "edgecolor": "#c0392b", "alpha": 0.95, "pad": 3.5},
                    arrowprops={"arrowstyle": "->", "color": "#c0392b", "linewidth": 1.3},
                    zorder=6,
                )

        max_y = max(max(fy), 0.10)
        min_y = min(min(fy), -0.08)
        ax_floor.set_ylim(min_y - 0.06, max_y + max(0.14, max_y * 0.18))

    ax_floor.set_ylabel("Floor height y (m)")
    ax_floor.set_xlabel(f"Elapsed time (s, frame / {hz:g} Hz)")
    ax_floor.set_title("3. Detected floor height (y)")
    ax_floor.grid(axis="y", linestyle=":", alpha=0.4)
    ax_floor.legend(loc="upper left", frameon=True, fontsize=8.5)
    ax_floor.set_xlim(-t_max * 0.01, t_max * 1.02)

    # Secondary top x-axis in frame numbers.
    sec_ax = ax_state.secondary_xaxis(
        "top", functions=(lambda sec: sec * hz, lambda frame: frame / hz)
    )
    sec_ax.set_xlabel("Frame number")

    out_path = output_dir / "tracking_timeline.png"
    fig.savefig(out_path, dpi=160)
    plt.close(fig)
    return out_path


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path, help="Console log file (e.g. R3_console.txt)")
    parser.add_argument(
        "--out",
        type=Path,
        default=Path("out/tracking-analysis"),
        help="Output directory (default: out/tracking-analysis)",
    )
    parser.add_argument(
        "--hz",
        type=float,
        default=90.0,
        help="Nominal frame rate used to convert frame numbers to seconds (default: 90.0)",
    )
    parser.add_argument(
        "--no-plot",
        action="store_true",
        help="Write tracking_summary.md only and skip PNG generation",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    if not isfinite(args.hz) or args.hz <= 0:
        parser.error("--hz must be positive and finite")

    try:
        data = parse_tracking_log(args.log)
    except (OSError, ValueError) as error:
        parser.error(str(error))

    try:
        args.out.mkdir(parents=True, exist_ok=True)
        (args.out / "tracking_summary.md").write_text(
            render_summary(data, args.hz), encoding="utf-8"
        )
        if not args.no_plot:
            render_plot(data, args.hz, args.out)
    except ModuleNotFoundError as error:
        parser.exit(1, f"{error}. Install matplotlib with python3 -m pip install matplotlib (or pass --no-plot).\n")
    except OSError as error:
        parser.exit(1, f"{error}\n")

    if args.no_plot:
        print(f"Wrote tracking_summary.md to {args.out}")
    else:
        print(f"Wrote tracking_summary.md and tracking_timeline.png to {args.out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
