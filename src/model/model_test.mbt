///|
test "R2 decimal parsing is exact, including the Int64 endpoints" {
  assert_eq(@model.parse_raw("-1.30000000", 0), Ok(-1300000L))
  assert_eq(@model.parse_raw("+33.334", 2), Ok(3333400000L))
  assert_eq(
    @model.parse_raw("-9223372036854.775808", 0),
    Ok(-9223372036854775808L),
  )
  assert_eq(
    @model.parse_raw("9223372036854.775807", 0),
    Ok(9223372036854775807L),
  )
  assert_eq(@model.parse_ticks("-12.34000", 2), Ok(-1234L))
  assert_eq(@model.floor_tick(-1300000L), -2L)
  assert_eq(@model.ceil_tick(-1300000L), -1L)
  assert_eq(@model.floor_tick(-9223372036854775808L), -9223372036855L)
  assert_eq(@model.fraction(-9223372036854775808L), 224192L)
  for
    bad in [
      "0.0000001", "NaN", "+Inf", "1e2", "2..0", "1.", ".1", "", "-", "9223372036854.775808",
      "-9223372036854.775809",
    ] {
    assert_true(@model.parse_raw(bad, 0) is Err(_))
  }
  assert_true(@model.parse_raw("1", 5) is Err(_))
  assert_true(@model.parse_ticks("1.005", 2) is Err(_))
}

///|
test "R2 and R4 input errors cover shape, options, totals and arithmetic" {
  assert_true(@model.validate_spec(@model.TableSpec::new([])) is Err(_))
  assert_true(@model.validate_spec(@model.TableSpec::new([[]])) is Err(_))
  assert_true(
    @model.validate_spec(@model.TableSpec::new([[1L], [2L, 3L]])) is Err(_),
  )
  let options = @model.RoundOptions::default()
  assert_true(
    @model.validate_spec({
      values: [[1L]],
      options: { ..options, decimals: -1, },
    })
    is Err(_),
  )
  assert_true(
    @model.validate_spec({
      values: [[1L]],
      options: { ..options, row_totals: Some([0L]), },
    })
    is Err(_),
  )
  assert_true(
    @model.validate_spec({
      values: [[1L]],
      options: { ..options, row_totals: Some([0L]), col_totals: Some([1L]), },
    })
    is Err(_),
  )
  assert_true(
    @model.validate_spec({
      values: [[1L]],
      options: { ..options, row_totals: Some([]), col_totals: Some([0L]), },
    })
    is Err(_),
  )
  assert_true(
    @model.validate_spec(@model.TableSpec::new([[9223372036854775807L, 1L]]))
    is Err(_),
  )
}

///|
test "R3 validates lock coordinates, grid neighbor and uniqueness" {
  let spec = @model.TableSpec::new([[-1300000L, 0L]])
  let upper : @model.LockedCell = { row: 0, col: 0, value: -1L, }
  let with_locks = fn(locks) {
    { ..spec, options: { ..spec.options, locks, }, }
  }
  assert_true(@model.validate_spec(with_locks([upper])) is Ok(_))
  assert_true(
    @model.validate_spec(with_locks([{ ..upper, value: -2L, }])) is Ok(_),
  )
  assert_true(
    @model.validate_spec(with_locks([{ ..upper, value: 0L, }])) is Err(_),
  )
  assert_true(
    @model.validate_spec(with_locks([{ ..upper, row: -1, }])) is Err(_),
  )
  assert_true(
    @model.validate_spec(with_locks([{ ..upper, col: 2, }])) is Err(_),
  )
  assert_true(@model.validate_spec(with_locks([upper, upper])) is Err(_))
}

///|
test "R2 and R3 independently audit cells, lock, margins and summaries" {
  let spec = @model.TableSpec::new(
    [[1400000L, 1600000L], [1400000L, 1600000L]],
    options={
      ..@model.RoundOptions::default(),
      locks: [{ row: 0, col: 0, value: 2L, }],
      row_totals: Some([3L, 3L]),
      col_totals: Some([3L, 3L]),
    },
  )
  let result = @model.verify_values(spec, [[2L, 1L], [1L, 2L]]).unwrap()
  assert_eq(result.row_totals, [3L, 3L])
  assert_eq(result.col_totals, [3L, 3L])
  assert_eq(result.total, 6L)
  assert_eq(result.error, 1400000L)
  assert_true(@model.verify(spec, result) is Ok(_))
  assert_true(@model.verify(spec, { ..result, error: 2000000L, }) is Err(_))
  assert_true(@model.verify(spec, { ..result, total: 7L, }) is Err(_))
  assert_true(
    @model.verify(spec, { ..result, row_totals: [2L, 4L], }) is Err(_),
  )
  assert_true(
    @model.verify(spec, { ..result, col_totals: [4L, 2L], }) is Err(_),
  )
  assert_true(@model.verify_values(spec, [[1L, 2L], [2L, 1L]]) is Err(_))
  assert_true(@model.verify_values(spec, [[2L, 1L], [2L, 1L]]) is Err(_))
  assert_true(@model.verify_values(spec, [[2L, 1L], [0L, 3L]]) is Err(_))
  assert_true(@model.verify_values(spec, [[2L, 1L], [1L]]) is Err(_))
}

///|
test "R2 verify uses original automatic margins and rejects changing zero" {
  let spec = @model.TableSpec::new([[0L, -1500000L]], options={
    ..@model.RoundOptions::default(),
    preserve_zero: true,
  })
  assert_true(@model.verify_values(spec, [[0L, -1L]]) is Ok(_))
  assert_true(@model.verify_values(spec, [[0L, -2L]]) is Err(_))
  assert_true(@model.verify_values(spec, [[1L, -2L]]) is Err(_))
}

///|
test "verify computes exact error when adjacent ticks straddle raw Int64 limits" {
  let spec = @model.TableSpec::new([
    [-9223372036854775808L, 9223372036854775807L],
  ])
  // These two ticks exceed the raw Int64 endpoints if scaled back before subtracting.
  let result = @model.verify_values(spec, [[-9223372036855L, 9223372036855L]]).unwrap()
  assert_eq(result.total, 0L)
  assert_eq(result.error, 448385L)
  assert_true(@model.verify(spec, result) is Ok(_))
}

///|
test "automatic aggregation rejects negative Int64 overflow with its source row" {
  let spec = @model.TableSpec::new([[-9223372036854775808L, -1L]])
  assert_true(
    @model.validate_spec(spec)
    is Err(@model.InputError("raw row 0: Int64 overflow")),
  )
}
