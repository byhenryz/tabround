///|
/// Return the `tabround` library version string.
pub fn version() -> String {
  "0.1.1"
}

///|
/// Construct a locked cell constraint at 0-based coordinates `(row, col)`.
pub fn locked_cell(
  row : Int32,
  col : Int32,
  value : Int64,
) -> @model.LockedCell {
  { row, col, value, }
}

///|
/// Construct a `TableSpec` from raw fixed-point values (`q / 1_000_000`) and
/// rounding options.
pub fn table_spec(
  values : Array[Array[Int64]],
  options~ : @model.RoundOptions = @model.RoundOptions::default(),
) -> @model.TableSpec {
  @model.TableSpec::new(values, options~)
}

///|
/// Construct rounding options with sensible defaults (`decimals = 0`, automatic
/// margins, no locks, `preserve_zero = false`).
pub fn default_options(
  decimals~ : Int32 = 0,
  preserve_zero~ : Bool = false,
  locks~ : Array[@model.LockedCell] = [],
  row_totals~ : Array[Int64]? = None,
  col_totals~ : Array[Int64]? = None,
) -> @model.RoundOptions {
  { decimals, preserve_zero, locks, row_totals, col_totals, }
}

///|
/// Parse an input decimal string into raw fixed-point units (`q / 1_000_000`).
#warnings("-result_error_return")
pub fn parse_raw(
  text : String,
  decimals~ : Int32 = 0,
) -> Result[Int64, @model.InputError] {
  @model.parse_raw(text, decimals)
}

///|
/// Parse a grid-aligned decimal string into output ticks (`q = 10^-decimals`).
#warnings("-result_error_return")
pub fn parse_ticks(
  text : String,
  decimals~ : Int32 = 0,
) -> Result[Int64, @model.InputError] {
  @model.parse_ticks(text, decimals)
}

///|
/// Solve an exact two-dimensional controlled rounding problem, minimizing total
/// non-locked L1 error via integer minimum-cost flow.
///
/// # Example
/// ```mbt check
/// test {
///   let a = @tabround.parse_raw("1.4").unwrap()
///   let b = @tabround.parse_raw("1.6").unwrap()
///   let options = @tabround.default_options(
///     row_totals=Some([3L, 3L]),
///     col_totals=Some([3L, 3L]),
///   )
///   let spec = @tabround.table_spec([[a, b], [a, b]], options~)
///   let result = @tabround.solve(spec).unwrap()
///   assert_eq(result.row_totals, [3L, 3L])
///   assert_eq(result.col_totals, [3L, 3L])
///   inspect(result.error, content="2000000")
///   assert_true(@tabround.verify(spec, result) is Ok(_))
/// }
/// ```
pub fn solve(
  spec : @model.TableSpec,
) -> Result[@model.RoundResult, @model.TabRoundError] {
  @solver.solve(spec)
}

///|
/// Independently verify a `RoundResult` against the original `TableSpec`.
pub fn verify(
  spec : @model.TableSpec,
  result : @model.RoundResult,
) -> Result[Unit, @model.VerifyError] {
  @model.verify(spec, result)
}

///|
/// Independently verify a rounded matrix (in output ticks) and recompute totals
/// and exact L1 error.
pub fn verify_values(
  spec : @model.TableSpec,
  values : Array[Array[Int64]],
) -> Result[@model.RoundResult, @model.VerifyError] {
  @model.verify_values(spec, values)
}

///|
/// Parse an input CSV table (plain or labeled) into raw fixed-point units.
#warnings("-result_error_return")
pub fn parse_input_csv(
  text : String,
  decimals~ : Int32 = 0,
) -> Result[@io.CsvTable, @io.CsvError] {
  @io.parse_input_csv(text, decimals)
}

///|
/// Parse a candidate output CSV table into output grid ticks.
pub fn parse_output_csv(
  text : String,
  decimals~ : Int32 = 0,
) -> Result[@io.CsvTable, @io.OutputParseError] {
  @io.parse_output_csv(text, decimals)
}

///|
/// Format a rounded grid matrix back to LF-terminated CSV preserving optional
/// row and column labels.
pub fn format_csv(
  labels : @io.CsvLabels?,
  values : Array[Array[Int64]],
  decimals~ : Int32 = 0,
) -> String {
  @io.format_csv(labels, values, decimals)
}

///|
/// Format an infeasibility diagnostic into a human-readable message.
pub fn format_diag(
  diag : @model.InfeasibleDiag,
  decimals~ : Int32 = 0,
) -> String {
  @io.format_diag(diag, decimals)
}

///|
/// End-to-end CSV controlled rounding: parse CSV, solve exactly, and return
/// both the formatted output CSV and verified `RoundResult`.
///
/// # Example
/// ```mbt check
/// test {
///   let csv = ",Col1,Col2\nRow1,1.4,1.6\nRow2,1.4,1.6\n"
///   let options = @tabround.default_options(
///     row_totals=Some([3L, 3L]),
///     col_totals=Some([3L, 3L]),
///   )
///   let (rounded_csv, result) = @tabround.round_csv(csv, options~).unwrap()
///   inspect(result.error, content="2000000")
///   let verified = @tabround.verify_csv(csv, rounded_csv, options~).unwrap()
///   assert_eq(verified, result)
/// }
/// ```
pub fn round_csv(
  csv_text : String,
  options~ : @model.RoundOptions = @model.RoundOptions::default(),
) -> Result[(String, @model.RoundResult), String] {
  let table = match @io.parse_input_csv(csv_text, options.decimals) {
    Ok(t) => t
    Err(@io.CsvError(msg)) => return Err(msg)
  }
  let spec = @model.TableSpec::new(table.values, options~)
  match @solver.solve(spec) {
    Ok(result) => {
      let out_csv = @io.format_csv(
        table.labels,
        result.values,
        options.decimals,
      )
      Ok((out_csv, result))
    }
    Err(@model.InvalidInput(msg)) => Err(msg)
    Err(@model.Infeasible(diag)) => Err(@io.format_diag(diag, options.decimals))
  }
}

///|
/// End-to-end independent CSV verification against the original CSV and options.
pub fn verify_csv(
  input_csv : String,
  output_csv : String,
  options~ : @model.RoundOptions = @model.RoundOptions::default(),
) -> Result[@model.RoundResult, String] {
  let in_table = match @io.parse_input_csv(input_csv, options.decimals) {
    Ok(t) => t
    Err(@io.CsvError(msg)) => return Err(msg)
  }
  let out_table = match @io.parse_output_csv(output_csv, options.decimals) {
    Ok(t) => t
    Err(@io.MalformedCsv(msg) | @io.OffGrid(msg)) => return Err(msg)
  }
  match @io.check_labels(in_table.labels, out_table.labels) {
    Err(msg) => return Err(msg)
    Ok(_) => ()
  }
  let spec = @model.TableSpec::new(in_table.values, options~)
  match @model.verify_values(spec, out_table.values) {
    Ok(result) => Ok(result)
    Err(@model.InvalidSpec(msg) | @model.InvalidResult(msg)) => Err(msg)
  }
}
