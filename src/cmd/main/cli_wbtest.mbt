///|
test "parse_args handles order-independent flags, negative totals and repeatable locks" {
  match
    parse_args([
      "round", "--row-totals", "-1.00,2.50", "--col-totals=-0.50,2.00", "--lock",
      "0,0,-1.00", "--lock=1,1,2.00", "--preserve-zero", "--decimals", "2", "--out",
      "out.csv", "in.csv",
    ]) {
    Ok(Round(in_path, out_path, opts)) => {
      assert_eq(in_path, "in.csv")
      assert_eq(out_path, Some("out.csv"))
      assert_eq(opts.decimals, 2)
      assert_eq(opts.preserve_zero, true)
      assert_eq(opts.row_totals, Some([-100L, 250L]))
      assert_eq(opts.col_totals, Some([-50L, 200L]))
      assert_eq(opts.locks.length(), 2)
      assert_eq(opts.locks[0].row, 0)
      assert_eq(opts.locks[0].col, 0)
      assert_eq(opts.locks[0].value, -100L)
      assert_eq(opts.locks[1].row, 1)
      assert_eq(opts.locks[1].col, 1)
      assert_eq(opts.locks[1].value, 200L)
    }
    _ => fail("expected Round command")
  }
  assert_true(parse_args(["--help"]) is Ok(Help))
  assert_true(parse_args(["--version"]) is Ok(Version))
  assert_true(parse_args(["-V"]) is Ok(Version))
  assert_true(parse_args(["--version", "extra"]) is Err(_))
}

///|
test "parse_args rejects bad flags, duplicates, missing values and wrong arity" {
  for
    bad in [
      [],
      ["unknown", "a.csv"],
      ["round"],
      ["round", "a.csv", "b.csv"],
      ["verify", "a.csv"],
      ["verify", "a.csv", "b.csv", "--out", "c.csv"],
      ["round", "a.csv", "--decimals", "5"],
      ["round", "a.csv", "--decimals", "-1"],
      ["round", "a.csv", "--decimals", "1", "--decimals", "2"],
      ["round", "a.csv", "--lock", "0,1"],
      ["round", "a.csv", "--lock", "-1,0,1"],
      ["round", "a.csv", "--row-totals", "1,,2"],
      ["round", "a.csv", "--out"],
      ["round", "a.csv", "--unknown"],
    ] {
    assert_true(parse_args(bad) is Err(_))
  }
}

///|
test "R6 round and verify text workflows cover success, infeasible, tamper, label mismatch and bad CSV" {
  let conflict_csv = ",Col1,Col2\nRow1,1.4,1.6\nRow2,1.4,1.6\n"
  let opts : @model.RoundOptions = {
    ..@model.RoundOptions::default(),
    row_totals: Some([3L, 3L]),
    col_totals: Some([3L, 3L]),
  }
  let rounded = run_round_text(conflict_csv, opts)
  assert_eq(rounded.exit_code, 0)
  let out_csv = rounded.stdout_text.unwrap()
  assert_eq(run_verify_text(conflict_csv, out_csv, opts).exit_code, 0)

  // Tampered value -> exit 1
  let tampered = ",Col1,Col2\nRow1,1,1\nRow2,2,2\n"
  assert_eq(run_verify_text(conflict_csv, tampered, opts).exit_code, 1)

  // Off-grid value -> exit 1
  let off_grid = ",Col1,Col2\nRow1,1.5,1.5\nRow2,1.5,1.5\n"
  assert_eq(run_verify_text(conflict_csv, off_grid, opts).exit_code, 1)

  // Swapped column labels -> exit 1
  let bad_labels = ",Col2,Col1\nRow1,1,2\nRow2,2,1\n"
  assert_eq(run_verify_text(conflict_csv, bad_labels, opts).exit_code, 1)

  // Bad CSV -> exit 2
  assert_eq(run_verify_text(conflict_csv, "1,2\n3\n", opts).exit_code, 2)
  assert_eq(run_round_text("1,,2\n3,4,5\n", opts).exit_code, 2)

  // Infeasible -> exit 1, no stdout CSV
  let inf_csv = "0.4,0.4,0.4\n0.4,0.4,0.4\n0.4,0.4,0.4\n"
  let inf_opts : @model.RoundOptions = {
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
  let inf_out = run_round_text(inf_csv, inf_opts)
  assert_eq(inf_out.exit_code, 1)
  assert_eq(inf_out.stdout_text, None)
  assert_true(inf_out.stderr_text.contains("[0, 1]"))
  assert_true(inf_out.stderr_text.contains("[0]"))

  // Unpaired totals -> exit 2
  let bad_spec_opts : @model.RoundOptions = {
    ..@model.RoundOptions::default(),
    row_totals: Some([3L, 3L]),
  }
  assert_eq(run_round_text(conflict_csv, bad_spec_opts).exit_code, 2)
  assert_eq(run_verify_text(conflict_csv, out_csv, bad_spec_opts).exit_code, 2)
}

///|
test "CLI preserves an all-zero table with four output decimal places" {
  let input = "0,0\n0,0\n"
  let rounds = parse_args([
    "round", "input.csv", "--decimals", "4", "--preserve-zero",
  ])
  guard rounds is Ok(Round(_, _, options)) else {
    fail("expected round options")
  }
  let outcome = run_round_text(input, options)
  let expected = "0.0000,0.0000\n0.0000,0.0000\n"
  assert_eq(outcome.exit_code, 0)
  assert_eq(outcome.stdout_text, Some(expected))
  assert_true(
    outcome.stderr_text.contains("total=0.0000, l1_error=0.0000, raw_error=0"),
  )
  assert_eq(run_verify_text(input, expected, options).exit_code, 0)
}
