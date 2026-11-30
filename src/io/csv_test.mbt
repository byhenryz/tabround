///|
test "parse_input_csv handles unlabeled, labeled, LF and CRLF" {
  let plain = @io.parse_input_csv("1.4,1.6\r\n1.4,1.6\r\n", 0).unwrap()
  assert_eq(plain.labels, None)
  assert_eq(plain.values, [[1400000L, 1600000L], [1400000L, 1600000L]])

  let labeled = @io.parse_input_csv(
    ",Jan,Feb\nDept A,0,33.334\nDept B,25.005,9.995\n", 2,
  ).unwrap()
  assert_eq(
    labeled.labels,
    Some({ rows: ["Dept A", "Dept B"], cols: ["Jan", "Feb"] }),
  )
  assert_eq(labeled.values, [[0L, 3333400000L], [2500500000L, 999500000L]])

  // Without trailing newline
  let no_eol = @io.parse_input_csv("-1.3,+2.7", 0).unwrap()
  assert_eq(no_eol.values, [[-1300000L, 2700000L]])
}

///|
test "parse_input_csv rejects empty records, ragged rows, quotes, bare CR and duplicate labels" {
  for
    bad in [
      "",
      "\n",
      "\r\n",
      "1,2\n\n",
      "\n1,2\n",
      "1,2\r3,4",
      "1,2\n3",
      "1,,2",
      "\"1\",2",
      ",A,B\n",
      ",A,A\nr1,1,2\n",
      ",A,B\nr1,1,2\nr1,3,4\n",
      ", ,B\nr1,1,2\n",
      ",A,B\n ,1,2\n",
      ",A,B\nr1,1,\n",
      ",\"A\",B\nr1,1,2\n",
      "Dept,A,B\nr1,1,2\n",
    ] {
    assert_true(@io.parse_input_csv(bad, 0) is Err(_))
  }
}

///|
test "parse_output_csv distinguishes off-grid decimals from malformed CSV" {
  let ok = @io.parse_output_csv(",A,B\nr1,1.00,-2.05\n", 2).unwrap()
  assert_eq(ok.values, [[100L, -205L]])
  assert_true(@io.parse_output_csv("1.5,2\n", 0) is Err(@io.OffGrid(_)))
  assert_true(@io.parse_output_csv("1.005,2.00\n", 2) is Err(@io.OffGrid(_)))
  assert_true(@io.parse_output_csv("1.5abc,2\n", 0) is Err(@io.MalformedCsv(_)))
  assert_true(@io.parse_output_csv("1,2\n3\n", 0) is Err(@io.MalformedCsv(_)))
}

///|
test "check_labels catches missing, extra, and reordered labels" {
  let a : @io.CsvLabels = { rows: ["r1", "r2"], cols: ["c1", "c2"] }
  let b : @io.CsvLabels = { rows: ["r2", "r1"], cols: ["c1", "c2"] }
  let c : @io.CsvLabels = { rows: ["r1", "r2"], cols: ["c2", "c1"] }
  assert_true(@io.check_labels(None, None) is Ok(_))
  assert_true(@io.check_labels(Some(a), Some(a)) is Ok(_))
  assert_true(@io.check_labels(Some(a), None) is Err(_))
  assert_true(@io.check_labels(None, Some(a)) is Err(_))
  assert_true(@io.check_labels(Some(a), Some(b)) is Err(_))
  assert_true(@io.check_labels(Some(a), Some(c)) is Err(_))
}

///|
test "format_ticks, format_raw and format_csv preserve fixed decimals and labels" {
  assert_eq(@io.format_ticks(0L, 0), "0")
  assert_eq(@io.format_ticks(0L, 2), "0.00")
  assert_eq(@io.format_ticks(-5L, 2), "-0.05")
  assert_eq(@io.format_ticks(10000L, 2), "100.00")
  assert_eq(@io.format_ticks(-9223372036854775808L, 0), "-9223372036854775808")
  assert_eq(@io.format_ticks(-9223372036854775808L, 2), "-92233720368547758.08")

  assert_eq(@io.format_raw(2000000L, 0), "2")
  assert_eq(@io.format_raw(1400000L, 0), "1.4")
  assert_eq(@io.format_raw(500000L, 2), "0.005")
  assert_eq(@io.format_raw(0L, 2), "0.00")

  let lbl : @io.CsvLabels = { rows: ["r1", "r2"], cols: ["c1", "c2"] }
  let csv = @io.format_csv(Some(lbl), [[0L, 3333L], [2501L, 1000L]], 2)
  assert_eq(csv, ",c1,c2\nr1,0.00,33.33\nr2,25.01,10.00\n")
  let parsed = @io.parse_output_csv(csv, 2).unwrap()
  assert_eq(parsed.labels, Some(lbl))
  assert_eq(parsed.values, [[0L, 3333L], [2501L, 1000L]])
}


///|
test "UTF-8 BOM and CRLF preserve Chinese labels through CSV round-trip" {
  let input = "\u{feff},一月,二月\r\n研发,0,1.301\r\n财务,-1.3,2.5\r\n"
  let labels : @io.CsvLabels? = Some({ rows: ["研发", "财务"], cols: ["一月", "二月"] })
  let table = @io.parse_input_csv(input, 2).unwrap()
  assert_eq(table.labels, labels)
  assert_eq(table.values, [[0L, 130100000L], [-130000000L, 250000000L]])

  let rounded = [[0L, 130L], [-130L, 250L]]
  let csv = @io.format_csv(labels, rounded, 2)
  assert_eq(csv, ",一月,二月\n研发,0.00,1.30\n财务,-1.30,2.50\n")
  let output = @io.parse_output_csv("\u{feff}" + csv, 2).unwrap()
  assert_eq(output.labels, labels)
  assert_eq(output.values, rounded)
  assert_true(@io.parse_input_csv("\u{feff}\r\n", 2) is Err(_))
}
