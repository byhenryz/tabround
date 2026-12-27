#!/usr/bin/env python3
"""Independent Google OR-Tools (CP-SAT) differential oracle and CLI e2e suite for tabround (R6)."""

from __future__ import annotations

import argparse
import csv
import os
import random
import re
import subprocess
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path
from typing import Optional

from ortools.sat.python import cp_model

SUB_SCALE = 1_000_000
ROOT_DIR = Path(__file__).resolve().parent.parent
RAW_ERROR_RE = re.compile(r"raw_error=(\d+)")


def resolve_default_bin() -> Path:
    for rel in (
        "_build/native/release/build/cmd/main/main.exe",
        "_build/native/debug/build/cmd/main/main.exe",
        "_build/native/release/build/src/cmd/main/main.exe",
        "_build/native/debug/build/src/cmd/main/main.exe",
    ):
        cand = ROOT_DIR / rel
        if cand.is_file() and os.access(cand, os.X_OK):
            return cand
    return ROOT_DIR / "_build/native/release/build/cmd/main/main.exe"


@dataclass
class Case:
    name: str
    decimals: int
    preserve_zero: bool
    labeled: bool
    raw_values: list[list[int]]
    locks: list[tuple[int, int, int]]
    row_totals: Optional[list[int]]
    col_totals: Optional[list[int]]


def floor_tick(raw: int) -> int:
    return raw // SUB_SCALE


def ceil_tick(raw: int) -> int:
    return (raw + SUB_SCALE - 1) // SUB_SCALE


def round_half_up_total(raw_total: int) -> int:
    return (raw_total + SUB_SCALE // 2) // SUB_SCALE


def format_fixed(value: int, places: int) -> str:
    if places == 0:
        return str(value)
    sign = "-" if value < 0 else ""
    mag = abs(value)
    scale = 10**places
    whole = mag // scale
    frac = mag % scale
    return f"{sign}{whole}.{frac:0{places}d}"


def format_raw_decimal(raw: int, decimals: int) -> str:
    places = decimals + 6
    text = format_fixed(raw, places)
    if "." in text:
        text = text.rstrip("0").rstrip(".")
    return text


def write_case_csv(path: Path, case: Case) -> None:
    lines: list[str] = []
    m = len(case.raw_values)
    n = len(case.raw_values[0])
    if case.labeled:
        header = "," + ",".join(f"C{j}" for j in range(n))
        lines.append(header)
        for i in range(m):
            cells = ",".join(
                format_raw_decimal(v, case.decimals) for v in case.raw_values[i]
            )
            lines.append(f"R{i},{cells}")
    else:
        for i in range(m):
            cells = ",".join(
                format_raw_decimal(v, case.decimals) for v in case.raw_values[i]
            )
            lines.append(cells)
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def audit_output_csv(case: Case, path: Path) -> int:
    """Check the serialized result and recompute its exact integer L1 objective."""
    m, n = len(case.raw_values), len(case.raw_values[0])
    with path.open(encoding="utf-8", newline="") as stream:
        records = list(csv.reader(stream, strict=True))
    if case.labeled:
        expected_header = ["", *(f"C{j}" for j in range(n))]
        if records[:1] != [expected_header]:
            raise AssertionError(f"{case.name}: output column labels or order changed")
        records = records[1:]
        if [row[:1] for row in records] != [[f"R{i}"] for i in range(m)]:
            raise AssertionError(f"{case.name}: output row labels or order changed")
        records = [row[1:] for row in records]
    if len(records) != m or any(len(row) != n for row in records):
        raise AssertionError(f"{case.name}: output shape differs from the input")

    decimal_places = rf"\.[0-9]{{{case.decimals}}}" if case.decimals else ""
    grid_value = re.compile(r"[+-]?[0-9]+" + decimal_places)
    locked = {(i, j): value for i, j, value in case.locks}
    rows = [0] * m
    cols = [0] * n
    error = 0
    for i, row in enumerate(records):
        for j, token in enumerate(row):
            if grid_value.fullmatch(token) is None:
                raise AssertionError(f"{case.name}: output precision at ({i}, {j}): {token!r}")
            tick = int(token.replace(".", ""))
            raw = case.raw_values[i][j]
            if tick not in (floor_tick(raw), ceil_tick(raw)):
                raise AssertionError(f"{case.name}: non-adjacent output at ({i}, {j})")
            locked_value = locked.get((i, j))
            if locked_value is None:
                error += abs(tick * SUB_SCALE - raw)
            elif tick != locked_value:
                raise AssertionError(f"{case.name}: output changed the lock at ({i}, {j})")
            rows[i] += tick
            cols[j] += tick

    if case.row_totals is not None and case.col_totals is not None:
        if rows != case.row_totals or cols != case.col_totals:
            raise AssertionError(f"{case.name}: output does not match the explicit margins")
    else:
        for rounded, original in ((rows, case.raw_values), (cols, zip(*case.raw_values))):
            for tick, cells in zip(rounded, original):
                raw = sum(cells)
                if not floor_tick(raw) <= tick <= ceil_tick(raw):
                    raise AssertionError(f"{case.name}: output margin is outside adjacent ticks")
        if sum(rows) != round_half_up_total(sum(map(sum, case.raw_values))):
            raise AssertionError(f"{case.name}: output does not match the automatic total")
    return error


def build_cli_flags(case: Case) -> list[str]:
    flags: list[str] = ["--decimals", str(case.decimals)]
    if case.preserve_zero:
        flags.append("--preserve-zero")
    if case.row_totals is not None and case.col_totals is not None:
        flags.extend(
            [
                "--row-totals",
                ",".join(format_fixed(v, case.decimals) for v in case.row_totals),
                "--col-totals",
                ",".join(format_fixed(v, case.decimals) for v in case.col_totals),
            ]
        )
    for r, c, val in case.locks:
        flags.extend(["--lock", f"{r},{c},{format_fixed(val, case.decimals)}"])
    return flags


def solve_with_ortools(case: Case) -> tuple[str, Optional[int]]:
    """Direct integer-variable CP-SAT formulation independent of network flow."""
    m = len(case.raw_values)
    n = len(case.raw_values[0])
    lock_map = {(r, c): v for r, c, v in case.locks}

    model = cp_model.CpModel()
    y: list[list[cp_model.IntVar]] = []
    err_terms: list[cp_model.IntVar] = []

    for i in range(m):
        row_vars: list[cp_model.IntVar] = []
        for j in range(n):
            raw = case.raw_values[i][j]
            lo = floor_tick(raw)
            hi = ceil_tick(raw)
            if (i, j) in lock_map:
                v = lock_map[(i, j)]
                var = model.NewIntVar(v, v, f"y_{i}_{j}")
            elif case.preserve_zero and raw == 0:
                var = model.NewIntVar(0, 0, f"y_{i}_{j}")
            else:
                var = model.NewIntVar(lo, hi, f"y_{i}_{j}")
            row_vars.append(var)

            if (i, j) not in lock_map:
                err = model.NewIntVar(0, SUB_SCALE, f"e_{i}_{j}")
                model.Add(err >= var * SUB_SCALE - raw)
                model.Add(err >= raw - var * SUB_SCALE)
                err_terms.append(err)
        y.append(row_vars)

    if case.row_totals is not None and case.col_totals is not None:
        for i in range(m):
            model.Add(sum(y[i][j] for j in range(n)) == case.row_totals[i])
        for j in range(n):
            model.Add(sum(y[i][j] for i in range(m)) == case.col_totals[j])
    else:
        for i in range(m):
            raw_row = sum(case.raw_values[i])
            model.Add(sum(y[i][j] for j in range(n)) >= floor_tick(raw_row))
            model.Add(sum(y[i][j] for j in range(n)) <= ceil_tick(raw_row))
        for j in range(n):
            raw_col = sum(case.raw_values[i][j] for i in range(m))
            model.Add(sum(y[i][j] for i in range(m)) >= floor_tick(raw_col))
            model.Add(sum(y[i][j] for i in range(m)) <= ceil_tick(raw_col))
        raw_total = sum(sum(r) for r in case.raw_values)
        model.Add(
            sum(y[i][j] for i in range(m) for j in range(n))
            == round_half_up_total(raw_total)
        )

    objective = sum(err_terms)
    model.Minimize(objective)
    solver = cp_model.CpSolver()
    solver.parameters.num_search_workers = 4
    status = solver.Solve(model)
    if status == cp_model.OPTIMAL:
        return "OPTIMAL", solver.Value(objective)
    if status == cp_model.INFEASIBLE:
        return "INFEASIBLE", None
    raise RuntimeError(
        f"OR-Tools returned unexpected status {solver.StatusName(status)} on {case.name}"
    )


def gen_random_raw_matrix(
    rng: random.Random,
    m: int,
    n: int,
    include_negatives: bool,
    zero_prob: float,
    int_prob: float,
) -> list[list[int]]:
    matrix: list[list[int]] = []
    for _ in range(m):
        row: list[int] = []
        for _ in range(n):
            p = rng.random()
            if p < zero_prob:
                row.append(0)
            else:
                whole = rng.randint(-50, 50) if include_negatives else rng.randint(0, 80)
                if rng.random() < int_prob:
                    frac = 0
                else:
                    # Mix of fine fractions and near-ties
                    frac = rng.choice(
                        [
                            rng.randint(1, SUB_SCALE - 1),
                            500_000,
                            500_001,
                            499_999,
                            250_000,
                            750_000,
                        ]
                    )
                row.append(whole * SUB_SCALE + frac)
        matrix.append(row)
    return matrix


def generate_30_cases(seed: int = 20261130) -> list[Case]:
    rng = random.Random(seed)
    dims = [
        (10, 10), (10, 12), (12, 10), (12, 15), (14, 14),
        (15, 18), (16, 16), (18, 12), (20, 15), (20, 20),
        (22, 18), (24, 24), (25, 20), (28, 16), (30, 30),
        (10, 15), (13, 13), (15, 25), (17, 19), (20, 25),
        (21, 14), (25, 25), (27, 22), (30, 20), (30, 30),
        (10, 10), (14, 16), (18, 18), (22, 22), (30, 25),
    ]
    cases: list[Case] = []
    for idx, (m, n) in enumerate(dims):
        decimals = idx % 5
        labeled = (idx % 2 == 0)
        preserve_zero = (idx % 3 == 0)
        include_neg = (idx % 4 != 1)
        raw = gen_random_raw_matrix(
            rng, m, n, include_negatives=include_neg, zero_prob=0.12, int_prob=0.1
        )
        mode = idx % 6
        locks: list[tuple[int, int, int]] = []
        row_totals: Optional[list[int]] = None
        col_totals: Optional[list[int]] = None

        if mode == 0:
            # Automatic margins, unlocked (always feasible)
            kind = "auto_unlocked"
        elif mode == 1:
            # Explicit margins generated from a known valid grid choice + locks (feasible)
            kind = "explicit_locked_feasible"
            choice = [
                [
                    floor_tick(raw[i][j])
                    if raw[i][j] % SUB_SCALE == 0
                    else rng.choice([floor_tick(raw[i][j]), ceil_tick(raw[i][j])])
                    for j in range(n)
                ]
                for i in range(m)
            ]
            row_totals = [sum(r) for r in choice]
            col_totals = [sum(choice[i][j] for i in range(m)) for j in range(n)]
            coords = [(i, j) for i in range(m) for j in range(n)]
            rng.shuffle(coords)
            for r, c in coords[: max(3, (m * n) // 12)]:
                locks.append((r, c, choice[r][c]))
        elif mode == 2:
            # Automatic margins with a few random locks (mostly feasible, occasionally infeasible)
            kind = "auto_locked_mixed"
            coords = [
                (i, j)
                for i in range(m)
                for j in range(n)
                if raw[i][j] % SUB_SCALE != 0
            ]
            rng.shuffle(coords)
            for r, c in coords[: max(4, (m + n) // 4)]:
                v = rng.choice([floor_tick(raw[r][c]), ceil_tick(raw[r][c])])
                locks.append((r, c, v))
        elif mode == 3:
            # Explicit margins from valid choice, unlocked (feasible)
            kind = "explicit_unlocked"
            choice = [
                [
                    floor_tick(raw[i][j])
                    if raw[i][j] % SUB_SCALE == 0
                    else rng.choice([floor_tick(raw[i][j]), ceil_tick(raw[i][j])])
                    for j in range(n)
                ]
                for i in range(m)
            ]
            row_totals = [sum(r) for r in choice]
            col_totals = [sum(choice[i][j] for i in range(m)) for j in range(n)]
        elif mode == 4:
            # Deliberate global min-cut infeasibility (local checks pass, bipartite cut fails)
            kind = "explicit_mincut_infeasible"
            raw = [[400_000 for _ in range(n)] for _ in range(m)]
            row_totals = [1] * m
            col_totals = [1] * n
            # If m != n adjust totals so sum(row_totals) == sum(col_totals) while keeping local feasible
            if m < n:
                col_totals = [1] * m + [0] * (n - m)
            elif m > n:
                row_totals = [1] * n + [0] * (m - n)
            # Lock rows 0, 1 on all columns except col 0 -> rows 0 & 1 both need 1 increment from col 0 (cap 1)
            for r in (0, 1):
                for c in range(1, n):
                    locks.append((r, c, 0))
            row_totals[0] = 1
            row_totals[1] = 1
            col_totals[0] = 1
            # Re-balance sums if needed
            diff = sum(row_totals) - sum(col_totals)
            if diff > 0:
                for c in range(1, n):
                    add = min(diff, m - 2 - col_totals[c])
                    if add > 0:
                        col_totals[c] += add
                        diff -= add
            elif diff < 0:
                diff = -diff
                for r in range(2, m):
                    add = min(diff, n - row_totals[r])
                    if add > 0:
                        row_totals[r] += add
                        diff -= add
        else:
            # Automatic mode forced infeasible by locking most cells to floor or ceil
            kind = "auto_locked_infeasible"
            raw = [[400_000 for _ in range(n)] for _ in range(m)]
            # Original total is 0.4 * m * n -> rounded target > 0.
            # Lock almost every cell to 0 so max total < target.
            target = round_half_up_total(400_000 * m * n)
            keep_free = max(0, target - 2)
            all_coords = [(i, j) for i in range(m) for j in range(n)]
            for r, c in all_coords[keep_free:]:
                locks.append((r, c, 0))

        cases.append(
            Case(
                name=f"case_{idx + 1:02d}_{m}x{n}_d{decimals}_{kind}",
                decimals=decimals,
                preserve_zero=preserve_zero,
                labeled=labeled,
                raw_values=raw,
                locks=locks,
                row_totals=row_totals,
                col_totals=col_totals,
            )
        )
    return cases


def run_cli(binary: Path, args: list[str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [str(binary), *args],
        capture_output=True,
        text=True,
        check=False,
    )


def run_cli_e2e_checks(binary: Path) -> None:
    examples = ROOT_DIR / "examples"
    with tempfile.TemporaryDirectory(prefix="tabround_e2e_") as tmp:
        tmp_dir = Path(tmp)

        # 1. Conflict table: round -> verify + stdout mode
        out1 = tmp_dir / "conflict_out.csv"
        flags1 = ["--row-totals", "3,3", "--col-totals", "3,3"]
        res = run_cli(binary, ["round", str(examples / "conflict.csv"), "--out", str(out1), *flags1])
        assert res.returncode == 0, f"conflict round failed: {res.stderr}"
        assert "raw_error=2000000" in res.stderr, f"unexpected stderr: {res.stderr}"
        ver = run_cli(binary, ["verify", str(examples / "conflict.csv"), str(out1), *flags1])
        assert ver.returncode == 0, f"conflict verify failed: {ver.stderr}"

        # Stdout mode
        res_stdout = run_cli(binary, ["round", str(examples / "conflict.csv"), *flags1])
        assert res_stdout.returncode == 0 and res_stdout.stdout == out1.read_text(encoding="utf-8")

        # 2. Percent table: decimals=2, preserve-zero, auto margins -> 100.00
        out2 = tmp_dir / "percent_out.csv"
        flags2 = ["--decimals", "2", "--preserve-zero"]
        res = run_cli(binary, ["round", str(examples / "percent.csv"), "--out", str(out2), *flags2])
        assert res.returncode == 0, f"percent round failed: {res.stderr}"
        assert "total=100.00" in res.stderr, f"unexpected stderr: {res.stderr}"
        assert "North,0.00," in out2.read_text(encoding="utf-8")
        ver = run_cli(binary, ["verify", str(examples / "percent.csv"), str(out2), *flags2])
        assert ver.returncode == 0, f"percent verify failed: {ver.stderr}"

        # 3. Locked table: unique [[2, 1], [1, 2]]
        out3 = tmp_dir / "locked_out.csv"
        flags3 = ["--row-totals", "3,3", "--col-totals", "3,3", "--lock", "0,0,2"]
        res = run_cli(binary, ["round", str(examples / "locked.csv"), "--out", str(out3), *flags3])
        assert res.returncode == 0, f"locked round failed: {res.stderr}"
        assert out3.read_text(encoding="utf-8") == ",Col1,Col2\nRow1,2,1\nRow2,1,2\n"
        ver = run_cli(binary, ["verify", str(examples / "locked.csv"), str(out3), *flags3])
        assert ver.returncode == 0, f"locked verify failed: {ver.stderr}"

        # 4. Infeasible table: exit 1 and must NOT write output file
        out4 = tmp_dir / "infeasible_out.csv"
        flags4 = [
            "--row-totals", "1,1,1",
            "--col-totals", "1,1,1",
            "--lock", "0,1,0",
            "--lock", "0,2,0",
            "--lock", "1,1,0",
            "--lock", "1,2,0",
        ]
        res = run_cli(binary, ["round", str(examples / "infeasible.csv"), "--out", str(out4), *flags4])
        assert res.returncode == 1, f"expected exit 1, got {res.returncode}: {res.stderr}"
        assert not out4.exists(), "output file must not be written when infeasible"
        assert "[0, 1]" in res.stderr and "[0]" in res.stderr, f"missing mincut info: {res.stderr}"

        # 5. Tampered output -> verify exit 1
        tampered = tmp_dir / "tampered.csv"
        tampered.write_text(",Col1,Col2\nRow1,1,1\nRow2,2,2\n", encoding="utf-8")
        ver = run_cli(binary, ["verify", str(examples / "conflict.csv"), str(tampered), *flags1])
        assert ver.returncode == 1, f"expected exit 1 on tampered output, got {ver.returncode}"

        # 6. Off-grid output -> verify exit 1
        offgrid = tmp_dir / "offgrid.csv"
        offgrid.write_text(",Col1,Col2\nRow1,1.5,1.5\nRow2,1.5,1.5\n", encoding="utf-8")
        ver = run_cli(binary, ["verify", str(examples / "conflict.csv"), str(offgrid), *flags1])
        assert ver.returncode == 1, f"expected exit 1 on off-grid output, got {ver.returncode}"

        # 7. Swapped labels -> verify exit 1
        bad_labels = tmp_dir / "bad_labels.csv"
        bad_labels.write_text(",Col2,Col1\nRow1,1,2\nRow2,2,1\n", encoding="utf-8")
        ver = run_cli(binary, ["verify", str(examples / "conflict.csv"), str(bad_labels), *flags1])
        assert ver.returncode == 1, f"expected exit 1 on mismatched labels, got {ver.returncode}"

        # 8. Bad CSV -> exit 2
        bad_csv = tmp_dir / "bad.csv"
        bad_csv.write_text("1,2\n3\n", encoding="utf-8")
        res = run_cli(binary, ["round", str(bad_csv)])
        assert res.returncode == 2, f"expected exit 2 on ragged CSV, got {res.returncode}"
        ver = run_cli(binary, ["verify", str(examples / "conflict.csv"), str(bad_csv), *flags1])
        assert ver.returncode == 2, f"expected exit 2 on malformed output CSV, got {ver.returncode}"

        # 9. Same-file input == output -> exit 2 and file untouched
        same_copy = tmp_dir / "same.csv"
        original_bytes = (examples / "conflict.csv").read_bytes()
        same_copy.write_bytes(original_bytes)
        res = run_cli(binary, ["round", str(same_copy), "--out", str(same_copy), *flags1])
        assert res.returncode == 2, f"expected exit 2 on input==output, got {res.returncode}"
        assert same_copy.read_bytes() == original_bytes, "input file was modified on same-file error"

    # Close the read end before spawning so a real write raises SIGPIPE on POSIX.
    read_fd, write_fd = os.pipe()
    os.close(read_fd)
    with os.fdopen(write_fd, "wb") as closed_pipe:
        result = subprocess.run(
            [str(binary), "round", str(examples / "conflict.csv")],
            stdout=closed_pipe,
            stderr=subprocess.PIPE,
            text=True,
            restore_signals=True,
            timeout=10,
            check=False,
        )
        diagnostic = subprocess.run(
            [str(binary), "round", str(examples / "conflict.csv"), "--decimals", "5"],
            stdout=subprocess.PIPE,
            stderr=closed_pipe,
            restore_signals=True,
            timeout=10,
            check=False,
        )
    assert result.returncode == 2, f"broken stdout: expected exit 2, got {result.returncode}"
    assert "failed to write to stdout" in result.stderr, result.stderr

    assert diagnostic.returncode == 2, f"broken stderr: expected exit 2, got {diagnostic.returncode}"

    print("CLI end-to-end suite: 11/11 scenarios passed.")


def main() -> int:
    parser = argparse.ArgumentParser(description="OR-Tools differential oracle for tabround.")
    parser.add_argument("--bin", type=Path, default=None, help="Path to tabround native binary")
    parser.add_argument("--seed", type=int, default=20261130, help="Fixed RNG seed")
    parser.add_argument("--skip-e2e", action="store_true", help="Skip CLI example/error suite")
    args = parser.parse_args()

    binary: Path = (args.bin if args.bin is not None else resolve_default_bin()).resolve()
    if not binary.is_file() or not os.access(binary, os.X_OK):
        print(
            f"error: native binary not found or not executable at {binary}. Run `moon build --target native --release` first.",
            file=sys.stderr,
        )
        return 2

    cases = generate_30_cases(seed=args.seed)
    optimal_count = 0
    infeasible_count = 0

    with tempfile.TemporaryDirectory(prefix="tabround_oracle_") as tmp:
        tmp_dir = Path(tmp)
        for case in cases:
            status, expected_obj = solve_with_ortools(case)
            in_csv = tmp_dir / f"{case.name}.in.csv"
            out_csv = tmp_dir / f"{case.name}.out.csv"
            write_case_csv(in_csv, case)
            flags = build_cli_flags(case)

            res = run_cli(binary, ["round", str(in_csv), "--out", str(out_csv), *flags])
            if status == "OPTIMAL":
                optimal_count += 1
                if res.returncode != 0:
                    raise AssertionError(
                        f"{case.name}: OR-Tools OPTIMAL ({expected_obj}), but tabround exited {res.returncode}: {res.stderr}"
                    )
                m_err = RAW_ERROR_RE.search(res.stderr)
                if not m_err:
                    raise AssertionError(
                        f"{case.name}: missing raw_error in tabround stderr: {res.stderr}"
                    )
                actual_obj = audit_output_csv(case, out_csv)
                if actual_obj != expected_obj:
                    raise AssertionError(
                        f"{case.name}: objective mismatch: CSV={actual_obj}, OR-Tools={expected_obj}"
                    )
                if int(m_err.group(1)) != actual_obj:
                    raise AssertionError(
                        f"{case.name}: objective summary mismatch: CSV={actual_obj}, stderr={m_err.group(1)}"
                    )
                ver = run_cli(binary, ["verify", str(in_csv), str(out_csv), *flags])
                if ver.returncode != 0:
                    raise AssertionError(
                        f"{case.name}: tabround verify failed on its own output: {ver.stderr}"
                    )
            else:
                infeasible_count += 1
                if res.returncode != 1:
                    raise AssertionError(
                        f"{case.name}: OR-Tools INFEASIBLE, but tabround exited {res.returncode}: {res.stderr}"
                    )
                if out_csv.exists():
                    raise AssertionError(
                        f"{case.name}: tabround wrote {out_csv} despite infeasibility"
                    )

    print(
        f"OR-Tools differential oracle: {len(cases)}/{len(cases)} passed "
        f"({optimal_count} OPTIMAL exact-objective matches, {infeasible_count} INFEASIBLE matches)."
    )
    if not args.skip_e2e:
        run_cli_e2e_checks(binary)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
