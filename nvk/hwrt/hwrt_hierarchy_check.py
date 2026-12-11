#!/usr/bin/env python3
import argparse
import csv
import io
import math
import struct
from pathlib import Path
from zipfile import BadZipFile, ZipFile

BOX_SIZE = 128
BOX_TYPES = (0x40, 0x60, 0x80, 0xA0)
CHILD_RECORD_START = 32
CHILD_RECORD_SIZE = 8


def walk_boxes(data, kind):
    if kind not in ("blas", "tlas"):
        raise ValueError(f"unknown structure type: {kind}")
    if len(data) < BOX_SIZE:
        raise ValueError("truncated acceleration structure header")
    root = struct.unpack_from("<Q", data, 0x20)[0]
    expected_count = struct.unpack_from("<I", data, 0x58)[0]
    end = struct.unpack_from("<I", data, 0x10)[0] if kind == "blas" else len(data)
    if root < BOX_SIZE or root % BOX_SIZE or not root + BOX_SIZE <= end <= len(data):
        raise ValueError("box section falls outside the structure")
    if not 0 < expected_count <= (end - root) // BOX_SIZE:
        raise ValueError("invalid box count")

    pending = [(0, 1, None)]
    visited = set()
    depth = 0
    while pending:
        index, level, parent_bounds = pending.pop()
        offset = root + index * BOX_SIZE
        if offset + BOX_SIZE > end or index in visited:
            raise ValueError(f"out-of-range or repeated box {index}")
        visited.add(index)
        depth = max(depth, level)
        box = data[offset:offset + BOX_SIZE]
        if box[0] not in BOX_TYPES:
            raise ValueError(f"box {index} has unknown type {box[0]:#04x}")
        origin = struct.unpack_from("<3f", box, 4)
        if not all(map(math.isfinite, origin)):
            raise ValueError(f"box {index} has an invalid origin")
        if parent_bounds and not all(lo <= x <= hi for x, (lo, hi) in zip(origin, parent_bounds)):
            raise ValueError(f"box {index} starts outside its parent's child bounds")
        scale = [math.ldexp(1.0, exponent - 135) for exponent in box[1:4]]
        relative_child_base = struct.unpack_from("<I", box, 0x1C)[0]
        child_index = index + relative_child_base
        for start in range(CHILD_RECORD_START, BOX_SIZE, CHILD_RECORD_SIZE):
            child = box[start:start + CHILD_RECORD_SIZE]
            if not child[6] or child[7]:
                continue
            bounds = tuple(
                (x + (child[axis * 2] - 1) * step, x + (child[axis * 2 + 1] + 2) * step)
                for axis, (x, step) in enumerate(zip(origin, scale))
            )
            pending.append((child_index, level + 1, bounds))
            child_index += 1
    if len(visited) != expected_count:
        raise ValueError(f"reached {len(visited)} boxes, expected {expected_count}")
    return len(visited), depth


def report(path):
    with ZipFile(path) as archive:
        with archive.open("cases.tsv") as stream:
            cases = list(csv.DictReader(io.TextIOWrapper(stream, encoding="utf-8"), delimiter="\t"))
        print(path.name)
        print("case\tBLAS boxes\tBLAS levels\tTLAS boxes\tTLAS levels")
        for case in cases:
            name = case["case"]
            result = []
            for kind in ("blas", "tlas"):
                data = archive.read(f"{kind}_{name}.bin")
                if len(data) != int(case[f"{kind}_bytes"]):
                    raise ValueError(f"{name} {kind}: dump size differs from cases.tsv")
                try:
                    result.extend(walk_boxes(data, kind))
                except ValueError as error:
                    raise ValueError(f"{name} {kind}: {error}") from error
            print(name, *result, sep="\t")


def main():
    parser = argparse.ArgumentParser(
        description="Check the box links in NVIDIA Vulkan acceleration structure captures."
    )
    parser.add_argument("capture", type=Path, nargs="+")
    args = parser.parse_args()
    for path in args.capture:
        try:
            report(path)
        except (ValueError, KeyError, OSError, BadZipFile) as error:
            parser.exit(1, f"{path}: {error}\n")


if __name__ == "__main__":
    main()
