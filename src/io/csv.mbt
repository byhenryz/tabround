///|
/// Optional row and column header labels for a CSV table.
#derive(Eq, Debug)
pub(all) struct CsvLabels {
  rows : Array[String]
  cols : Array[String]
}

///|
/// Parsed CSV table holding optional axis labels and scaled integer cells.
#derive(Eq, Debug)
pub(all) struct CsvTable {
  labels : CsvLabels?
  values : Array[Array[Int64]]
}

///|
/// Error raised when parsing an input CSV table fails.
#derive(Eq, Debug)
pub suberror CsvError {
  CsvError(String)
}

///|
/// Error returned when parsing a candidate output CSV distinguishes syntax errors
/// from syntactically valid decimals that lie off the target output grid.
#derive(Eq, Debug)
pub(all) enum OutputParseError {
  MalformedCsv(String)
  OffGrid(String)
}

///|
priv struct RawGrid {
  labels : CsvLabels?
  cells : Array[Array[String]]
}

///|
fn is_blank(text : String) -> Bool {
  for ch in text {
    if ch != ' ' && ch != '\t' {
      return false
    }
  }
  true
}

///|
fn is_ordinary_decimal(text : String) -> Bool {
  let mut whole_digits = false
  let mut point = false
  let mut fractional_digits = false
  for i, ch in text.iter2() {
    match ch {
      '-' | '+' if i == 0 => ()
      '.' if whole_digits && !point => point = true
      '0'..<='9' =>
        if point {
          fractional_digits = true
        } else {
          whole_digits = true
        }
      _ => return false
    }
  }
  whole_digits && (!point || fractional_digits)
}

///|
fn split_records(text : String) -> Array[Array[String]] raise CsvError {
  if text.is_empty() {
    raise CsvError("csv: empty input")
  }
  let chars = text.to_array()
  let start = if chars[0] == '\u{feff}' { 1 } else { 0 }
  let mut end = chars.length()
  if end >= 2 && chars[end - 2] == '\r' && chars[end - 1] == '\n' {
    end -= 2
  } else if end >= 1 && chars[end - 1] == '\n' {
    end -= 1
  }
  if end <= start {
    raise CsvError("csv: empty input")
  }
  let records : Array[Array[String]] = []
  let mut row : Array[String] = []
  let field = StringBuilder()
  let mut line = 1
  let mut line_has_chars = false
  let mut i = start
  while i < end {
    let ch = chars[i]
    if ch == '"' {
      raise CsvError("csv line \{line}: quoted fields are not supported")
    } else if ch == '\r' {
      if i + 1 < end && chars[i + 1] == '\n' {
        if !line_has_chars {
          raise CsvError("csv line \{line}: empty record")
        }
        row.push(field.to_string())
        field.reset()
        records.push(row)
        row = []
        line += 1
        line_has_chars = false
        i += 2
      } else {
        raise CsvError("csv line \{line}: unsupported bare CR line ending")
      }
    } else if ch == '\n' {
      if !line_has_chars {
        raise CsvError("csv line \{line}: empty record")
      }
      row.push(field.to_string())
      field.reset()
      records.push(row)
      row = []
      line += 1
      line_has_chars = false
      i += 1
    } else if ch == ',' {
      line_has_chars = true
      row.push(field.to_string())
      field.reset()
      i += 1
    } else {
      line_has_chars = true
      field.write_char(ch)
      i += 1
    }
  }
  if !line_has_chars {
    raise CsvError("csv line \{line}: empty record")
  }
  row.push(field.to_string())
  records.push(row)
  records
}

///|
fn parse_grid(text : String) -> RawGrid raise CsvError {
  let records = split_records(text)
  let width = records[0].length()
  if width == 0 {
    raise CsvError("csv: empty record")
  }
  for idx, record in records {
    if record.length() != width {
      raise CsvError(
        "csv line \{idx + 1}: expected \{width} fields, got \{record.length()}",
      )
    }
  }
  if records[0][0] == "" {
    if width < 2 {
      raise CsvError("csv: labeled table must have at least one data column")
    }
    if records.length() < 2 {
      raise CsvError("csv: labeled table must have at least one data row")
    }
    let col_labels : Array[String] = []
    let seen_cols : @hashmap.HashMap[String, Unit] = @hashmap.HashMap([])
    for j in 1..<width {
      let label = records[0][j]
      if is_blank(label) {
        raise CsvError("csv: empty column label at column \{j - 1}")
      }
      if seen_cols.contains(label) {
        raise CsvError("csv: duplicate column label '\{label}'")
      }
      seen_cols.set(label, ())
      col_labels.push(label)
    }
    let row_labels : Array[String] = []
    let seen_rows : @hashmap.HashMap[String, Unit] = @hashmap.HashMap([])
    let cells : Array[Array[String]] = []
    for i in 1..<records.length() {
      let label = records[i][0]
      if is_blank(label) {
        raise CsvError("csv: empty row label at row \{i - 1}")
      }
      if seen_rows.contains(label) {
        raise CsvError("csv: duplicate row label '\{label}'")
      }
      seen_rows.set(label, ())
      row_labels.push(label)
      let row_cells : Array[String] = []
      for j in 1..<width {
        let cell = records[i][j]
        if cell.is_empty() {
          raise CsvError("csv: empty value at row \{i - 1}, col \{j - 1}")
        }
        row_cells.push(cell)
      }
      cells.push(row_cells)
    }
    { labels: Some({ rows: row_labels, cols: col_labels, }), cells, }
  } else {
    let cells : Array[Array[String]] = []
    for i, record in records {
      let row_cells : Array[String] = []
      for j, cell in record {
        if cell.is_empty() {
          raise CsvError("csv: empty value at row \{i}, col \{j}")
        }
        row_cells.push(cell)
      }
      cells.push(row_cells)
    }
    { labels: None, cells, }
  }
}

///|
/// Parse an input CSV table into raw fixed-point units (q / 1_000_000).
#warnings("-result_error_return")
pub fn parse_input_csv(
  text : String,
  decimals : Int32,
) -> Result[CsvTable, CsvError] {
  if decimals < 0 || decimals > 4 {
    return Err(CsvError("decimals: expected 0..4"))
  }
  let grid = parse_grid(text) catch { error => return Err(error) }
  let values : Array[Array[Int64]] = []
  for i, row in grid.cells {
    let parsed_row : Array[Int64] = []
    for j, cell in row {
      match @model.parse_raw(cell, decimals) {
        Ok(v) => parsed_row.push(v)
        Err(@model.InputError(msg)) =>
          return Err(CsvError("csv[\{i},\{j}] ('\{cell}'): \{msg}"))
      }
    }
    values.push(parsed_row)
  }
  Ok({ labels: grid.labels, values, })
}

///|
/// Parse a candidate output CSV table into grid ticks (units of q).
/// Distinguishes malformed CSV syntax from valid decimals that lie off the output grid.
pub fn parse_output_csv(
  text : String,
  decimals : Int32,
) -> Result[CsvTable, OutputParseError] {
  if decimals < 0 || decimals > 4 {
    return Err(MalformedCsv("decimals: expected 0..4"))
  }
  let grid = parse_grid(text) catch {
    CsvError(msg) => return Err(MalformedCsv(msg))
  }
  let values : Array[Array[Int64]] = []
  for i, row in grid.cells {
    let parsed_row : Array[Int64] = []
    for j, cell in row {
      match @model.parse_ticks(cell, decimals) {
        Ok(v) => parsed_row.push(v)
        Err(@model.InputError(msg)) =>
          if msg == "value: excess decimal precision" &&
            is_ordinary_decimal(cell) {
            return Err(
              OffGrid(
                "output[\{i},\{j}] ('\{cell}'): value is not on the output grid for decimals=\{decimals}",
              ),
            )
          } else {
            return Err(MalformedCsv("csv[\{i},\{j}] ('\{cell}'): \{msg}"))
          }
      }
    }
    values.push(parsed_row)
  }
  Ok({ labels: grid.labels, values, })
}

///|
/// Check that input and output CSV label sets and ordering match exactly.
pub fn check_labels(
  input : CsvLabels?,
  output : CsvLabels?,
) -> Result[Unit, String] {
  match (input, output) {
    (None, None) => Ok(())
    (Some(_), None) =>
      Err("output CSV is missing row/column labels present in input CSV")
    (None, Some(_)) =>
      Err("output CSV has row/column labels absent from input CSV")
    (Some(in_lbl), Some(out_lbl)) =>
      if in_lbl.cols != out_lbl.cols {
        Err("output CSV column labels or order differ from input CSV")
      } else if in_lbl.rows != out_lbl.rows {
        Err("output CSV row labels or order differ from input CSV")
      } else {
        Ok(())
      }
  }
}

///|
fn format_scaled_uint64(
  negative : Bool,
  mag : UInt64,
  places : Int32,
  min_places : Int32,
) -> String {
  if places <= 0 {
    if negative && mag != 0UL {
      "-\{mag}"
    } else {
      mag.to_string()
    }
  } else {
    let mut scale = 1UL
    for _ in 0..<places {
      scale = scale * 10UL
    }
    let whole = mag / scale
    let frac = mag % scale
    let raw_frac = frac.to_string()
    let padded = StringBuilder()
    for _ in raw_frac.length()..<places {
      padded.write_char('0')
    }
    padded.write_string(raw_frac)
    let frac_chars = padded.to_string().to_array()
    let mut kept = places
    while kept > min_places && frac_chars[kept - 1] == '0' {
      kept -= 1
    }
    let out = StringBuilder()
    if negative && mag != 0UL {
      out.write_char('-')
    }
    out.write_string(whole.to_string())
    if kept > 0 {
      out.write_char('.')
      for i in 0..<kept {
        out.write_char(frac_chars[i])
      }
    }
    out.to_string()
  }
}

///|
/// Format a grid tick value with exactly `decimals` fractional digits.
pub fn format_ticks(ticks : Int64, decimals : Int32) -> String {
  let negative = ticks < 0L
  let mag = if negative {
    0UL - ticks.reinterpret_as_uint64()
  } else {
    ticks.reinterpret_as_uint64()
  }
  format_scaled_uint64(negative, mag, decimals, decimals)
}

///|
/// Format an exact raw-unit value (q / 1_000_000), trimming redundant trailing zeros
/// while keeping at least `decimals` fractional digits.
pub fn format_raw(raw : Int64, decimals : Int32) -> String {
  let negative = raw < 0L
  let mag = if negative {
    0UL - raw.reinterpret_as_uint64()
  } else {
    raw.reinterpret_as_uint64()
  }
  format_scaled_uint64(negative, mag, decimals + 6, decimals)
}

///|
/// Serialize a rounded matrix to LF-terminated CSV preserving labels and fixed decimal places.
pub fn format_csv(
  labels : CsvLabels?,
  values : Array[Array[Int64]],
  decimals : Int32,
) -> String {
  let out = StringBuilder()
  match labels {
    Some(lbl) => {
      for col in lbl.cols {
        out.write_char(',')
        out.write_string(col)
      }
      out.write_char('\n')
      for i, row in values {
        out.write_string(lbl.rows[i])
        for v in row {
          out.write_char(',')
          out.write_string(format_ticks(v, decimals))
        }
        out.write_char('\n')
      }
    }
    None =>
      for row in values {
        for j, v in row {
          if j > 0 {
            out.write_char(',')
          }
          out.write_string(format_ticks(v, decimals))
        }
        out.write_char('\n')
      }
  }
  out.to_string()
}

///|
fn format_int_list(items : Array[Int32]) -> String {
  let out = StringBuilder()
  out.write_char('[')
  for i, item in items {
    if i > 0 {
      out.write_string(", ")
    }
    out.write_string(item.to_string())
  }
  out.write_char(']')
  out.to_string()
}

///|
/// Format an infeasibility diagnostic for stderr output.
pub fn format_diag(diag : @model.InfeasibleDiag, decimals : Int32) -> String {
  match diag {
    @model.LocalConflict(axis, index, target, possible, gap) => {
      let axis_name = if axis is @model.Row { "row" } else { "column" }
      let t_lo = format_ticks(target.lo, decimals)
      let t_hi = format_ticks(target.hi, decimals)
      let p_lo = format_ticks(possible.lo, decimals)
      let p_hi = format_ticks(possible.hi, decimals)
      let gap_str = format_ticks(gap, decimals)
      "infeasible: \{axis_name} \{index} target [\{t_lo}, \{t_hi}] is outside reachable range [\{p_lo}, \{p_hi}] (deficit=\{gap_str}, \{gap} ticks)"
    }
    @model.TotalConflict(total, allowed, gap) => {
      let tot = format_ticks(total, decimals)
      let a_lo = format_ticks(allowed.lo, decimals)
      let a_hi = format_ticks(allowed.hi, decimals)
      let gap_str = format_ticks(gap, decimals)
      "infeasible: table total \{tot} is outside allowed range [\{a_lo}, \{a_hi}] (deficit=\{gap_str}, \{gap} ticks)"
    }
    @model.MinCut(rows, cols, deficit) => {
      let def_str = format_ticks(deficit, decimals)
      "infeasible: global constraint cut reachable_rows=\{format_int_list(rows)}, reachable_cols=\{format_int_list(cols)}, deficit=\{def_str} (\{deficit} ticks)"
    }
  }
}
