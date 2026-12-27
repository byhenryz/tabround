///|
test "R1 controlled rounding reconciles columns and resolves ties deterministically" {
  let spec = @model.TableSpec::new(
    [[1400000L, 1600000L], [1400000L, 1600000L]],
    options={
      ..@model.RoundOptions::default(),
      row_totals: Some([3L, 3L]),
      col_totals: Some([3L, 3L]),
    },
  )
  let nearest = spec.values.map(row => row.map(x => (x + 500000L) / 1000000L))
  assert_eq([nearest[0][0] + nearest[1][0], nearest[0][1] + nearest[1][1]], [
    2L, 4L,
  ])
  let result = @solver.solve(spec).unwrap()
  assert_eq(result.row_totals, [3L, 3L])
  assert_eq(result.col_totals, [3L, 3L])
  assert_eq(result.error, 2000000L)
  assert_true(@model.verify(spec, result) is Ok(_))
  for _ in 0..<10 {
    assert_eq(@solver.solve(spec).unwrap(), result)
  }
  let locked = {
    ..spec,
    options: { ..spec.options, locks: [{ row: 0, col: 0, value: 2L, }], },
  }
  let result = @solver.solve(locked).unwrap()
  assert_eq(result.values, [[2L, 1L], [1L, 2L]])
  assert_eq(result.error, 1400000L)
  assert_true(@model.verify(locked, result) is Ok(_))
}

///|
test "R2 percent table in automatic mode preserves zero and 100.00" {
  let spec = @model.TableSpec::new(
    [[0L, 3333400000L, 1666600000L], [2500500000L, 999500000L, 1500000000L]],
    options={
      ..@model.RoundOptions::default(),
      decimals: 2,
      preserve_zero: true,
    },
  )
  let result = @solver.solve(spec).unwrap()
  assert_eq(result.values[0][0], 0L)
  assert_eq(result.total, 10000L)
  assert_eq(result.row_totals, [5000L, 5000L])
  assert_true(@model.verify(spec, result) is Ok(_))
}

///|
test "R4 exact row and column targets produce the expected minimum cut" {
  let opts : @model.RoundOptions = {
    ..@model.RoundOptions::default(),
    row_totals: Some([1L, 1L, 1L]),
    col_totals: Some([1L, 1L, 1L]),
    locks: [
      { row: 0, col: 1, value: 0L, },
      { row: 0, col: 2, value: 0L, },
      { row: 1, col: 1, value: 0L, },
      { row: 1, col: 2, value: 0L, },
    ],
  }
  let spec = @model.TableSpec::new(
    Array::makei(3, _ => Array::make(3, 400000L)),
    options=opts,
  )
  assert_eq(
    @solver.solve(spec),
    Err(@model.Infeasible(@model.MinCut([0, 1], [0], 1L))),
  )
}

///|
test "R4 local conflicts identify the correct axis, range and gap" {
  let spec = @model.TableSpec::new([[400000L, 400000L], [400000L, 400000L]])
  let row = {
    ..spec,
    options: {
      ..spec.options,
      row_totals: Some([3L, 0L]),
      col_totals: Some([1L, 2L]),
    },
  }
  let col = {
    ..spec,
    options: {
      ..spec.options,
      row_totals: Some([1L, 2L]),
      col_totals: Some([3L, 0L]),
    },
  }
  let target : @model.Interval = { lo: 3L, hi: 3L, }
  let possible : @model.Interval = { lo: 0L, hi: 2L, }
  assert_eq(
    @solver.solve(row),
    Err(
      @model.Infeasible(
        @model.LocalConflict(@model.Row, 0, target, possible, 1L),
      ),
    ),
  )
  assert_eq(
    @solver.solve(col),
    Err(
      @model.Infeasible(
        @model.LocalConflict(@model.Column, 0, target, possible, 1L),
      ),
    ),
  )
  let impossible = {
    ..row,
    options: { ..row.options, row_totals: Some([4L, 0L]), },
  }
  let unpaired = { ..row, options: { ..row.options, row_totals: None, }, }
  assert_true(@solver.solve(impossible) is Err(@model.InvalidInput(_)))
  assert_true(@solver.solve(unpaired) is Err(@model.InvalidInput(_)))
}

///|
test "R4 locks can exclude the original automatic total in both directions" {
  for value in [0L, 1L] {
    let raw = if value == 0L { 400000L } else { 600000L }
    let spec = @model.TableSpec::new([[raw, raw], [raw, raw]], options={
      ..@model.RoundOptions::default(),
      locks: [
        { row: 0, col: 0, value, },
        { row: 0, col: 1, value, },
        { row: 1, col: 0, value, },
      ],
    })
    let allowed : @model.Interval = if value == 0L {
      { lo: 0L, hi: 1L, }
    } else {
      { lo: 3L, hi: 4L, }
    }
    assert_eq(
      @solver.solve(spec),
      Err(@model.Infeasible(@model.TotalConflict(2L, allowed, 1L))),
    )
  }
}

///|
test "R5 solves single axes and rounds both half ticks toward the larger value" {
  for pair in [(-1500000L, -1L), (1500000L, 2L)] {
    let (raw, rounded) = pair
    let single_row = @model.TableSpec::new([[0L, raw]])
    let single_col = @model.TableSpec::new([[raw], [2000000L]])
    assert_eq(@solver.solve(single_row).unwrap().values, [[0L, rounded]])
    assert_eq(@solver.solve(single_col).unwrap().values, [[rounded], [2L]])
  }
  let spec = @model.TableSpec::new([[260000L, 260000L], [0L, 0L]])
  let result = @solver.solve(spec).unwrap()
  // Independent nearest rounding gives row totals [1, 0] and column totals [0, 0].
  assert_eq(result.total, 1L)
  assert_eq(result.row_totals[0] + result.row_totals[1], 1L)
  assert_true(@model.verify(spec, result) is Ok(_))
}

///|
test "R5 a two raw-unit cost difference is exact and verify accepts the worse output" {
  let spec = @model.TableSpec::new([[500001L, 500000L], [500000L, 500000L]], options={
    ..@model.RoundOptions::default(),
    row_totals: Some([1L, 1L]),
    col_totals: Some([1L, 1L]),
  })
  let best = @solver.solve(spec).unwrap()
  assert_eq(best.values, [[1L, 0L], [0L, 1L]])
  assert_eq(best.error, 1999999L)
  let worse = @model.verify_values(spec, [[0L, 1L], [1L, 0L]]).unwrap()
  assert_eq(worse.error, 2000001L)
  assert_true(@model.verify(spec, worse) is Ok(_))
}

///|
test "R4 an unrepresentable local deficit is an input error" {
  let value = -9223372036854775808L
  let spec = @model.TableSpec::new([[1000000L]], options={
    ..@model.RoundOptions::default(),
    row_totals: Some([value]),
    col_totals: Some([value]),
  })
  assert_true(@solver.solve(spec) is Err(@model.InvalidInput(_)))
}

///|
test "R4 automatic budget network reports a global cut after local checks pass" {
  let spec = @model.TableSpec::new(
    [
      [300000L, 800000L, 200000L],
      [100000L, 800000L, 800000L],
      [500000L, 100000L, 900000L],
    ],
    options={
      ..@model.RoundOptions::default(),
      locks: [
        { row: 0, col: 0, value: 1L, },
        { row: 1, col: 0, value: 0L, },
        { row: 1, col: 1, value: 0L, },
        { row: 2, col: 1, value: 1L, },
        { row: 2, col: 2, value: 0L, },
      ],
    },
  )
  assert_eq(
    @solver.solve(spec),
    Err(@model.Infeasible(@model.MinCut([2], [0], 1L))),
  )
}

///|
test "single-axis tables report the specific lock conflict and tick gap" {
  let options : @model.RoundOptions = {
    ..@model.RoundOptions::default(),
    locks: [{ row: 0, col: 0, value: 1L, }],
    row_totals: Some([1L]),
    col_totals: Some([0L, 1L]),
  }
  let row = @model.TableSpec::new([[400000L, 600000L]], options~)
  let col = @model.TableSpec::new([[400000L], [600000L]], options={
    ..options,
    row_totals: options.col_totals,
    col_totals: options.row_totals,
  })
  let target : @model.Interval = { lo: 0L, hi: 0L, }
  let locked : @model.Interval = { lo: 1L, hi: 1L, }
  assert_eq(
    @solver.solve(row),
    Err(
      @model.Infeasible(
        @model.LocalConflict(@model.Column, 0, target, locked, 1L),
      ),
    ),
  )
  assert_eq(
    @solver.solve(col),
    Err(
      @model.Infeasible(@model.LocalConflict(@model.Row, 0, target, locked, 1L)),
    ),
  )
}

///|
test "negative table with upper locks exposes a global residual cut" {
  let spec = @model.TableSpec::new(
    Array::makei(3, _ => Array::make(3, -400000L)),
    options={
      ..@model.RoundOptions::default(),
      row_totals: Some([0L, 0L, -2L]),
      col_totals: Some([-2L, 0L, 0L]),
      locks: [
        { row: 0, col: 1, value: 0L, },
        { row: 0, col: 2, value: 0L, },
        { row: 1, col: 1, value: 0L, },
        { row: 1, col: 2, value: 0L, },
      ],
    },
  )
  assert_eq(
    @solver.solve(spec),
    Err(@model.Infeasible(@model.MinCut([0, 1], [0], 1L))),
  )
}

///|
test "automatic rounding optimizes and locks the raw Int64 endpoints" {
  let spec = @model.TableSpec::new([
    [-9223372036854775808L, 9223372036854775807L],
  ])
  let result = @solver.solve(spec).unwrap()
  assert_eq(result.values, [[-9223372036855L, 9223372036855L]])
  assert_eq(result.error, 448385L)
  let locked = {
    ..spec,
    options: {
      ..spec.options,
      locks: [
        { row: 0, col: 0, value: -9223372036855L, },
        { row: 0, col: 1, value: 9223372036855L, },
      ],
    },
  }
  let fixed = @solver.solve(locked).unwrap()
  assert_eq(fixed.values, result.values)
  assert_eq(fixed.total, 0L)
  assert_eq(fixed.error, 0L)
  assert_true(@model.verify(locked, fixed) is Ok(_))
}
