#!/usr/bin/env python3
"""Summarize per-head copy-to-latch timing from one NMFRAME capture.

The refresh-period comparison is an estimate based on the caller-supplied
physical panel rate. NMFRAME does not record a KMS target-vblank deadline.
"""
import argparse
from collections import Counter, defaultdict
import json
import math
from pathlib import Path
import re
import sys


EVENTS = {"copy_begin", "copy_check", "swap", "latch", "writer_handoff",
          "gpu_done", "p010_upload", "p010_fence"}
WALL_TIME = re.compile(r"^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d+)")
FIELDS = re.compile(r"([A-Za-z_][A-Za-z_0-9]*)=([^\s]+)")


def read_records(path):
    """Read and deduplicate only events needed by the deadline summary."""
    events = defaultdict(list)
    seen = set()
    with path.open() as stream:
        for line_number, line in enumerate(stream, 1):
            if "NMFRAME event=" not in line:
                continue
            wall_match = WALL_TIME.match(line)
            if not wall_match:
                continue
            _, _, tail = line.partition("NMFRAME event=")
            kind, _, body = tail.partition(" ")
            if kind not in EVENTS:
                continue
            fields = dict(FIELDS.findall(body))
            try:
                fields["t"] = int(fields["t"], 0)
                for name in ("head", "flip", "sid", "writer", "valid", "ok",
                             "session", "cb", "part", "seed"):
                    if name in fields:
                        fields[name] = int(fields[name], 0)
            except (KeyError, ValueError) as error:
                raise ValueError(f"invalid {kind} record on line {line_number}: {error}") from error
            fields["wall"] = wall_match.group(1)
            identity_fields = tuple(sorted((key, value) for key, value in fields.items()
                                           if key != "wall"))
            identity = (kind, identity_fields)
            if identity in seen:
                continue
            seen.add(identity)
            events[kind].append(fields)
    return events


def _quantiles(values):
    ordered = sorted(values)
    if not ordered:
        return {"count": 0, "median_ms": None, "p95_ms": None, "max_ms": None}

    def percentile(fraction):
        index = max(0, math.ceil(fraction * len(ordered)) - 1)
        return ordered[index] / 1_000_000

    return {"count": len(ordered), "median_ms": percentile(0.5),
            "p95_ms": percentile(0.95), "max_ms": ordered[-1] / 1_000_000}


def _read_handoffs(events):
    by_surface_writer = defaultdict(list)
    gpu_done = defaultdict(list)
    for event in events["writer_handoff"]:
        if event.get("proc") != "WindowServer":
            continue
        by_surface_writer[event.get("sid"), event.get("writer")].append(event)
    for event in events["gpu_done"]:
        if event.get("proc") != "WindowServer" or event.get("ok", 1) != 1:
            continue
        key = (event.get("session"), event.get("cb"), event.get("part", 0))
        gpu_done[key].append(event)
    return by_surface_writer, gpu_done


def _writer_gpu_done(copy_begin, handoffs, gpu_done):
    matches = handoffs.get((copy_begin.get("sid"), copy_begin.get("writer")), [])
    if not copy_begin.get("writer"):
        return None, "writer_zero"
    if len(matches) != 1:
        return None, "handoff_missing" if not matches else "handoff_ambiguous"
    handoff, = matches
    key = (handoff.get("session"), handoff.get("cb"), handoff.get("part", 0))
    completions = gpu_done.get(key, [])
    if len(completions) != 1:
        return None, "gpu_done_missing" if not completions else "gpu_done_ambiguous"
    return completions[0], "matched"


def _phase_events(events, start, end):
    return {kind: [event for event in rows if start <= event["wall"] < end]
            for kind, rows in events.items()}


def _by_head_flip(events, kind):
    indexed = defaultdict(list)
    for event in events[kind]:
        if event.get("head_space") != "kms" or "head" not in event or "flip" not in event:
            continue
        indexed[event["head"], event["flip"]].append(event)
    return indexed


def analyze_capture(capture_dir, refresh_rates):
    capture_dir = Path(capture_dir)
    phase_file = capture_dir / "capture" / "dual-head-verified-reachability.json"
    phase_data = json.loads(phase_file.read_text())
    phases = phase_data["phases"]
    timebase = phase_data["timebase"]
    if timebase["denom"] <= 0 or timebase["numer"] <= 0:
        raise ValueError("capture has an invalid mach timebase")
    events = read_records(capture_dir / "capture" / "frames.log")
    handoffs, gpu_done = _read_handoffs(events)
    output = {
        "clock": {"source": "mach_absolute_time", "nanoseconds_per_tick":
                  timebase["numer"] / timebase["denom"]},
        "deadline_method": "swap-to-latch duration compared with the physical panel period supplied by --head-refresh; this estimates missed refresh opportunities, not a recorded KMS target-vblank deadline",
        "p010_fence_event_count": len(events["p010_fence"]),
        "p010_upload_event_count": len(events["p010_upload"]),
        "phases": [],
    }
    ns_per_tick = output["clock"]["nanoseconds_per_tick"]
    for phase in phases:
        start, end = phase["gate"]
        selected = _phase_events(events, start, end)
        kinds = {kind: _by_head_flip(selected, kind)
                 for kind in ("copy_begin", "copy_check", "swap", "latch")}
        phase_result = {"phase": phase["phase"], "gate": phase["gate"], "heads": []}
        for head in (0, 1):
            swaps = {key for key in kinds["swap"] if key[0] == head}
            latches = {key for key in kinds["latch"] if key[0] == head}
            beginnings = {key for key in kinds["copy_begin"] if key[0] == head}
            paired_keys = sorted(swaps & latches)
            latencies = []
            copy_to_latch = []
            writer_done_to_copy = []
            copy_end_to_swap = []
            gpu_done_before_copy = 0
            gpu_done_after_copy = 0
            gpu_done_after_latch = 0
            gpu_link_counts = Counter()
            late_rows = []
            incomplete = 0
            writer_zero = 0
            check_valid = 0
            refresh_hz = refresh_rates.get(head)
            period_ns = 1_000_000_000 / refresh_hz if refresh_hz else None

            for key in paired_keys:
                swap_rows = kinds["swap"][key]
                latch_rows = kinds["latch"][key]
                begin_rows = kinds["copy_begin"].get(key, [])
                check_rows = kinds["copy_check"].get(key, [])
                if (len(swap_rows) != 1 or len(latch_rows) != 1 or
                        len(begin_rows) != 1 or len(check_rows) != 1):
                    incomplete += 1
                    continue
                begin, check, swap, latch = begin_rows[0], check_rows[0], swap_rows[0], latch_rows[0]
                identity = (begin.get("sid"), begin.get("writer"))
                if (check.get("valid") != 1 or
                        any((event.get("sid"), event.get("writer")) != identity
                            for event in (check, swap, latch)) or
                        swap["t"] > latch["t"]):
                    incomplete += 1
                    if not begin.get("writer"):
                        writer_zero += 1
                    continue
                check_valid += 1
                begin_tick = begin["t"]
                check_end = int(check.get("copy_end", check["t"]))
                swap_tick, latch_tick = swap["t"], latch["t"]
                swap_latch_ns = (latch_tick - swap_tick) * ns_per_tick
                copy_to_latch_ns = (latch_tick - begin_tick) * ns_per_tick
                latencies.append(swap_latch_ns)
                copy_to_latch.append(copy_to_latch_ns)
                completion, completion_status = _writer_gpu_done(begin, handoffs, gpu_done)
                gpu_link_counts[completion_status] += 1
                if completion:
                    done_ns = completion["t"]
                    writer_done_to_copy.append((begin_tick - done_ns) * ns_per_tick)
                    gpu_done_before_copy += done_ns <= begin_tick
                    gpu_done_after_copy += begin_tick < done_ns <= check_end
                    gpu_done_after_latch += done_ns > latch_tick
                copy_end_to_swap.append((swap_tick - check_end) * ns_per_tick)
                if not begin.get("writer"):
                    writer_zero += 1
                if period_ns and swap_latch_ns > period_ns:
                    missed = max(1, math.ceil(swap_latch_ns / period_ns) - 1)
                    late_rows.append({
                        "head": head, "flip": key[1], "sid": begin.get("sid"),
                        "writer": begin.get("writer"), "swap_to_latch_ms": round(swap_latch_ns / 1e6, 3),
                        "estimated_extra_refreshes": missed,
                        "writer_gpu_done_status": completion_status,
                    })

            per_phase_fences = sum(start <= e["wall"] < end for e in events["p010_fence"])
            phase_result["heads"].append({
                "head": head,
                "physical_swap_count": len(swaps),
                "physical_latch_count": len(latches),
                "paired_swap_latch_count": len(paired_keys),
                "valid_copy_check_count": check_valid,
                "incomplete_or_conflicting_copy_count": incomplete,
                "writer_zero_count": writer_zero,
                "refresh_hz": refresh_hz,
                "refresh_period_ms": round(period_ns / 1e6, 6) if period_ns else None,
                "swap_to_latch": _quantiles(latencies),
                "copy_begin_to_latch": _quantiles(copy_to_latch),
                "estimated_late_over_one_refresh_count": len(late_rows),
                "estimated_late_over_one_refresh_fraction": round(len(late_rows) / check_valid, 4) if check_valid else None,
                "late_examples": sorted(late_rows, key=lambda row: row["swap_to_latch_ms"], reverse=True)[:8],
                "compositor_gpu_done_relative_to_copy": {
                    "status_counts": dict(sorted(gpu_link_counts.items())),
                    "gpu_done_to_copy_begin": _quantiles(writer_done_to_copy),
                    "done_before_copy_begin": gpu_done_before_copy,
                    "done_during_copy_window": gpu_done_after_copy,
                    "done_after_latch": gpu_done_after_latch,
                },
                "copy_end_to_swap": _quantiles(copy_end_to_swap),
                "p010_fence_records_in_phase": per_phase_fences,
                "pts_linkage": {
                    "verified_source_pts_flips_aggregate": phase["flips_with_verified_vt_pts_by_head"][head],
                    "distinct_verified_pts_frames_aggregate": phase["distinct_verified_pts_frames_by_head"][head],
                    "scope": "independent phase aggregate from the existing source graph validator; not joined to individual timing rows",
                },
            })
        phase_result["p010_upload_routes"] = dict(Counter(
            event.get("route", "missing") for event in selected["p010_upload"]))
        phase_result["p010_fence_record_count"] = sum(
            start <= event["wall"] < end for event in events["p010_fence"])
        output["phases"].append(phase_result)
    return output


def _refresh(value):
    try:
        head, hz = value.split("=", 1)
        head, hz = int(head), float(hz)
    except ValueError as error:
        raise argparse.ArgumentTypeError("expected HEAD=HZ, such as 0=60") from error
    if head < 0 or not math.isfinite(hz) or hz <= 0:
        raise argparse.ArgumentTypeError("head must be nonnegative and Hz must be positive")
    return head, hz


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture_dir", type=Path, help="postboot capture directory")
    parser.add_argument("--head-refresh", action="append", type=_refresh, default=[],
                        metavar="HEAD=HZ", help="verified physical panel refresh rate")
    parser.add_argument("--output", type=Path, help="write JSON to this path instead of stdout")
    args = parser.parse_args(argv)
    if len(dict(args.head_refresh)) != len(args.head_refresh):
        parser.error("each head may be specified only once")
    report = analyze_capture(args.capture_dir, dict(args.head_refresh))
    rendered = json.dumps(report, indent=2) + "\n"
    if args.output:
        args.output.write_text(rendered)
    else:
        sys.stdout.write(rendered)


if __name__ == "__main__":
    main()
