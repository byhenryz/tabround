#!/usr/bin/env python3
"""Measure end-to-end Native CLI rounding and verification on fixed tables."""

from __future__ import annotations

import argparse
import csv
from decimal import Decimal
import os
from pathlib import Path
import platform
import random
from statistics import median
import subprocess
from tempfile import TemporaryDirectory
from time import perf_counter_ns


ROOT = Path(__file__).resolve().parent.parent
SIZES = (10, 20, 30, 50)
SEED = 20261130
OPTIONS = ("--decimals", "2")
RAW_UNITS_PER_MILLI = 100_000  # 0.001 / (0.01 / 1_000_000)


def resolve_default_bin() -> Path:
    for rel in (
        "_build/native/release/build/cmd/main/main.exe",
        "_build/native/debug/build/cmd/main/main.exe",
        "_build/native/release/build/src/cmd/main/main.exe",
        "_build/native/debug/build/src/cmd/main/main.exe",
    ):
        cand = ROOT / rel
        if cand.is_file() and os.access(cand, os.X_OK):
            return cand
    return ROOT / "_build/native/release/build/cmd/main/main.exe"


def write_table(path: Path, size: int, rng: random.Random) -> list[list[int]]:
    table = [[rng.randint(-50_000, 50_000) for _ in range(size)] for _ in range(size)]
    with path.open("w", encoding="utf-8", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        for row in table:
            writer.writerow([format(Decimal(value).scaleb(-3), "f") for value in row])
    return table


def run_cli(args: list[str]) -> tuple[int, str]:
    started = perf_counter_ns()
    result = subprocess.run(args, capture_output=True, text=True, check=False, timeout=60)
    elapsed_ns = perf_counter_ns() - started
    if result.returncode:
        raise RuntimeError(f"{args[1]} exited {result.returncode}: {result.stderr.strip()}")
    return elapsed_ns, result.stderr


def exact_raw_error(source_millis: list[list[int]], output_csv: Path) -> int:
    with output_csv.open(encoding="utf-8", newline="") as stream:
        output = list(csv.reader(stream))
    if len(output) != len(source_millis):
        raise RuntimeError("Unexpected number of output rows")

    error = 0
    for before, after in zip(source_millis, output):
        if len(before) != len(after):
            raise RuntimeError("Unexpected number of output columns")
        for original, token in zip(before, after):
            rounded_millis = Decimal(token).scaleb(3)
            error += abs(original - int(rounded_millis)) * RAW_UNITS_PER_MILLI
    return error


def bench_table(
    binary: Path, directory: Path, size: int, repeats: int, rng: random.Random
) -> tuple[float, float, int]:
    source = directory / f"{size}x{size}.csv"
    output = directory / f"{size}x{size}.rounded.csv"
    original = write_table(source, size, rng)
    round_cmd = [str(binary), "round", str(source), "--out", str(output), *OPTIONS]
    verify_cmd = [str(binary), "verify", str(source), str(output), *OPTIONS]

    round_times = []
    verify_times = []
    expected_error = None
    for run in range(repeats + 1):
        round_ns, round_summary = run_cli(round_cmd)
        verify_ns, verify_summary = run_cli(verify_cmd)
        error = exact_raw_error(original, output)
        summary = f"raw_error={error})"
        if summary not in round_summary or summary not in verify_summary:
            raise RuntimeError(f"{size}x{size}: summary disagrees with exact L1 error {error}")
        if run == 0:
            expected_error = error
            continue
        if error != expected_error:
            raise RuntimeError(f"{size}x{size}: exact L1 error changed between runs")
        round_times.append(round_ns)
        verify_times.append(verify_ns)
    return median(round_times) / 1_000_000, median(verify_times) / 1_000_000, error


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bin", type=Path, default=None, help="Path to the Native executable")
    parser.add_argument("--repeats", type=int, default=7, help="Measured runs per size (default: 7)")
    args = parser.parse_args()
    if args.repeats < 1:
        parser.error("--repeats must be at least 1")
    binary = (args.bin if args.bin is not None else resolve_default_bin()).resolve()
    if not binary.is_file() or not os.access(binary, os.X_OK):
        parser.error(f"No executable at {binary}. Run moon build --target native --release first.")

    print(f"{platform.system()} {platform.machine()}, seed {SEED}, "
          f"1 warm-up + {args.repeats} measured runs per table.")
    print("| Size | round (ms) | verify (ms) | round (cells/s) | verify (cells/s) | Exact L1 (raw units) |")
    print("| --- | ---: | ---: | ---: | ---: | ---: |")
    rng = random.Random(SEED)
    with TemporaryDirectory(prefix="tabround_benchmark_") as temp:
        for size in SIZES:
            round_ms, verify_ms, error = bench_table(binary, Path(temp), size, args.repeats, rng)
            print(f"| {size}x{size} | {round_ms:.2f} | {verify_ms:.2f} | "
                  f"{size * size * 1000 / round_ms:,.0f} | "
                  f"{size * size * 1000 / verify_ms:,.0f} | {error:,} |")


if __name__ == "__main__":
    main()
