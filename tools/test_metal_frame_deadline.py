#!/usr/bin/env python3
"""Unit tests for the offline per-head refresh attribution report."""
import json
from pathlib import Path
import tempfile
import unittest

from metal_frame_deadline import analyze_capture


class DeadlineReportTests(unittest.TestCase):
    def test_refresh_overrun_writer_join_and_missing_fence(self):
        with tempfile.TemporaryDirectory() as directory:
            capture = Path(directory)
            raw = capture / "capture"
            raw.mkdir()
            phase = {
                "timebase": {"numer": 1, "denom": 1},
                "phases": [{
                    "phase": "1", "gate": ["2026-12-02 14:11:59.000000", "2026-12-02 14:12:01.000000"],
                    "flips_with_verified_vt_pts_by_head": [2, 0],
                    "distinct_verified_pts_frames_by_head": [2, 0],
                }],
            }
            (raw / "dual-head-verified-reachability.json").write_text(json.dumps(phase))
            lines = []

            def record(seconds, kind, **fields):
                wall = f"2026-12-02 14:12:00.{int(seconds * 1000):06d}"
                body = " ".join(f"{key}={value}" for key, value in fields.items())
                lines.append(f"{wall} NMFRAME event={kind} t={int(seconds * 1_000_000_000)} {body}\n")

            for flip, sid, writer, base in ((1, 7, 10, 1), (2, 8, 20, 2)):
                record(base - 0.001, "writer_handoff", pid=205, proc="WindowServer", session=55,
                       cb=flip, part=0, sid=sid, writer=writer, pub=1, closed=1)
                record(base - 0.002, "gpu_done", pid=205, proc="WindowServer", session=55,
                       cb=flip, part=0, ok=1)
                record(base, "copy_begin", head=0, head_space="kms", flip=flip, sid=sid,
                       writer=writer, pipe=0)
                record(base + 0.0011, "copy_check", head=0, head_space="kms", flip=flip,
                       sid=sid, writer=writer, valid=1, copy_end=int((base + 0.001) * 1e9), pipe=0)
                record(base + 0.004, "swap", head=0, head_space="kms", flip=flip, sid=sid,
                       writer=writer, pipe=0)
                latch_delay = 0.016 if flip == 1 else 0.036
                record(base + 0.004 + latch_delay, "latch", head=0, head_space="kms", flip=flip,
                       sid=sid, writer=writer, pipe=0)
            record(1.005, "p010_upload", pid=205, proc="WindowServer", sid=70, seed=12, route="pool_cold")
            record(1.006, "p010_fence", pid=205, proc="WindowServer", sid=70, seed=12, wait_ns=5000)
            # A duplicate log-stream copy has the same event identity and must not inflate counts.
            lines.append(lines[0].replace("14:12:00.000000", "14:12:00.000100"))
            (raw / "frames.log").write_text("".join(lines))

            report = analyze_capture(capture, {0: 60.0})
            head = report["phases"][0]["heads"][0]
            self.assertEqual(head["valid_copy_check_count"], 2)
            self.assertEqual(head["swap_to_latch"]["count"], 2)
            self.assertEqual(head["estimated_late_over_one_refresh_count"], 1)
            self.assertEqual(head["compositor_gpu_done_relative_to_copy"]["done_before_copy_begin"], 2)
            self.assertEqual(head["pts_linkage"]["verified_source_pts_flips_aggregate"], 2)
            self.assertEqual(report["p010_fence_event_count"], 1)
            self.assertIn("not joined to individual timing rows", head["pts_linkage"]["scope"])

    def test_writer_zero_and_unpaired_flip_are_reported(self):
        with tempfile.TemporaryDirectory() as directory:
            capture = Path(directory)
            raw = capture / "capture"
            raw.mkdir()
            phase = {"timebase": {"numer": 1, "denom": 1},
                     "phases": [{"phase": "1", "gate": ["2026-12-02 14:11:59.000000",
                                                                    "2026-12-02 14:12:01.000000"],
                                  "flips_with_verified_vt_pts_by_head": [0, 0],
                                  "distinct_verified_pts_frames_by_head": [0, 0]}]}
            (raw / "dual-head-verified-reachability.json").write_text(json.dumps(phase))
            events = [
                "2026-12-02 14:12:00.000000 NMFRAME event=copy_begin t=1000000000 head=0 head_space=kms flip=1 sid=7 writer=0 pipe=0\n",
                "2026-12-02 14:12:00.001000 NMFRAME event=copy_check t=1001000000 head=0 head_space=kms flip=1 sid=7 writer=0 valid=0 copy_end=1000500000 pipe=0\n",
                "2026-12-02 14:12:00.002000 NMFRAME event=swap t=1002000000 head=0 head_space=kms flip=1 sid=7 writer=0 pipe=0\n",
                "2026-12-02 14:12:00.018000 NMFRAME event=latch t=1018000000 head=0 head_space=kms flip=1 sid=7 writer=0 pipe=0\n",
                "2026-12-02 14:12:00.019000 NMFRAME event=swap t=1019000000 head=0 head_space=kms flip=2 sid=9 writer=4 pipe=0\n",
            ]
            (raw / "frames.log").write_text("".join(events))
            report = analyze_capture(capture, {0: 60.0})
            head = report["phases"][0]["heads"][0]
            self.assertEqual(head["paired_swap_latch_count"], 1)
            self.assertEqual(head["incomplete_or_conflicting_copy_count"], 1)
            self.assertEqual(head["writer_zero_count"], 1)
            self.assertEqual(head["estimated_late_over_one_refresh_count"], 0)
            self.assertEqual(report["p010_fence_event_count"], 0)


if __name__ == "__main__":
    unittest.main()
