import argparse
from collections import Counter
import json
import math
from pathlib import Path
import statistics
import subprocess
import sys
import xml.etree.ElementTree as ET


REQUESTS = "ca-client-present-request"
COMPLETIONS = "ca-client-presented-handler"


def trace_rows(node, schema, required):
    columns = [col.findtext("mnemonic") for col in schema.findall("col")]
    missing = set(required) - set(columns)
    if missing:
        raise ValueError(f"{schema.get('name')} lacks columns {', '.join(sorted(missing))}")
    indices = [columns.index(name) for name in required]
    references = {}
    for row in node.findall("row"):
        for field in row.iter():
            identifier = field.get("id")
            if identifier is not None:
                references[identifier] = field
        if len(row) != len(columns):
            raise ValueError(f"{schema.get('name')} row does not match its columns")
        yield [references[row[index].get("ref")] if row[index].get("ref") else row[index]
               for index in indices]


def cadence(timestamps):
    times = sorted(timestamps)
    if len(times) < 2:
        return None
    intervals = sorted((end - start) / 1e6 for start, end in zip(times, times[1:]))
    mean = statistics.mean(intervals)

    def percentile(fraction):
        rank = (len(intervals) - 1) * fraction
        lower = math.floor(rank)
        upper = math.ceil(rank)
        return round(intervals[lower] + (intervals[upper] - intervals[lower]) * (rank - lower), 3)

    slowest = math.ceil(len(intervals) / 100)
    return {
        "span_s": round((times[-1] - times[0]) / 1e9, 3),
        "rate_hz": round(1000 / mean, 2),
        "mean_ms": round(mean, 3),
        "p50_ms": percentile(0.50),
        "p95_ms": percentile(0.95),
        "p99_ms": percentile(0.99),
        "one_percent_low_hz": round(1000 / statistics.mean(intervals[-slowest:]), 2)
        if len(intervals) >= 100 else None,
    }


def summarize(nodes, pid):
    requests = set()
    displayed = set()
    statuses = Counter()
    seen = set()
    for node in nodes:
        schema = node.find("schema")
        if schema is None or schema.get("name") not in (REQUESTS, COMPLETIONS):
            continue
        name = schema.get("name")
        if name in seen:
            raise ValueError("Trace contains multiple runs. Record each run in a separate trace.")
        seen.add(name)
        if name == REQUESTS:
            fields = ("timestamp", "surface-id", "process")
            for timestamp, surface, process in trace_rows(node, schema, fields):
                if process.findtext("pid") == str(pid) and int(surface.text or 0) != 0:
                    requests.add(int(timestamp.text))
        else:
            fields = ("timestamp", "drawable-id", "status", "process")
            for timestamp, drawable, status, process in trace_rows(node, schema, fields):
                if process.findtext("pid") == str(pid) and int(drawable.text or 0) != 0:
                    code = int(status.text)
                    statuses[code] += 1
                    if code == 2:
                        displayed.add(int(timestamp.text))
    if not seen:
        raise ValueError("Trace contains no Metal presentation tables.")
    return {
        "present_requests": {"events": len(requests), "cadence": cadence(requests)},
        "displayed_frames": {"events": len(displayed), "cadence": cadence(displayed)},
        "drawable_completion_status_counts": dict(sorted(statuses.items())),
    }


def positive_integer(value):
    result = int(value)
    if result < 1:
        raise argparse.ArgumentTypeError("expected a positive integer")
    return result


def export_tables(trace):
    for table in (REQUESTS, COMPLETIONS):
        xml = subprocess.check_output(
            ["xcrun", "xctrace", "export", "--input", str(trace.resolve()),
             "--xpath", f'/trace-toc/run/data/table[@schema="{table}"]']
        )
        yield from ET.fromstring(xml).findall("node")


def main():
    parser = argparse.ArgumentParser(description="Measure application frame cadence in a Metal System Trace.")
    commands = parser.add_subparsers(dest="command", required=True)
    record = commands.add_parser("record", help="Attach to a running application and summarize a new trace.")
    record.add_argument("pid", type=positive_integer)
    record.add_argument("trace", type=Path)
    record.add_argument("--seconds", type=positive_integer, default=15)
    analyze = commands.add_parser("summarize", help="Summarize a saved trace for its original application PID.")
    analyze.add_argument("pid", type=positive_integer)
    analyze.add_argument("trace", type=Path)
    args = parser.parse_args()
    try:
        if args.command == "record":
            if args.trace.suffix != ".trace" or args.trace.exists():
                raise ValueError("Recording requires a new output path ending in .trace.")
            subprocess.run(
                ["xcrun", "xctrace", "record", "--template", "Metal System Trace",
                 "--attach", str(args.pid), "--time-limit", f"{args.seconds}s",
                 "--no-prompt", "--output", str(args.trace.resolve())],
                check=True, stdout=sys.stderr,
            )
        print(json.dumps(summarize(export_tables(args.trace), args.pid), indent=2))
    except (OSError, subprocess.CalledProcessError, ET.ParseError, ValueError, KeyError) as exc:
        parser.exit(1, f"{parser.prog}: {exc}\n")


if __name__ == "__main__":
    main()
