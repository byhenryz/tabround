///|
fn oracle_floor(raw : Int64) -> Int64 {
  (if raw < 0L { raw - 999999L } else { raw }) / 1000000L
}

///|
fn margins(values : Array[Array[Int64]]) -> (Array[Int64], Array[Int64], Int64) {
  let cols = Array::make(values[0].length(), 0L)
  let rows = values.map(row => {
    let mut subtotal = 0L
    for j, value in row {
      cols[j] += value
      subtotal += value
    }
    subtotal
  })
  (rows, cols, rows.fold(init=0L, (a, b) => a + b))
}

///|
fn oracle_auto_margin(rounded : Int64, raw : Int64) -> Bool {
  let delta = rounded * 1000000L - raw
  -1000000L < delta && delta < 1000000L
}

///|
fn oracle_axis(rounded : Array[Int64], raw : Array[Int64]) -> Bool {
  for i, value in rounded {
    if !oracle_auto_margin(value, raw[i]) {
      return false
    }
  }
  true
}

///|
fn exhaustive(spec : @model.TableSpec) -> Int64? {
  let (raw_rows, raw_cols, raw_total) = margins(spec.values)
  let m = raw_rows.length()
  let n = raw_cols.length()
  let lo = spec.values.map(row => row.map(oracle_floor))
  let locks = Array::makei(m, _ => Array::make(n, None))
  for lock in spec.options.locks {
    locks[lock.row][lock.col] = Some(lock.value)
  }
  let mut best : Int64? = None
  for mask in 0..<(1 << (m * n)) {
    let mut valid = true
    let mut cost = 0L
    let output = Array::makei(m, i => {
      Array::makei(n, j => {
        let bit = (mask >> (i * n + j)) & 1
        let target = lo[i][j] + bit.to_int64()
        let delta = (target * 1000000L - spec.values[i][j]).abs()
        if delta >= 1000000L {
          valid = false
        }
        match locks[i][j] {
          Some(lock) => if lock != target { valid = false }
          None => cost += delta
        }
        target
      })
    })
    if !valid {
      continue
    }
    let (rows, cols, total) = margins(output)
    let feasible = match (spec.options.row_totals, spec.options.col_totals) {
      (Some(rs), Some(cs)) => rows == rs && cols == cs
      (None, None) => {
        let intended = oracle_floor(raw_total + 500000L)
        total == intended &&
        oracle_axis(rows, raw_rows) &&
        oracle_axis(cols, raw_cols)
      }
      _ => false
    }
    if feasible {
      best = Some(
        match best {
          None => cost
          Some(previous) => previous.min(cost)
        },
      )
    }
  }
  best
}

///|
priv struct Rng {
  mut state : Int64
}

///|
fn Rng::next(self : Rng, bound : Int32) -> Int32 {
  self.state = self.state * 48271L % 2147483647L
  (self.state % bound.to_int64()).to_int()
}

///|
test "R5: 192 fixed small tables match exhaustive feasibility and exact optimum" {
  let rng : Rng = { state: 97431L, }
  let samples = [
    -1699999L, -500000L, -499999L, 0L, 249999L, 500000L, 500001L, 2800000L,
  ]
  let mut feasible = 0
  let mut infeasible = 0
  for m in 2..<=3 {
    for n in 2..<=4 {
      for fixture in 0..<8 {
        let values = Array::makei(m, _ => {
          Array::makei(n, _ => samples[rng.next(samples.length())])
        })
        let rounded = values.map(row => row.map(v => oracle_floor(v + 500000L)))
        let (rows, cols, _) = margins(rounded)
        let locks : Array[@model.LockedCell] = []
        for i, row in values {
          for j, raw in row {
            if (i + j + fixture) % 3 == 0 {
              locks.push({ row: i, col: j, value: oracle_floor(raw), })
            }
          }
        }
        for mode in 0..<4 {
          let automatic = mode < 2
          let options : @model.RoundOptions = {
            decimals: fixture % 5,
            preserve_zero: fixture % 2 == 0,
            row_totals: if automatic {
              None
            } else {
              Some(rows)
            },
            col_totals: if automatic {
              None
            } else {
              Some(cols)
            },
            locks: if mode % 2 == 0 {
              []
            } else {
              locks
            },
          }
          let spec = @model.TableSpec::new(values, options~)
          let label = "\{m}x\{n} fixture \{fixture} mode \{mode}"
          match (exhaustive(spec), @solver.solve(spec)) {
            (Some(expected), Ok(actual)) => {
              feasible += 1
              assert_eq(actual.error, expected, msg=label)
              assert_true(@model.verify(spec, actual) is Ok(_), msg=label)
            }
            (None, Err(@model.Infeasible(_))) => infeasible += 1
            _ => fail("feasibility mismatch: \{label}")
          }
        }
      }
    }
  }
  assert_true(feasible > 0 && infeasible > 0)
  assert_eq(feasible + infeasible, 192)
}

///|
test "R5: 500 fixed-seed unlocked tables have an independently verified automatic solution" {
  let rng : Rng = { state: 20261129L, }
  for fixture in 0..<500 {
    let m = rng.next(8) + 1
    let n = rng.next(8) + 1
    let values = Array::makei(m, _ => {
      Array::makei(n, _ => {
        let whole = (rng.next(11) - 5).to_int64()
        let frac = if rng.next(4) == 0 {
          0L
        } else {
          rng.next(1000000).to_int64()
        }
        whole * 1000000L + frac
      })
    })
    let spec = @model.TableSpec::new(values, options={
      ..@model.RoundOptions::default(),
      decimals: fixture % 5,
      preserve_zero: fixture % 2 == 0,
    })
    match @solver.solve(spec) {
      Err(_) =>
        fail("unlocked automatic fixture \{fixture} unexpectedly infeasible")
      Ok(result) =>
        assert_true(
          @model.verify(spec, result) is Ok(_),
          msg="fixture \{fixture}",
        )
    }
  }
}
