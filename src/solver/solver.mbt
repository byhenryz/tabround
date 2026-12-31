///|
priv struct AxisLimits {
  increments : Array[@model.Interval]
  total : @model.Interval
}

///|
/// Solve the two-dimensional controlled rounding problem `spec` via integer
/// minimum-cost maximum flow, returning either an independently verified
/// optimal `RoundResult` or a structured `TabRoundError` diagnostic.
pub fn solve(
  spec : @model.TableSpec,
) -> Result[@model.RoundResult, @model.TabRoundError] {
  match @model.validate_spec(spec) {
    Err(@model.InputError(message)) => Err(@model.InvalidInput(message))
    Ok(constraints) =>
      solve_validated(spec, constraints) catch {
        @model.InputError(message) => Err(@model.InvalidInput(message))
      }
  }
}

///|
fn solve_validated(
  spec : @model.TableSpec,
  constraints : @model.Constraints,
) -> Result[@model.RoundResult, @model.TabRoundError] raise @model.InputError {
  let m = constraints.rows.length()
  let n = constraints.cols.length()
  if m.to_int64() + n.to_int64() + 4L > 2147483647L {
    return Err(@model.InvalidInput("values: too many network nodes"))
  }

  let row_base = Array::make(m, 0L)
  let col_base = Array::make(n, 0L)
  let row_free = Array::make(m, 0L)
  let col_free = Array::make(n, 0L)
  let values = Array::makei(m, _ => Array::make(n, 0L))
  let mut base_total = 0L
  for i, row in spec.values {
    for j, raw in row {
      let base = match constraints.locks[i][j] {
        Some(locked) => locked
        None => {
          if @model.fraction(raw) != 0L {
            row_free[i] += 1L
            col_free[j] += 1L
          }
          @model.floor_tick(raw)
        }
      }
      values[i][j] = base
      row_base[i] = @model.checked_add(row_base[i], base, "row \{i} baseline")
      col_base[j] = @model.checked_add(
        col_base[j],
        base,
        "column \{j} baseline",
      )
    }
    base_total = @model.checked_add(base_total, row_base[i], "table baseline")
  }

  let rows = match
    fit_axis(@model.Row, constraints.rows, row_base, row_free, base_total) {
    Ok(limits) => limits
    Err(diag) => return Err(@model.Infeasible(diag))
  }
  let cols = match
    fit_axis(@model.Column, constraints.cols, col_base, col_free, base_total) {
    Ok(limits) => limits
    Err(diag) => return Err(@model.Infeasible(diag))
  }
  let total = constraints.total
  let shared = intersect(rows.total, cols.total)
  // If the two aggregate intervals are disjoint, report the first axis
  // whose interval excludes the target.
  let allowed = if shared.lo <= shared.hi {
    shared
  } else if total < rows.total.lo || total > rows.total.hi {
    rows.total
  } else {
    cols.total
  }
  let gap = separation({ lo: total, hi: total, }, allowed)
  if gap > 0L {
    return Err(@model.Infeasible(@model.TotalConflict(total, allowed, gap)))
  }
  let required = @model.checked_sub(total, base_total, "required flow")

  let source = 0
  let first_row = 1
  let first_col = first_row + m
  let sink = first_col + n
  let row_budget = sink + 1
  let col_budget = sink + 2
  let g = @flow.Graph::new(sink + 3)

  let mut extra_rows = required
  for i, range in rows.increments {
    let row = first_row + i
    g.add_edge(source, row, range.lo, 0L) |> ignore
    if range.hi > range.lo {
      g.add_edge(row_budget, row, range.hi - range.lo, 0L) |> ignore
    }
    extra_rows -= range.lo
  }
  if extra_rows > 0L {
    g.add_edge(source, row_budget, extra_rows, 0L) |> ignore
  }

  let cells : Array[(Int32, Int32, @flow.EdgeId)] = []
  for i, row in spec.values {
    for j, raw in row {
      let f = @model.fraction(raw)
      if constraints.locks[i][j] is None && f != 0L {
        let id = g.add_edge(
          first_row + i,
          first_col + j,
          1L,
          @model.SUB_SCALE - 2L * f,
        )
        cells.push((i, j, id))
      }
    }
  }

  let mut extra_cols = required
  for j, range in cols.increments {
    let col = first_col + j
    g.add_edge(col, sink, range.lo, 0L) |> ignore
    if range.hi > range.lo {
      g.add_edge(col, col_budget, range.hi - range.lo, 0L) |> ignore
    }
    extra_cols -= range.lo
  }
  if extra_cols > 0L {
    g.add_edge(col_budget, sink, extra_cols, 0L) |> ignore
  }

  let flow = g.send(source, sink, required)
  if flow.sent < required {
    let reachable_rows = []
    let reachable_cols = []
    for i in 0..<m {
      if flow.reachable[first_row + i] {
        reachable_rows.push(i)
      }
    }
    for j in 0..<n {
      if flow.reachable[first_col + j] {
        reachable_cols.push(j)
      }
    }
    return Err(
      @model.Infeasible(
        @model.MinCut(reachable_rows, reachable_cols, required - flow.sent),
      ),
    )
  }
  for cell in cells {
    let (i, j, id) = cell
    values[i][j] += g.used(id)
  }
  match @model.verify_values(spec, values) {
    Ok(result) => Ok(result)
    Err(@model.InvalidSpec(message)) | Err(@model.InvalidResult(message)) =>
      Err(@model.InvalidInput(message))
  }
}

///|
fn fit_axis(
  axis : @model.Axis,
  targets : Array[@model.Interval],
  base : Array[Int64],
  free : Array[Int64],
  base_total : Int64,
) -> Result[AxisLimits, @model.InfeasibleDiag] raise @model.InputError {
  let increments : Array[@model.Interval] = []
  let mut min_extra = 0L
  let mut max_extra = 0L
  let label = if axis is @model.Row { "row" } else { "column" }
  for i, target in targets {
    let possible : @model.Interval = {
      lo: base[i],
      hi: @model.checked_add(base[i], free[i], "\{label} \{i} upper bound"),
    }
    let limited = intersect(target, possible)
    if limited.lo > limited.hi {
      let gap = separation(target, possible)
      return Err(@model.LocalConflict(axis, i, target, possible, gap))
    }
    // Each increment is at most the number of free cells on this axis.
    let lo = limited.lo - base[i]
    let hi = limited.hi - base[i]
    increments.push({ lo, hi, })
    min_extra += lo
    max_extra += hi
  }
  let total : @model.Interval = {
    lo: @model.checked_add(base_total, min_extra, "\{label} minimum total"),
    hi: @model.checked_add(base_total, max_extra, "\{label} maximum total"),
  }
  Ok({ increments, total, })
}

///|
fn intersect(a : @model.Interval, b : @model.Interval) -> @model.Interval {
  { lo: a.lo.max(b.lo), hi: a.hi.min(b.hi), }
}

///|
fn separation(
  a : @model.Interval,
  b : @model.Interval,
) -> Int64 raise @model.InputError {
  if a.hi < b.lo {
    @model.checked_sub(b.lo, a.hi, "infeasibility deficit")
  } else if b.hi < a.lo {
    @model.checked_sub(a.lo, b.hi, "infeasibility deficit")
  } else {
    0L
  }
}
