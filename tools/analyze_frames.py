#!/usr/bin/env python3
"""Summarize LifeSize4D frame CSVs. Requires matplotlib for PNG output."""

import argparse
import csv
from dataclasses import dataclass
from math import isfinite
from pathlib import Path


@dataclass
class Run:
    path: Path
    metadata: dict
    intervals_ms: list
    gpu_ms: list
    frame_count: int
    command_count: int | None

    @property
    def condition(self):
        tags = {key_name(key): value for key, value in self.metadata.items()}
        for key in ("condition", "configuration", "variant"):
            if key in tags:
                return tags[key]
        depth = tags.get("depthpass", "").lower()
        cull = tags.get("depthcull", tags.get("culling", "")).lower()
        if depth in ("off", "false", "0"):
            return "A"
        if depth in ("on", "true", "1"):
            if cull in ("on", "true", "1"):
                return "C"
            if cull in ("off", "false", "0"):
                return "B"
            return "Depth on"
        return "—"


def key_name(name):
    return "".join(ch.lower() for ch in name if ch.isalnum())


def find_column(columns, *names):
    return next((columns[key_name(name)] for name in names if key_name(name) in columns), None)


def read_metadata(line, metadata):
    for item in next(csv.reader([line.lstrip()[1:].strip()]), []):
        separator = "=" if "=" in item else ":"
        key, _, value = item.partition(separator)
        if value.strip():
            metadata[key.strip()] = value.strip()


def number(value, name):
    if value is None or value.strip().lower() in ("", "na", "n/a", "nan", "null", "-"):
        return None
    parsed = float(value)
    if not isfinite(parsed) or parsed < 0:
        raise ValueError(f"{name} must be finite and non-negative: {value!r}")
    return parsed


def read_run(path):
    with path.open(encoding="utf-8-sig", newline="") as source:
        metadata = {}
        for line in source:
            if line.lstrip().startswith("#"):
                read_metadata(line, metadata)
            elif line.strip():
                break
        else:
            raise ValueError("missing CSV header")

        headers = next(csv.reader([line]))
        columns = {key_name(column): column for column in headers}
        if len(columns) != len(headers):
            raise ValueError("duplicate CSV column")
        frame = find_column(columns, "frameID", "frameIndex")
        interval = find_column(columns, "intervalMs", "frameIntervalMs", "frameDeltaMs")
        command = find_column(columns, "commandBufferID")
        start = find_column(columns, "gpuStartS", "gpuStart", "gpuStartTime")
        end = find_column(columns, "gpuEndS", "gpuEnd", "gpuEndTime")
        duration = find_column(columns, "gpuMs", "gpuTimeMs", "gpuDurationMs")
        if not frame or not interval:
            raise ValueError("expected frameID and intervalMs columns")
        if not duration and not (start and end):
            raise ValueError("expected gpuMs or gpuStartS and gpuEndS columns")

        frame_samples = {}
        gpu_samples = {}
        commands = set()
        rows = csv.DictReader(source, fieldnames=headers)
        for row in rows:
            try:
                if None in row or any(value is None for value in row.values()):
                    raise ValueError("row does not match CSV header")
                frame_id = row[frame].strip()
                if not frame_id:
                    raise ValueError("missing frameID")
                interval_ms = number(row[interval], interval)
                previous_interval = frame_samples.setdefault(frame_id, None)
                if interval_ms:
                    if previous_interval is not None and interval_ms != previous_interval:
                        raise ValueError(f"conflicting intervals for frame {frame_id}")
                    frame_samples[frame_id] = interval_ms

                command_id = row[command].strip() if command else ""
                stamp_start = number(row[start], start) if start else None
                stamp_end = number(row[end], end) if end else None
                gpu_ms = number(row[duration], duration) if duration else None
                if gpu_ms is None and stamp_start and stamp_end and stamp_end > stamp_start:
                    gpu_ms = (stamp_end - stamp_start) * 1000
                if command_id:
                    commands.add((frame_id, command_id))
                if gpu_ms:
                    if command_id:
                        key = (frame_id, command_id)
                    elif stamp_start and stamp_end:
                        key = (frame_id, stamp_start, stamp_end)
                    else:
                        key = (frame_id, rows.line_num)
                    previous_gpu = gpu_samples.setdefault(key, gpu_ms)
                    if abs(previous_gpu - gpu_ms) > 1e-6:
                        raise ValueError(f"conflicting GPU timings for frame {frame_id}, command {command_id}")
            except ValueError as error:
                raise ValueError(f"data row {rows.line_num}: {error}") from error
    if not frame_samples:
        raise ValueError("CSV contains no frame rows")
    return Run(
        path, metadata, [ms for ms in frame_samples.values() if ms is not None],
        list(gpu_samples.values()), len(frame_samples), len(commands) if command else None,
    )


def percentiles(samples):
    ordered = sorted(samples)
    if not ordered:
        return []
    result = []
    for quantile in (0.50, 0.95, 0.99):
        position = (len(ordered) - 1) * quantile
        lower = int(position)
        upper = min(lower + 1, len(ordered) - 1)
        result.append(ordered[lower] + (ordered[upper] - ordered[lower]) * (position - lower))
    return result


def markdown_cell(text):
    return str(text).replace("|", r"\|").replace("\n", " ")


def format_quantiles(samples):
    return " / ".join(f"{value:.2f}" for value in percentiles(samples)) or "—"


def summary(runs, nominal_ms, limit):
    lines = [
        "# Frame timing by run",
        "",
        f"Late interval threshold: ≥ {limit:.3f} ms (1.5 × {nominal_ms:g} ms).",
        "The denominator is the count of unique frames with a positive interval. "
        "GPU samples are per completed command buffer when IDs or timestamps are present. "
        "Percentiles use linear interpolation.",
        "",
        "| Run | Condition | Intervals / frames | Interval p50 / p95 / p99 (ms) | Late intervals | GPU samples / commands | GPU p50 / p95 / p99 (ms) |",
        "| --- | --- | ---: | ---: | ---: | ---: | ---: |",
    ]
    for index, run in enumerate(runs, start=1):
        count = len(run.intervals_ms)
        late = sum(interval >= limit for interval in run.intervals_ms)
        late_label = f"{late}/{count} ({late / count:.1%})" if count else "—"
        gpu_count = len(run.gpu_ms)
        cells = [
            f"{index}. {run.path.name}", run.condition, f"{count}/{run.frame_count}",
            format_quantiles(run.intervals_ms), late_label,
            f"{gpu_count}/{run.command_count}" if run.command_count is not None else str(gpu_count),
            format_quantiles(run.gpu_ms),
        ]
        lines.append("| " + " | ".join(map(markdown_cell, cells)) + " |")
    lines.extend(["", "## Recorded run conditions", "", "| Run | Header metadata |", "| --- | --- |"])
    for index, run in enumerate(runs, start=1):
        conditions = ", ".join(f"{key}={value}" for key, value in run.metadata.items())
        lines.append(f"| {index} | {markdown_cell(conditions or '—')} |")
    return "\n".join(lines) + "\n"


def plot(runs, limit, output):
    import matplotlib

    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    from matplotlib.ticker import MaxNLocator

    labels = [f"{index} · {run.condition}" for index, run in enumerate(runs, start=1)]
    fig, axes = plt.subplots(1, 2, figsize=(10, 4), layout="constrained")
    for ax, field, title in zip(
        axes, ("intervals_ms", "gpu_ms"), ("Frame intervals", "GPU command buffers"),
    ):
        nonempty = [(label, getattr(run, field)) for label, run in zip(labels, runs) if getattr(run, field)]
        if nonempty:
            names, samples = zip(*nonempty)
            ax.hist(samples, bins=30, label=names, histtype="step", linewidth=1.7)
        else:
            ax.text(0.5, 0.5, "No recorded samples", transform=ax.transAxes, ha="center")
        if field == "intervals_ms":
            ax.axvline(limit, color="0.3", linestyle="--", label=f"Late ≥ {limit:.3f} ms")
        if ax.get_legend_handles_labels()[0]:
            ax.legend(title="Run · Condition")
        ax.set(title=title, xlabel="Milliseconds", ylabel="Sample count")
        ax.yaxis.set_major_locator(MaxNLocator(integer=True))
    fig.savefig(output / "frame_timings.png", dpi=160)
    plt.close(fig)

    fig, axes = plt.subplots(1, 2, figsize=(10, max(3, len(runs) * 0.42 + 1.5)), layout="constrained")
    for ax, field, title in zip(
        axes, ("intervals_ms", "gpu_ms"), ("Frame interval percentiles", "GPU command percentiles"),
    ):
        for index, run in enumerate(runs):
            values = percentiles(getattr(run, field))
            if values:
                for value, mark, name, color in zip(
                    values, ("o", "s", "D"), ("p50", "p95", "p99"), ("#1e5799", "#a44c19", "#8b2f62"),
                ):
                    ax.scatter(value, index, marker=mark, facecolors="none", edgecolors=color, s=45, label=name)
        if field == "intervals_ms":
            ax.axvline(limit, color="0.3", linestyle="--", label=f"Late ≥ {limit:.3f} ms")
        handles, names = ax.get_legend_handles_labels()
        if names:
            unique = dict(zip(names, handles))
            ax.legend(unique.values(), unique.keys())
        ax.set(title=title, xlabel="Milliseconds", yticks=range(len(labels)), yticklabels=labels)
        ax.invert_yaxis()
    fig.savefig(output / "abc_comparison.png", dpi=160)
    plt.close(fig)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("csvs", type=Path, nargs="+")
    parser.add_argument("--out", type=Path, default=Path("out/frame-analysis"))
    parser.add_argument("--nominal-ms", type=float, default=11.11,
                        help="nominal frame interval in ms (default: 11.11 for 90 Hz)")
    args = parser.parse_args()
    if not isfinite(args.nominal_ms) or args.nominal_ms <= 0:
        parser.error("--nominal-ms must be positive and finite")

    runs = []
    for path in args.csvs:
        try:
            runs.append(read_run(path))
        except (OSError, ValueError, csv.Error) as error:
            parser.error(f"{path}: {error}")
    limit = 1.5 * args.nominal_ms
    try:
        args.out.mkdir(parents=True, exist_ok=True)
        plot(runs, limit, args.out)
        (args.out / "summary.md").write_text(summary(runs, args.nominal_ms, limit), encoding="utf-8")
    except ModuleNotFoundError as error:
        parser.exit(1, f"{error}. Install matplotlib with python3 -m pip install matplotlib.\n")
    except OSError as error:
        parser.exit(1, f"{error}\n")
    print(f"Wrote summary.md, frame_timings.png, and abc_comparison.png to {args.out}")


if __name__ == "__main__":
    main()
