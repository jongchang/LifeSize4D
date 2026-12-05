#!/usr/bin/env python3
"""Summarize LifeSize4D floor-mark registration CSVs and tape-measured restore errors.

Follows Packages/SpaceModel/Sources/SpaceModel/Registration.swift (RegistrationCSV.columns)
and docs/HANDOFF.md device check step 11. Requires matplotlib for PNG output.
"""

import argparse
import csv
from dataclasses import dataclass
from math import isfinite, sqrt
from pathlib import Path

SHORT_BASELINE_WARNING_M = 1.0

REQUIRED_COLUMNS = (
    "time",
    "session",
    "attempt",
    "input",
    "originX",
    "originY",
    "originZ",
    "directionX",
    "directionZ",
    "baselineM",
    "frameYawDeg",
    "floorSource",
)

OPTIONAL_COLUMNS = (
    "dOriginCm",
    "dDirectionCm",
    "dYawDeg",
    "dBaselineCm",
    "dObjectCm",
    "savedBaselineDiffCm",
    "rayOriginToHeadCm",
)

EMPTY_TOKENS = {"", "na", "n/a", "nan", "null", "-"}


@dataclass(frozen=True)
class RegistrationRow:
    source_file: str
    time: str
    session: str
    attempt: int
    input_mode: str
    origin_x: float
    origin_y: float
    origin_z: float
    direction_x: float
    direction_z: float
    baseline_m: float
    frame_yaw_deg: float
    floor_source: str
    d_origin_cm: float | None
    d_direction_cm: float | None
    d_yaw_deg: float | None
    d_baseline_cm: float | None
    d_object_cm: float | None
    saved_baseline_diff_cm: float | None
    ray_origin_to_head_cm: float | None


@dataclass(frozen=True)
class GroupSummary:
    label: str
    session: str
    input_mode: str
    rows: list[RegistrationRow]

    @property
    def floor_sources(self) -> list[str]:
        seen: list[str] = []
        for row in self.rows:
            if row.floor_source not in seen:
                seen.append(row.floor_source)
        return seen

    @property
    def short_baseline_count(self) -> int:
        return sum(row.baseline_m < SHORT_BASELINE_WARNING_M for row in self.rows)


def key_name(name: str) -> str:
    return "".join(ch.lower() for ch in name if ch.isalnum())


def parse_float(raw: str | None, column: str, *, allow_empty: bool, non_negative: bool = False, positive: bool = False) -> float | None:
    if raw is None or raw.strip().lower() in EMPTY_TOKENS:
        if allow_empty:
            return None
        raise ValueError(f"missing required numeric value for {column}")
    value = float(raw.strip())
    if not isfinite(value):
        raise ValueError(f"{column} must be finite: {raw!r}")
    if positive and value <= 0:
        raise ValueError(f"{column} must be positive: {raw!r}")
    if non_negative and value < 0:
        raise ValueError(f"{column} must be non-negative: {raw!r}")
    return value


def parse_attempt(raw: str | None) -> int:
    if raw is None or not raw.strip():
        raise ValueError("missing attempt")
    value = int(raw.strip())
    if value < 1:
        raise ValueError(f"attempt must be >= 1: {raw!r}")
    return value


def read_registration_csv(path: Path) -> list[RegistrationRow]:
    rows: list[RegistrationRow] = []
    with path.open(encoding="utf-8-sig", newline="") as source:
        for line in source:
            if line.lstrip().startswith("#") or not line.strip():
                continue
            break
        else:
            raise ValueError("missing CSV header")

        headers = next(csv.reader([line]))
        columns = {key_name(col): col for col in headers}
        if len(columns) != len(headers):
            raise ValueError("duplicate CSV column")

        missing = [col for col in REQUIRED_COLUMNS if key_name(col) not in columns]
        if missing:
            raise ValueError(f"missing required columns: {', '.join(missing)}")

        def col(name: str) -> str | None:
            return columns.get(key_name(name))

        reader = csv.DictReader(source, fieldnames=headers)
        for raw_row in reader:
            if all(value is None or not str(value).strip() for value in raw_row.values()):
                continue
            try:
                if None in raw_row or any(value is None for value in raw_row.values()):
                    raise ValueError("row column count does not match CSV header")

                def cell(name: str) -> str | None:
                    actual = col(name)
                    return raw_row[actual] if actual is not None else None

                time_str = (cell("time") or "").strip()
                session_str = (cell("session") or "").strip()
                input_str = (cell("input") or "").strip()
                floor_str = (cell("floorSource") or "").strip()
                if not time_str or not session_str or not input_str or not floor_str:
                    raise ValueError("missing required text field (time/session/input/floorSource)")

                row = RegistrationRow(
                    source_file=path.name,
                    time=time_str,
                    session=session_str,
                    attempt=parse_attempt(cell("attempt")),
                    input_mode=input_str,
                    origin_x=parse_float(cell("originX"), "originX", allow_empty=False),  # type: ignore[arg-type]
                    origin_y=parse_float(cell("originY"), "originY", allow_empty=False),  # type: ignore[arg-type]
                    origin_z=parse_float(cell("originZ"), "originZ", allow_empty=False),  # type: ignore[arg-type]
                    direction_x=parse_float(cell("directionX"), "directionX", allow_empty=False),  # type: ignore[arg-type]
                    direction_z=parse_float(cell("directionZ"), "directionZ", allow_empty=False),  # type: ignore[arg-type]
                    baseline_m=parse_float(cell("baselineM"), "baselineM", allow_empty=False, positive=True),  # type: ignore[arg-type]
                    frame_yaw_deg=parse_float(cell("frameYawDeg"), "frameYawDeg", allow_empty=False),  # type: ignore[arg-type]
                    floor_source=floor_str,
                    d_origin_cm=parse_float(cell("dOriginCm"), "dOriginCm", allow_empty=True, non_negative=True),
                    d_direction_cm=parse_float(cell("dDirectionCm"), "dDirectionCm", allow_empty=True, non_negative=True),
                    d_yaw_deg=parse_float(cell("dYawDeg"), "dYawDeg", allow_empty=True),
                    d_baseline_cm=parse_float(cell("dBaselineCm"), "dBaselineCm", allow_empty=True),
                    d_object_cm=parse_float(cell("dObjectCm"), "dObjectCm", allow_empty=True, non_negative=True),
                    saved_baseline_diff_cm=parse_float(cell("savedBaselineDiffCm"), "savedBaselineDiffCm", allow_empty=True),
                    ray_origin_to_head_cm=parse_float(cell("rayOriginToHeadCm"), "rayOriginToHeadCm", allow_empty=True, non_negative=True),
                )
                rows.append(row)
            except ValueError as error:
                raise ValueError(f"data row {reader.line_num}: {error}") from error

    if not rows:
        raise ValueError("CSV contains no registration rows")
    return rows


def parse_tape_tokens(tokens: list[str]) -> list[float]:
    values: list[float] = []
    for token in tokens:
        for part in token.replace(";", ",").split(","):
            piece = part.strip()
            if not piece:
                continue
            value = float(piece)
            if not isfinite(value) or value < 0:
                raise ValueError(f"tape error must be finite and non-negative (cm): {piece!r}")
            values.append(value)
    return values


def read_tape_file(path: Path) -> list[float]:
    values: list[float] = []
    lines = path.read_text(encoding="utf-8-sig").splitlines()
    has_trial_column: bool | None = None
    first_record = True
    for line_no, raw_line in enumerate(lines, start=1):
        stripped = raw_line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        is_csv_row = "," in stripped or ";" in stripped
        if is_csv_row:
            parts = [part.strip() for part in stripped.replace(";", ",").split(",")]
        else:
            parts = stripped.split()

        if first_record:
            first_record = False
            if all(parts) and not any(is_numeric_token(part) for part in parts):
                # A delimited two-column header declares the trial column.
                if is_csv_row and len(parts) == 2:
                    has_trial_column = True
                continue

        if has_trial_column is None:
            has_trial_column = is_csv_row and len(parts) == 2

        try:
            if has_trial_column:
                if not is_csv_row or len(parts) != 2 or not parts[0]:
                    raise ValueError("expected two columns: trial,errorCm")
                if not parts[1]:
                    raise ValueError("missing tape error in the second column (errorCm)")
                parts = parts[1:]
            values.extend(parse_tape_tokens(parts))
        except ValueError as error:
            raise ValueError(f"{path}:{line_no}: {error}") from error
    if not values:
        raise ValueError(f"{path}: contains no tape measurements")
    return values


def is_numeric_token(text: str) -> bool:
    # Non-finite numeric tokens still belong to data and are rejected by parse_tape_tokens.
    try:
        float(text)
    except ValueError:
        return False
    return True


def quantile(samples: list[float], q: float) -> float:
    ordered = sorted(samples)
    position = (len(ordered) - 1) * q
    lower = int(position)
    upper = min(lower + 1, len(ordered) - 1)
    return ordered[lower] + (ordered[upper] - ordered[lower]) * (position - lower)


def describe(samples: list[float]) -> dict[str, float] | None:
    if not samples:
        return None
    n = len(samples)
    mean = sum(samples) / n
    rms = sqrt(sum(x * x for x in samples) / n)
    return {
        "n": float(n),
        "median": quantile(samples, 0.50),
        "mean": mean,
        "min": min(samples),
        "max": max(samples),
        "rms": rms,
    }


def fmt_med_max(samples: list[float], decimals: int = 2) -> str:
    stats = describe(samples)
    if not stats:
        return "—"
    return f"{stats['median']:.{decimals}f} / {stats['max']:.{decimals}f}"


def fmt_abs_med_max(samples: list[float], decimals: int = 2) -> str:
    if not samples:
        return "—"
    abs_samples = [abs(v) for v in samples]
    stats = describe(abs_samples)
    assert stats is not None
    return f"{stats['median']:.{decimals}f} / {stats['max']:.{decimals}f}"


def fmt_signed_range(samples: list[float], decimals: int = 2) -> str:
    if not samples:
        return "—"
    return f"{min(samples):+.{decimals}f} .. {max(samples):+.{decimals}f}"


def markdown_cell(text: str) -> str:
    return str(text).replace("|", r"\|").replace("\n", " ")


def build_groups(rows: list[RegistrationRow]) -> list[GroupSummary]:
    grouped: dict[tuple[str, str], list[RegistrationRow]] = {}
    for row in rows:
        grouped.setdefault((row.session, row.input_mode), []).append(row)

    groups: list[GroupSummary] = []
    for index, ((session, input_mode), items) in enumerate(grouped.items(), start=1):
        ordered = sorted(items, key=lambda item: (item.attempt, item.time))
        groups.append(GroupSummary(label=f"S{index} · {input_mode}", session=session, input_mode=input_mode, rows=ordered))
    return groups


def infer_tape_input(rows: list[RegistrationRow], explicit: str | None) -> str:
    if explicit:
        return explicit
    restore_inputs = {row.input_mode for row in rows if row.saved_baseline_diff_cm is not None}
    if len(restore_inputs) == 1:
        return f"{next(iter(restore_inputs))} (inferred from savedBaselineDiffCm rows)"
    all_inputs = {row.input_mode for row in rows}
    if len(all_inputs) == 1:
        return f"{next(iter(all_inputs))} (inferred)"
    return "unspecified"


def non_none(values: list[float | None]) -> list[float]:
    return [value for value in values if value is not None]


def render_summary(
    csv_paths: list[Path],
    rows: list[RegistrationRow],
    groups: list[GroupSummary],
    tape_cm: list[float],
    tape_input: str,
) -> str:
    lines = [
        "# Floor-mark registration repeatability and restore error summary",
        "",
        "물리 기준점(바닥 두 표시점 A·B) 기반 로컬 좌표계 정합(이슈 #11, `Packages/SpaceModel`) 요약입니다. SLAM/VIO 계측이 아닙니다.",
        "",
        f"- 입력 CSV: {', '.join(path.name for path in csv_paths)} (총 {len(rows)}행, {len(groups)}개 세션·입력 그룹)",
        f"- 줄자 실측 복원 오차: {len(tape_cm)}회 입력" if tape_cm else "- 줄자 실측 복원 오차: 미입력 (`--tape-cm` 또는 `--tape-file`로 전달)",
        "- 중앙값은 선형 보간을 사용하며, 부호가 있는 열(`dYawDeg`, `dBaselineCm`, `savedBaselineDiffCm`)은 절댓값(`|·|`) 중앙값/최댓값으로 요약합니다.",
        "",
        "## 1. 세션 · 입력별 반복 편차 (`registration.csv`)",
        "",
        "| Group | Session | Input | Attempts (pairs) | Floor source | Baseline med [min..max] (m) | dOrigin med/max (cm) | dDirection med/max (cm) | abs(dYaw) med/max (°) | abs(dBaseline) med/max (cm) | dObject med/max (cm) | abs(savedBaselineDiff) med/max (cm) | rayOriginToHead med/max (cm) |",
        "| --- | --- | --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |",
    ]

    for group in groups:
        baselines = [r.baseline_m for r in group.rows]
        d_orig = non_none([r.d_origin_cm for r in group.rows])
        d_dir = non_none([r.d_direction_cm for r in group.rows])
        d_yaw = non_none([r.d_yaw_deg for r in group.rows])
        d_base = non_none([r.d_baseline_cm for r in group.rows])
        d_obj = non_none([r.d_object_cm for r in group.rows])
        saved_diff = non_none([r.saved_baseline_diff_cm for r in group.rows])
        ray_head = non_none([r.ray_origin_to_head_cm for r in group.rows])

        base_stats = describe(baselines)
        assert base_stats is not None
        baseline_str = f"{base_stats['median']:.3f} [{base_stats['min']:.3f}..{base_stats['max']:.3f}]"
        if group.short_baseline_count:
            baseline_str += f" (short <1.0m: {group.short_baseline_count})"

        cells = [
            group.label,
            group.session,
            group.input_mode,
            f"{len(group.rows)} ({len(d_orig)})",
            ", ".join(group.floor_sources),
            baseline_str,
            fmt_med_max(d_orig),
            fmt_med_max(d_dir),
            fmt_abs_med_max(d_yaw),
            fmt_abs_med_max(d_base),
            fmt_med_max(d_obj),
            fmt_abs_med_max(saved_diff),
            fmt_med_max(ray_head),
        ]
        lines.append("| " + " | ".join(markdown_cell(cell) for cell in cells) + " |")

    # Aggregate by input mode for quick pinch vs headRay comparison (HANDOFF step 11.1-2).
    by_input: dict[str, list[RegistrationRow]] = {}
    for row in rows:
        by_input.setdefault(row.input_mode, []).append(row)

    lines.extend([
        "",
        "## 2. 입력 방식별 합산 비교",
        "",
        "| Input | Total rows (repeat pairs) | dOrigin med/max (cm) | dDirection med/max (cm) | abs(dYaw) med/max (°) | dObject med/max (cm) | abs(savedBaselineDiff) med/max (cm) | savedBaselineDiff range (cm) | rayOriginToHead med/max (cm) |",
        "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |",
    ])
    for input_mode, items in by_input.items():
        d_orig = non_none([r.d_origin_cm for r in items])
        d_dir = non_none([r.d_direction_cm for r in items])
        d_yaw = non_none([r.d_yaw_deg for r in items])
        d_obj = non_none([r.d_object_cm for r in items])
        saved_diff = non_none([r.saved_baseline_diff_cm for r in items])
        ray_head = non_none([r.ray_origin_to_head_cm for r in items])
        cells = [
            input_mode,
            f"{len(items)} ({len(d_orig)})",
            fmt_med_max(d_orig),
            fmt_med_max(d_dir),
            fmt_abs_med_max(d_yaw),
            fmt_med_max(d_obj),
            fmt_abs_med_max(saved_diff),
            fmt_signed_range(saved_diff),
            fmt_med_max(ray_head),
        ]
        lines.append("| " + " | ".join(markdown_cell(cell) for cell in cells) + " |")

    # Split summary: same-run repeatability vs relaunch first-attempt baseline check.
    repeat_rows = [row for row in rows if row.d_origin_cm is not None]
    relaunch_rows = [row for row in rows if row.attempt == 1 and row.saved_baseline_diff_cm is not None]
    if repeat_rows or relaunch_rows:
        lines.extend(["", "## 2-1. 같은 실행 반복 편차 vs 재실행 기준선 차", ""])
        if repeat_rows:
            r_orig = non_none([r.d_origin_cm for r in repeat_rows])
            r_dir = non_none([r.d_direction_cm for r in repeat_rows])
            r_yaw = non_none([r.d_yaw_deg for r in repeat_rows])
            r_obj = non_none([r.d_object_cm for r in repeat_rows])
            lines.append(
                f"- 같은 실행 안 재지정 ({len(repeat_rows)}회): "
                f"오브젝트(dObject) {min(r_obj):.2f}..{max(r_obj):.2f} cm (중앙값 {quantile(r_obj, 0.50):.2f}), "
                f"원점(dOrigin) {min(r_orig):.2f}..{max(r_orig):.2f} cm, "
                f"방향점(dDirection) {min(r_dir):.2f}..{max(r_dir):.2f} cm, "
                f"축(dYaw) {fmt_signed_range(r_yaw)}°"
            )
        if relaunch_rows:
            rel_diff = non_none([r.saved_baseline_diff_cm for r in relaunch_rows])
            lines.append(
                f"- 재실행 첫 지정 기준선 차 (`attempt == 1`, {len(relaunch_rows)}회): "
                f"부호 범위 {fmt_signed_range(rel_diff)} cm, "
                f"절댓값 중앙값/최댓값 {fmt_abs_med_max(rel_diff)} cm"
            )

    # Tape-measured physical restore error (HANDOFF step 11.5).
    lines.extend(["", "## 3. 줄자 실측 물리 복원 오차 (HANDOFF 11번 5단계)", ""])
    if tape_cm:
        tape_stats = describe(tape_cm)
        assert tape_stats is not None
        lines.extend([
            f"- 입력 방식 표기: `{tape_input}`",
            "- 대상: 앱 재실행 후 표시점 A·B 재지정 → `Restore layout` 뒤 청록 점 중심 ↔ 테이프 C 중심 줄자 실측(cm)",
            "",
            "| Metric | Value (cm) |",
            "| --- | ---: |",
            f"| 측정 횟수 (n) | {len(tape_cm)} |",
            f"| 중앙값 (median) | {tape_stats['median']:.2f} |",
            f"| 평균 (mean) | {tape_stats['mean']:.2f} |",
            f"| 최소 / 최대 (min / max) | {tape_stats['min']:.2f} / {tape_stats['max']:.2f} |",
            f"| RMS | {tape_stats['rms']:.2f} |",
            "",
            "| Trial | Tape restore error (cm) |",
            "| ---: | ---: |",
        ])
        for trial_idx, error_cm in enumerate(tape_cm, start=1):
            lines.append(f"| {trial_idx} | {error_cm:.2f} |")
        if len(tape_cm) != 5:
            lines.extend(["", f"> 참고: HANDOFF 11번 기본 절차가 5회 측정인 데 비해 이번 입력은 {len(tape_cm)}회입니다."])
    else:
        lines.append("줄자 실측 복원 오차가 전달되지 않았습니다(`--tape-cm` 또는 `--tape-file` 옵션 사용).")

    # Diagnostic checks (floor source, baseline length, ray origin).
    warnings: list[str] = []
    non_plane = sorted({r.floor_source for r in rows if r.floor_source != "planeDetection"})
    if non_plane:
        warnings.append(f"`planeDetection` 외 바닥 출처 포함: {', '.join(non_plane)} (시뮬레이터 또는 평면 미감지 구간)")
    short_rows = [r for r in rows if r.baseline_m < SHORT_BASELINE_WARNING_M]
    if short_rows:
        warnings.append(f"기준선 {SHORT_BASELINE_WARNING_M:.1f} m 미만 지정 {len(short_rows)}건 (축 각 오차 확대 위험)")
    ray_values = non_none([r.ray_origin_to_head_cm for r in rows])
    if ray_values and max(ray_values) >= 20.0:
        warnings.append(f"`rayOriginToHeadCm` 최댓값 {max(ray_values):.2f} cm (20 cm 이상 — selectionRay 좌표계 확인 필요)")

    lines.extend(["", "## 4. 진단 확인", ""])
    if warnings:
        for item in warnings:
            lines.append(f"- {item}")
    else:
        lines.append("- 모든 행이 `planeDetection` 바닥, 기준선 1.0 m 이상, `rayOriginToHeadCm` 정상 범위(< 20 cm 또는 미해당)입니다.")

    lines.extend([
        "",
        "## 5. 원시 지정 기록",
        "",
        "| Session | # | Input | Floor | Baseline (m) | Yaw (°) | dOrigin (cm) | dDir (cm) | dYaw (°) | dBase (cm) | dObj (cm) | savedBaseDiff (cm) | rayToHead (cm) |",
        "| --- | ---: | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |",
    ])
    for row in rows:
        def opt(val: float | None, signed: bool = False) -> str:
            if val is None:
                return "—"
            return f"{val:+.2f}" if signed else f"{val:.2f}"

        cells = [
            row.session,
            str(row.attempt),
            row.input_mode,
            row.floor_source,
            f"{row.baseline_m:.3f}",
            f"{row.frame_yaw_deg + 0.0:.2f}",
            opt(row.d_origin_cm),
            opt(row.d_direction_cm),
            opt(row.d_yaw_deg, signed=True),
            opt(row.d_baseline_cm, signed=True),
            opt(row.d_object_cm),
            opt(row.saved_baseline_diff_cm, signed=True),
            opt(row.ray_origin_to_head_cm),
        ]
        lines.append("| " + " | ".join(markdown_cell(cell) for cell in cells) + " |")

    return "\n".join(lines) + "\n"


def render_plot(groups: list[GroupSummary], tape_cm: list[float], tape_input: str, output_dir: Path) -> Path:
    import matplotlib

    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    from matplotlib.ticker import MaxNLocator

    palette = [
        "#1e5799", "#c2591a", "#1c7c6c", "#7c3f8a", "#5c6b73",
        "#b8860b", "#2e8b57", "#a63a50", "#3d5a80", "#8c564b",
    ]
    all_rows = [row for group in groups for row in group.rows]
    relaunch_rows = [row for row in all_rows if row.attempt == 1 and row.saved_baseline_diff_cm is not None]
    show_relaunch_panel = (not tape_cm) and bool(relaunch_rows)

    if show_relaunch_panel:
        metrics = [
            ("dOrigin", lambda r: r.d_origin_cm),
            ("dDirection", lambda r: r.d_direction_cm),
            ("dObject", lambda r: r.d_object_cm),
        ]
        left_groups = [
            g for g in groups
            if any(
                r.d_origin_cm is not None or r.d_direction_cm is not None or r.d_object_cm is not None
                for r in g.rows
            )
        ] or groups
    else:
        metrics = [
            ("dOrigin", lambda r: r.d_origin_cm),
            ("dDirection", lambda r: r.d_direction_cm),
            ("dObject", lambda r: r.d_object_cm),
            ("|savedBaseDiff|", lambda r: abs(r.saved_baseline_diff_cm) if r.saved_baseline_diff_cm is not None else None),
        ]
        left_groups = groups

    fig, axes = plt.subplots(1, 2, figsize=(11.6, 4.8), layout="constrained")

    # Left panel: Repeatability & baseline consistency by session/input.
    ax_left = axes[0]
    group_count = max(len(left_groups), 1)
    has_left_data = False
    for g_idx, group in enumerate(left_groups):
        color = palette[g_idx % len(palette)]
        offset = (g_idx - (group_count - 1) / 2.0) * min(0.22, 0.65 / group_count)
        label_used = False
        for m_idx, (_, getter) in enumerate(metrics):
            values = non_none([getter(row) for row in group.rows])
            if not values:
                continue
            has_left_data = True
            xs = [m_idx + offset] * len(values)
            ax_left.scatter(
                xs,
                values,
                color=color,
                alpha=0.55,
                s=36,
                zorder=3,
                label=group.label if not label_used else None,
            )
            label_used = True
            med = quantile(values, 0.50)
            ax_left.scatter(
                [m_idx + offset],
                [med],
                marker="D",
                color=color,
                edgecolors="white",
                linewidths=0.8,
                s=58,
                zorder=4,
            )

    if not has_left_data:
        ax_left.text(0.5, 0.5, "No deviation samples recorded", transform=ax_left.transAxes, ha="center", va="center")
    ax_left.set_xticks(range(len(metrics)))
    ax_left.set_xticklabels([name for name, _ in metrics])
    ax_left.set_ylabel("Error / deviation (cm)")
    if show_relaunch_panel:
        repeat_yaws = non_none([r.d_yaw_deg for r in all_rows])
        repeat_count = sum(1 for r in all_rows if r.d_origin_cm is not None)
        yaw_note = f" | dYaw {min(repeat_yaws):+.2f}°..{max(repeat_yaws):+.2f}°" if repeat_yaws else ""
        ax_left.set_title(f"Same-run mark repeatability (n={repeat_count}{yaw_note})")
    else:
        ax_left.set_title("Mark repeatability & baseline check (points + median)")
    ax_left.set_ylim(bottom=0)
    ax_left.grid(axis="y", linestyle=":", alpha=0.4)
    if ax_left.get_legend_handles_labels()[0]:
        ax_left.legend(title="Session · Input", frameon=True, fontsize=8.5)

    # Right panel: Tape-measured physical restore error, relaunch baseline diff, or yaw fallback.
    ax_right = axes[1]
    if tape_cm:
        trials = list(range(1, len(tape_cm) + 1))
        tape_stats = describe(tape_cm)
        assert tape_stats is not None
        short_input = tape_input.split(" (", 1)[0]
        bars = ax_right.bar(trials, tape_cm, width=0.55, color="#1c7c6c", alpha=0.82, edgecolor="#124e44", zorder=3)
        ax_right.axhline(tape_stats["median"], color="#c2591a", linestyle="--", linewidth=1.6,
                         label=f"Median {tape_stats['median']:.2f} cm", zorder=4)
        ax_right.axhline(tape_stats["mean"], color="#1e5799", linestyle=":", linewidth=1.5,
                         label=f"Mean {tape_stats['mean']:.2f} cm", zorder=4)
        y_pad = max(tape_stats["max"] * 0.035, 0.08)
        for bar, value in zip(bars, tape_cm):
            ax_right.text(
                bar.get_x() + bar.get_width() / 2.0,
                value + y_pad,
                f"{value:.2f}",
                ha="center",
                va="bottom",
                fontsize=9,
                zorder=5,
                bbox={"facecolor": "white", "alpha": 0.85, "edgecolor": "none", "pad": 1.2},
            )
        ax_right.set_xticks(trials)
        ax_right.set_xticklabels([f"T{t}" for t in trials])
        ax_right.set_xlabel(f"Restore trial ({short_input})")
        ax_right.set_ylabel("Tape-measured error (cm)")
        ax_right.set_title(f"Physical restore error (n={len(tape_cm)}, min {tape_stats['min']:.2f} / max {tape_stats['max']:.2f} cm)")
        ax_right.set_ylim(0, max(tape_stats["max"] * 1.28, 1.0))
        ax_right.grid(axis="y", linestyle=":", alpha=0.4)
        ax_right.legend(frameon=True, fontsize=8.5)
    elif show_relaunch_panel:
        diffs = [r.saved_baseline_diff_cm for r in relaunch_rows if r.saved_baseline_diff_cm is not None]
        xs = list(range(1, len(diffs) + 1))
        colors = ["#1c7c6c" if v >= 0 else "#c2591a" for v in diffs]
        edges = ["#124e44" if v >= 0 else "#7d360d" for v in diffs]
        bars = ax_right.bar(xs, diffs, width=0.55, color=colors, alpha=0.82, edgecolor=edges, zorder=3)
        ax_right.axhline(0.0, color="0.3", linewidth=1.0, zorder=2)
        max_abs = max(max(abs(v) for v in diffs), 1.0)
        y_pad = max_abs * 0.05
        for bar, value in zip(bars, diffs):
            va = "bottom" if value >= 0 else "top"
            y_pos = value + y_pad if value >= 0 else value - y_pad
            ax_right.text(
                bar.get_x() + bar.get_width() / 2.0,
                y_pos,
                f"{value:+.2f}",
                ha="center",
                va=va,
                fontsize=8.5,
                zorder=5,
                bbox={"facecolor": "white", "alpha": 0.85, "edgecolor": "none", "pad": 1.0},
            )
        labels = []
        for idx, row in enumerate(relaunch_rows, start=1):
            hhmm = row.session.split("T", 1)[1][:5] if "T" in row.session else row.session
            labels.append(f"R{idx}\n{hhmm}Z")
        ax_right.set_xticks(xs)
        ax_right.set_xticklabels(labels, fontsize=8.5)
        ax_right.set_xlabel("Relaunch session (attempt 1, UTC)")
        ax_right.set_ylabel("savedBaselineDiffCm (cm)")
        ax_right.set_title(
            f"Relaunch baseline diff vs saved (n={len(diffs)}, {min(diffs):+.2f}..{max(diffs):+.2f} cm)"
        )
        ax_right.set_ylim(-max_abs * 1.32, max_abs * 1.32)
        ax_right.grid(axis="y", linestyle=":", alpha=0.4)
    else:
        seen_attempts: set[int] = set()
        for g_idx, group in enumerate(groups):
            color = palette[g_idx % len(palette)]
            pts = [(r.attempt, abs(r.d_yaw_deg)) for r in group.rows if r.d_yaw_deg is not None]
            if not pts:
                continue
            xs, ys = zip(*pts)
            seen_attempts.update(xs)
            ax_right.plot(xs, ys, marker="o", linewidth=1.5, color=color, label=group.label)
        if seen_attempts:
            sorted_attempts = sorted(seen_attempts)
            ax_right.set_xticks(sorted_attempts)
            if len(sorted_attempts) == 1:
                a = sorted_attempts[0]
                ax_right.set_xlim(a - 0.8, a + 0.8)
        else:
            ax_right.text(0.5, 0.5, "No tape measurements provided\n(pass --tape-cm)",
                          transform=ax_right.transAxes, ha="center", va="center")
            ax_right.xaxis.set_major_locator(MaxNLocator(integer=True))
        ax_right.set_xlabel("Attempt within session")
        ax_right.set_ylabel("|dYaw| (degrees)")
        ax_right.set_title("Axis angle repeatability (no --tape-cm provided)")
        ax_right.set_ylim(bottom=0)
        ax_right.grid(axis="y", linestyle=":", alpha=0.4)
        if ax_right.get_legend_handles_labels()[0]:
            ax_right.legend(title="Session · Input", frameon=True, fontsize=8.5)

    out_path = output_dir / "registration_summary.png"
    fig.savefig(out_path, dpi=160)
    plt.close(fig)
    return out_path


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("csvs", type=Path, nargs="+", help="One or more registration.csv files")
    parser.add_argument(
        "--tape-cm",
        nargs="+",
        default=[],
        help="Tape-measured restore errors in cm (space- or comma-separated, e.g. --tape-cm 1.5 2.0 1.0 2.5 1.5)",
    )
    parser.add_argument(
        "--tape-file",
        type=Path,
        default=None,
        help="Optional text/CSV file containing tape-measured restore errors in cm",
    )
    parser.add_argument(
        "--tape-input",
        type=str,
        default=None,
        help="Optional input label for tape restore trials (e.g. headRay, pinch)",
    )
    parser.add_argument(
        "--input",
        dest="inputs",
        action="append",
        default=[],
        help="Filter rows to specific input mode(s), repeatable (e.g. --input headRay)",
    )
    parser.add_argument(
        "--session",
        dest="sessions",
        action="append",
        default=[],
        help="Filter rows to specific session ID(s), repeatable",
    )
    parser.add_argument(
        "--out",
        type=Path,
        default=Path("out/registration-analysis"),
        help="Output directory (default: out/registration-analysis)",
    )
    parser.add_argument(
        "--no-plot",
        action="store_true",
        help="Write summary.md only and skip PNG generation",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)

    all_rows: list[RegistrationRow] = []
    for path in args.csvs:
        try:
            all_rows.extend(read_registration_csv(path))
        except (OSError, ValueError, csv.Error) as error:
            parser.error(f"{path}: {error}")

    if args.inputs:
        allowed_inputs = set(args.inputs)
        all_rows = [row for row in all_rows if row.input_mode in allowed_inputs]
    if args.sessions:
        allowed_sessions = set(args.sessions)
        all_rows = [row for row in all_rows if row.session in allowed_sessions]
    if not all_rows:
        parser.error("no rows left after applying --input / --session filters")

    tape_cm: list[float] = []
    try:
        if args.tape_cm:
            tape_cm.extend(parse_tape_tokens(args.tape_cm))
        if args.tape_file is not None:
            tape_cm.extend(read_tape_file(args.tape_file))
    except (OSError, ValueError) as error:
        parser.error(str(error))

    groups = build_groups(all_rows)
    tape_input = infer_tape_input(all_rows, args.tape_input)

    try:
        args.out.mkdir(parents=True, exist_ok=True)
        md_path = args.out / "summary.md"
        md_path.write_text(render_summary(args.csvs, all_rows, groups, tape_cm, tape_input), encoding="utf-8")
        if not args.no_plot:
            render_plot(groups, tape_cm, tape_input, args.out)
    except ModuleNotFoundError as error:
        parser.exit(1, f"{error}. Install matplotlib with python3 -m pip install matplotlib (or pass --no-plot).\n")
    except OSError as error:
        parser.exit(1, f"{error}\n")

    if args.no_plot:
        print(f"Wrote summary.md to {args.out}")
    else:
        print(f"Wrote summary.md and registration_summary.png to {args.out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
