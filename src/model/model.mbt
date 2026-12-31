///|
/// Constraint pinning cell `(row, col)` to an adjacent grid tick `value`.
pub(all) struct LockedCell {
  row : Int32
  col : Int32
  value : Int64
}

///|
/// Configuration for controlled rounding (decimal places, zero preservation,
/// locked cells, and optional paired explicit row/column totals).
pub(all) struct RoundOptions {
  decimals : Int32
  preserve_zero : Bool
  locks : Array[LockedCell]
  row_totals : Array[Int64]?
  col_totals : Array[Int64]?
}

///|
pub extend RoundOptions with Default::{default}

///|
pub impl Default for RoundOptions with fn default() {
  {
    decimals: 0,
    preserve_zero: false,
    locks: [],
    row_totals: None,
    col_totals: None,
  }
}

///|
/// Complete controlled-rounding problem specification with raw matrix and options.
pub(all) struct TableSpec {
  values : Array[Array[Int64]]
  options : RoundOptions
}

///|
/// Construct a `TableSpec` from raw fixed-point values and rounding options.
pub fn TableSpec::new(
  values : Array[Array[Int64]],
  options~ : RoundOptions = RoundOptions::default(),
) -> TableSpec {
  { values, options, }
}

///|
/// Verified controlled-rounding solution in output ticks with exact raw-unit L1 error.
#derive(Eq, Debug)
pub(all) struct RoundResult {
  values : Array[Array[Int64]]
  row_totals : Array[Int64]
  col_totals : Array[Int64]
  total : Int64
  // Non-locked L1 error in raw units.
  error : Int64
}

///|
/// Closed integer interval `[lo, hi]` in output ticks.
#derive(Eq, Debug)
pub(all) struct Interval {
  lo : Int64
  hi : Int64
}

///|
/// Table axis (`Row` or `Column`) used in infeasibility diagnostics.
#derive(Eq, Debug)
pub(all) enum Axis {
  Row
  Column
}

///|
/// Structured explanation of why a controlled-rounding problem is infeasible.
#derive(Eq, Debug)
pub(all) enum InfeasibleDiag {
  LocalConflict(Axis, Int32, Interval, Interval, Int64)
  TotalConflict(Int64, Interval, Int64)
  MinCut(Array[Int32], Array[Int32], Int64)
}

///|
/// Error returned by `solve` for either malformed input or infeasible constraints.
#derive(Eq, Debug)
pub(all) enum TabRoundError {
  InvalidInput(String)
  Infeasible(InfeasibleDiag)
}

///|
/// Error returned by `verify` / `verify_values` when spec or candidate output fails.
#derive(Eq, Debug)
pub(all) enum VerifyError {
  InvalidSpec(String)
  InvalidResult(String)
}

///|
/// Validated row/column margin intervals, target grand total, and lock grid.
pub struct Constraints {
  rows : Array[Interval]
  cols : Array[Interval]
  total : Int64
  locks : Array[Array[Int64?]]
}

///|
/// Validate `spec` and derive row/column margin intervals, grand total, and lock grid.
#warnings("-result_error_return")
pub fn validate_spec(spec : TableSpec) -> Result[Constraints, InputError] {
  Ok(validate(spec)) catch {
    error => Err(error)
  }
}

///|
fn validate(spec : TableSpec) -> Constraints raise InputError {
  let { decimals, locks, row_totals, col_totals, .. } = spec.options
  guard decimals >= 0 && decimals <= 4 else {
    raise InputError("decimals: expected 0..4")
  }
  guard !spec.values.is_empty() && !spec.values[0].is_empty() else {
    raise InputError("values: expected a nonempty matrix")
  }
  let m = spec.values.length()
  let n = spec.values[0].length()
  for i, row in spec.values {
    guard row.length() == n else {
      raise InputError("values[\{i}]: expected \{n} columns")
    }
  }
  let locked = Array::makei(m, _ => Array::make(n, None))
  for k, lock in locks {
    let { row, col, value, } = lock
    guard row >= 0 && row < m && col >= 0 && col < n else {
      raise InputError("locks[\{k}]: coordinates out of range")
    }
    guard locked[row][col] is None else {
      raise InputError("locks[\{k}]: duplicate coordinates")
    }
    let raw = spec.values[row][col]
    guard value == floor_tick(raw) || value == ceil_tick(raw) else {
      raise InputError("locks[\{k}]: value must be an adjacent grid point")
    }
    locked[row][col] = Some(value)
  }
  let (rows, cols, total) = match (row_totals, col_totals) {
    (Some(rs), Some(cs)) => {
      guard rs.length() == m && cs.length() == n else {
        raise InputError(
          "row_totals / col_totals: lengths must match the table",
        )
      }
      let row_total = sum(rs, "row_totals")
      guard row_total == sum(cs, "col_totals") else {
        raise InputError("row_totals / col_totals: sums must agree")
      }
      (
        rs.map(v => { lo: v, hi: v, }),
        cs.map(v => { lo: v, hi: v, }),
        row_total,
      )
    }
    (None, None) => automatic_margins(spec.values, n)
    _ => raise InputError("row_totals / col_totals: provide both or neither")
  }
  { rows, cols, total, locks: locked, }
}

///|
fn sum(values : Array[Int64], field : String) -> Int64 raise InputError {
  let mut total = 0L
  for value in values {
    total = checked_add(total, value, field)
  }
  total
}

///|
fn automatic_margins(
  values : Array[Array[Int64]],
  n : Int32,
) -> (Array[Interval], Array[Interval], Int64) raise InputError {
  let rows = []
  let columns = Array::make(n, 0L)
  let mut total = 0L
  for i, row in values {
    let row_total = sum(row, "raw row \{i}")
    rows.push(adjacent(row_total))
    total = checked_add(total, row_total, "raw total")
    for j, raw in row {
      columns[j] = checked_add(columns[j], raw, "raw column \{j}")
    }
  }
  let rounded = floor_tick(total) +
    (if fraction(total) >= SUB_SCALE / 2L { 1L } else { 0L })
  (rows, columns.map(adjacent), rounded)
}

///|
fn adjacent(raw : Int64) -> Interval {
  { lo: floor_tick(raw), hi: ceil_tick(raw), }
}

///|
/// Independently verify a rounded matrix `values` (in output ticks) against `spec`
/// and recompute all row/column totals, grand total, and exact raw-unit L1 error.
pub fn verify_values(
  spec : TableSpec,
  values : Array[Array[Int64]],
) -> Result[RoundResult, VerifyError] {
  match validate_spec(spec) {
    Err(InputError(message)) => Err(InvalidSpec(message))
    Ok(constraints) =>
      Ok(audit(spec, constraints, values)) catch {
        InputError(message) => Err(InvalidResult(message))
      }
  }
}

///|
/// Independently verify that `result` satisfies `spec` and that all summary fields
/// match recomputed values.
pub fn verify(
  spec : TableSpec,
  result : RoundResult,
) -> Result[Unit, VerifyError] {
  match verify_values(spec, result.values) {
    Err(error) => Err(error)
    Ok(actual) =>
      if result == actual {
        Ok(())
      } else {
        Err(InvalidResult("summary does not match the values"))
      }
  }
}

///|
fn audit(
  spec : TableSpec,
  constraints : Constraints,
  values : Array[Array[Int64]],
) -> RoundResult raise InputError {
  let n = constraints.cols.length()
  guard values.length() == constraints.rows.length() else {
    raise InputError("output: row count differs from the input")
  }
  let rows = []
  let cols = Array::make(n, 0L)
  let mut error = 0L
  for i, row in values {
    guard row.length() == n else {
      raise InputError("output row \{i}: column count differs from the input")
    }
    let mut row_total = 0L
    for j, value in row {
      let raw = spec.values[i][j]
      let lo = floor_tick(raw)
      guard value == lo || value == ceil_tick(raw) else {
        raise InputError("output[\{i},\{j}]: expected an adjacent grid point")
      }
      if spec.options.preserve_zero && raw == 0L && value != 0L {
        raise InputError("output[\{i},\{j}]: zero must be preserved")
      }
      match constraints.locks[i][j] {
        Some(locked) =>
          if value != locked {
            raise InputError("output[\{i},\{j}]: differs from the locked value")
          }
        None => {
          let f = fraction(raw)
          let cell_error = if value == lo { f } else { SUB_SCALE - f }
          error = checked_add(error, cell_error, "output error")
        }
      }
      row_total = checked_add(row_total, value, "output row \{i}")
      cols[j] = checked_add(cols[j], value, "output column \{j}")
    }
    check_margin(row_total, constraints.rows[i], "output row \{i}")
    rows.push(row_total)
  }
  for j, value in cols {
    check_margin(value, constraints.cols[j], "output column \{j}")
  }
  let total = sum(rows, "output total")
  guard total == constraints.total else {
    raise InputError(
      "output total: expected \{constraints.total}, got \{total}",
    )
  }
  { values, row_totals: rows, col_totals: cols, total, error, }
}

///|
fn check_margin(
  value : Int64,
  allowed : Interval,
  field : String,
) -> Unit raise InputError {
  guard value >= allowed.lo && value <= allowed.hi else {
    raise InputError(
      "\{field}: expected \{allowed.lo}..\{allowed.hi}, got \{value}",
    )
  }
}
