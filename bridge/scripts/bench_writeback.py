#!/usr/bin/env python3
"""AC5 Release performance measurement protocol for PA-27 single isolated preview.

Protocol (GEMINI.md + 27-writeback.md AC5):
- Same Mac, Release build of pa-bridge, fixed synthetic data, isolated temp HOME + explicit --data
  against the real installed spaces-darwin-arm64 binary over stdio.
- Measures one write-preview single-field diff preview for one synthetic record e2
  (process startup, handshake, schema read, double entity read, digest output).
- 5 warmups + 30 measured runs, sorted 29th sample (1-indexed -> index 28) is P95.
- Never drops timeouts or outliers; failures counted; budget <= 1000 ms.
"""
import argparse
import json
import os
import platform
import pathlib
import subprocess
import tempfile
import time

from demo_replay import sha256_file
from demo_writeback import writeback_fixture
from spaces_discovery import resolve_spaces_bin


def run_single_preview(bridge_bin: str, spaces_bin: str, data_dir: pathlib.Path, home_dir: pathlib.Path, timeout_sec: float = 30.0):
    env = {
        "HOME": str(home_dir),
        "TMPDIR": str(home_dir),
        "PATH": "/usr/bin:/bin",
        "PERSONA_SPACES_DATA": str(data_dir),
    }
    cmd = [
        bridge_bin, "write-preview",
        "--data", str(data_dir),
        "--spaces-bin", spaces_bin,
        "--space", "s1",
        "--category", "expense",
        "--id", "e2",
        "--allow", "s1:expense",
        "--field", "note",
        "--value", "周六地铁前午饭（已核对）",
        "--clock", "2026-12-26T04:34:00Z",
        "--format", "json",
    ]
    t0 = time.perf_counter()
    timed_out = False
    p = None
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, env=env, cwd=str(home_dir), timeout=timeout_sec)
    except subprocess.TimeoutExpired:
        timed_out = True
    elapsed_ms = round((time.perf_counter() - t0) * 1000.0, 3)

    ok = not timed_out and p is not None and p.returncode == 0
    if ok:
        try:
            j = json.loads(p.stdout)
            ok = (
                j.get("mode") == "single_field_diff_preview"
                and j.get("status") == "preview_only"
                and j.get("write_performed") is False
                and j.get("entity_id") == "e2"
                and j.get("field") == "note"
                and j.get("old_value") == "周六地铁前午饭"
                and j.get("new_value") == "周六地铁前午饭（已核对）"
                and bool(j.get("preview_digest"))
                and "DO_NOT_LEAK" not in p.stdout
            )
        except (ValueError, TypeError, AttributeError):
            ok = False

    return {
        "elapsed_ms": elapsed_ms,
        "exit_code": p.returncode if p is not None else -1,
        "timed_out": timed_out,
        "ok": ok,
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--bridge-bin", required=True)
    parser.add_argument("--spaces-bin", default=None)
    parser.add_argument("--warmups", type=int, default=5)
    parser.add_argument("--runs", type=int, default=30)
    parser.add_argument("--budget-ms", type=float, default=1000.0)
    parser.add_argument("--out", default=None)
    args = parser.parse_args()
    args.bridge_bin = os.path.abspath(args.bridge_bin)
    try:
        args.spaces_bin = resolve_spaces_bin(args.spaces_bin)
    except FileNotFoundError as exc:
        raise SystemExit(str(exc))

    if not os.path.isfile(args.bridge_bin):
        raise SystemExit("Release bridge binary not found: " + args.bridge_bin)
    if not (os.path.isfile(args.spaces_bin) and os.access(args.spaces_bin, os.X_OK)):
        raise SystemExit("Spaces binary not found or not executable: " + args.spaces_bin)

    fixture = writeback_fixture()

    with tempfile.TemporaryDirectory(prefix="pa27-bench-") as root_str:
        root = pathlib.Path(root_str)
        data_dir = root / "data"
        home_dir = root / "home"
        data_dir.mkdir()
        home_dir.mkdir()
        data_file = data_dir / "spaces.json"
        data_file.write_bytes(json.dumps(fixture, ensure_ascii=False, sort_keys=True).encode("utf-8"))
        hash_before = sha256_file(data_file)

        warmup_samples = []
        for idx in range(1, args.warmups + 1):
            s = run_single_preview(args.bridge_bin, args.spaces_bin, data_dir, home_dir)
            s["run"] = idx
            warmup_samples.append(s)

        measured_samples = []
        for idx in range(1, args.runs + 1):
            s = run_single_preview(args.bridge_bin, args.spaces_bin, data_dir, home_dir)
            s["run"] = idx
            measured_samples.append(s)

        hash_after = sha256_file(data_file)
        assert hash_after == hash_before, "Fixture modified during preview benchmark!"

    values = [s["elapsed_ms"] for s in measured_samples]
    sorted_values = sorted(values)
    failures = sum(1 for s in measured_samples if not s["ok"])
    if len(sorted_values) == 30:
        p95_index = 28
    else:
        p95_index = max(0, min(len(sorted_values) - 1, int(len(sorted_values) * 0.95) - 1))
    p95_ms = sorted_values[p95_index]
    p50_ms = sorted_values[len(sorted_values) // 2]

    result = {
        "protocol": "5 warmups + 30 measured runs, sorted 29th (1-indexed) = P95, no outlier removal",
        "device": "%s %s %s" % (platform.system(), platform.mac_ver()[0], platform.machine()),
        "build_configuration": "Release",
        "workload": "single isolated preview: write-preview single-field diff for one synthetic record (CLI startup + handshake + schema + double query + digest)",
        "dataset": "1 space, 2 categories (expense: e2 + e3, secret: e9 hidden)",
        "baseline_p95_ms": "unsupported (no write-preview in base 5e468dd; existing read benchmark re-run separately)",
        "budget_ms": args.budget_ms,
        "warmups_count": args.warmups,
        "measured_count": args.runs,
        "failures": failures,
        "min_ms": sorted_values[0],
        "p50_ms": p50_ms,
        "p95_ms": p95_ms,
        "max_ms": sorted_values[-1],
        "within_budget": (failures == 0 and p95_ms <= args.budget_ms),
        "fixture_sha256_unchanged": (hash_before == hash_after),
        "raw_elapsed_ms_samples": values,
        "sorted_elapsed_ms_samples": sorted_values,
        "warmup_records": warmup_samples,
        "measured_records": measured_samples,
    }

    rendered = json.dumps(result, ensure_ascii=False, indent=2) + "\n"
    if args.out:
        out_path = pathlib.Path(args.out)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(rendered, encoding="utf-8")

    print(
        "AC5 Writeback Single Preview Benchmark: runs=%d, failures=%d, "
        "min=%.3f ms, p50=%.3f ms, P95(29th)=%.3f ms, max=%.3f ms (budget <= %.0f ms)"
        % (args.runs, failures, result["min_ms"], p50_ms, p95_ms, result["max_ms"], args.budget_ms)
    )
    if failures > 0 or p95_ms > args.budget_ms:
        print("FAIL: Exceeded budget or had failures!")
        return 1
    print("PASS AC5 single isolated preview P95 within budget.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
