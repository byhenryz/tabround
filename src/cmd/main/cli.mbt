///|
enum Command {
  Help
  Version
  Round(String, String?, @model.RoundOptions)
  Verify(String, String, @model.RoundOptions)
}

///|
#derive(Eq, Debug)
#warnings("-deprecated_syntax")
struct CommandOutcome {
  exit_code : Int32
  stdout_text : String?
  stderr_text : String
}

///|
const USAGE : String =
  #|Usage:
  #|  tabround round <input.csv> [--out out.csv] [options]
  #|  tabround verify <input.csv> <output.csv> [options]
  #|
  #|Options:
  #|  --decimals N            Output decimal places (0..4, default: 0)
  #|  --preserve-zero         Explicitly require original zero cells to stay zero
  #|  --row-totals v1,v2,...  Explicit row totals (must be paired with --col-totals)
  #|  --col-totals v1,v2,...  Explicit column totals (must be paired with --row-totals)
  #|  --lock row,col,value    Lock cell (0-based row, col) to value (repeatable)
  #|  -V, --version           Show version information
  #|  -h, --help              Show this help message
  #|

///|
const VERSION_TEXT : String = "tabround 0.1.0\n"

///|
fn split_commas(text : String) -> Array[String] {
  let parts : Array[String] = []
  let cur = StringBuilder()
  for ch in text {
    if ch == ',' {
      parts.push(cur.to_string())
      cur.reset()
    } else {
      cur.write_char(ch)
    }
  }
  parts.push(cur.to_string())
  parts
}

///|
fn parse_nonneg_int(text : String, field : String) -> Result[Int32, String] {
  if text.is_empty() {
    return Err("\{field}: expected a non-negative integer")
  }
  let mut acc = 0L
  for ch in text {
    match ch {
      '0'..<='9' => {
        acc = acc * 10L + (ch.to_int() - '0'.to_int()).to_int64()
        if acc > 2147483647L {
          return Err("\{field}: integer out of range")
        }
      }
      _ => return Err("\{field}: expected a non-negative integer")
    }
  }
  Ok(acc.to_int())
}

///|
fn parse_totals_arg(
  text : String,
  decimals : Int32,
  field : String,
) -> Result[Array[Int64], String] {
  if text.is_empty() {
    return Err("\{field}: expected comma-separated grid values")
  }
  let tokens = split_commas(text)
  let out : Array[Int64] = []
  for i, tok in tokens {
    if tok.is_empty() {
      return Err("\{field}[\{i}]: empty value")
    }
    match @model.parse_ticks(tok, decimals) {
      Ok(v) => out.push(v)
      Err(@model.InputError(msg)) =>
        return Err("\{field}[\{i}] ('\{tok}'): \{msg}")
    }
  }
  Ok(out)
}

///|
fn parse_lock_arg(
  text : String,
  decimals : Int32,
) -> Result[@model.LockedCell, String] {
  let parts = split_commas(text)
  if parts.length() != 3 {
    return Err("--lock '\{text}': expected row,col,value")
  }
  let row = match parse_nonneg_int(parts[0], "--lock row") {
    Ok(v) => v
    Err(msg) => return Err(msg)
  }
  let col = match parse_nonneg_int(parts[1], "--lock col") {
    Ok(v) => v
    Err(msg) => return Err(msg)
  }
  let value = match @model.parse_ticks(parts[2], decimals) {
    Ok(v) => v
    Err(@model.InputError(msg)) =>
      return Err("--lock value ('\{parts[2]}'): \{msg}")
  }
  Ok({ row, col, value, })
}

///|
fn split_flag_value(arg : String) -> (String, String?) {
  let chars = arg.to_array()
  for i, ch in chars {
    if ch == '=' {
      let name = StringBuilder()
      for k in 0..<i {
        name.write_char(chars[k])
      }
      let value = StringBuilder()
      for k in (i + 1)..<chars.length() {
        value.write_char(chars[k])
      }
      return (name.to_string(), Some(value.to_string()))
    }
  }
  (arg, None)
}

///|
fn parse_args(args : Array[String]) -> Result[Command, String] {
  if args.is_empty() {
    return Err("missing subcommand (expected 'round' or 'verify')\n\{USAGE}")
  }
  let sub = args[0]
  if sub == "-h" || sub == "--help" {
    return Ok(Help)
  }
  if sub == "-V" || sub == "--version" {
    if args.length() != 1 {
      return Err("\{sub} does not take additional arguments")
    }
    return Ok(Version)
  }
  if sub != "round" && sub != "verify" {
    return Err("unknown subcommand '\{sub}' (expected 'round' or 'verify')")
  }
  let is_round = sub == "round"
  let positionals : Array[String] = []
  let mut out_path : String? = None
  let mut raw_decimals : String? = None
  let mut preserve_zero = false
  let mut raw_row_totals : String? = None
  let mut raw_col_totals : String? = None
  let raw_locks : Array[String] = []
  let mut positional_only = false
  let mut i = 1
  while i < args.length() {
    let arg = args[i]
    if positional_only {
      positionals.push(arg)
      i += 1
      continue
    }
    if arg == "--" {
      positional_only = true
      i += 1
      continue
    }
    if arg == "-h" || arg == "--help" {
      return Ok(Help)
    }
    if arg.has_prefix("--") {
      let (flag, inline_val) = split_flag_value(arg)
      match flag {
        "--preserve-zero" => {
          if inline_val is Some(_) {
            return Err("--preserve-zero does not take a value")
          }
          preserve_zero = true
          i += 1
        }
        "--out" => {
          if !is_round {
            return Err("--out is only supported by 'round'")
          }
          if out_path is Some(_) {
            return Err("duplicate option --out")
          }
          let val = match inline_val {
            Some(v) => {
              i += 1
              v
            }
            None => {
              if i + 1 >= args.length() {
                return Err("missing value for --out")
              }
              let v = args[i + 1]
              i += 2
              v
            }
          }
          if val.is_empty() {
            return Err("--out path cannot be empty")
          }
          out_path = Some(val)
        }
        "--decimals" => {
          if raw_decimals is Some(_) {
            return Err("duplicate option --decimals")
          }
          let val = match inline_val {
            Some(v) => {
              i += 1
              v
            }
            None => {
              if i + 1 >= args.length() {
                return Err("missing value for --decimals")
              }
              let v = args[i + 1]
              i += 2
              v
            }
          }
          raw_decimals = Some(val)
        }
        "--row-totals" => {
          if raw_row_totals is Some(_) {
            return Err("duplicate option --row-totals")
          }
          let val = match inline_val {
            Some(v) => {
              i += 1
              v
            }
            None => {
              if i + 1 >= args.length() {
                return Err("missing value for --row-totals")
              }
              let v = args[i + 1]
              i += 2
              v
            }
          }
          raw_row_totals = Some(val)
        }
        "--col-totals" => {
          if raw_col_totals is Some(_) {
            return Err("duplicate option --col-totals")
          }
          let val = match inline_val {
            Some(v) => {
              i += 1
              v
            }
            None => {
              if i + 1 >= args.length() {
                return Err("missing value for --col-totals")
              }
              let v = args[i + 1]
              i += 2
              v
            }
          }
          raw_col_totals = Some(val)
        }
        "--lock" => {
          let val = match inline_val {
            Some(v) => {
              i += 1
              v
            }
            None => {
              if i + 1 >= args.length() {
                return Err("missing value for --lock")
              }
              let v = args[i + 1]
              i += 2
              v
            }
          }
          raw_locks.push(val)
        }
        _ => return Err("unknown option '\{flag}'")
      }
    } else if arg.has_prefix("-") && arg.length() > 1 {
      return Err("unknown option '\{arg}'")
    } else {
      positionals.push(arg)
      i += 1
    }
  }

  let decimals = match raw_decimals {
    None => 0
    Some(s) =>
      match parse_nonneg_int(s, "--decimals") {
        Ok(d) if d <= 4 => d
        Ok(_) => return Err("--decimals: expected 0..4")
        Err(msg) => return Err(msg)
      }
  }
  let row_totals = match raw_row_totals {
    None => None
    Some(s) =>
      match parse_totals_arg(s, decimals, "--row-totals") {
        Ok(vals) => Some(vals)
        Err(msg) => return Err(msg)
      }
  }
  let col_totals = match raw_col_totals {
    None => None
    Some(s) =>
      match parse_totals_arg(s, decimals, "--col-totals") {
        Ok(vals) => Some(vals)
        Err(msg) => return Err(msg)
      }
  }
  let locks : Array[@model.LockedCell] = []
  for raw in raw_locks {
    match parse_lock_arg(raw, decimals) {
      Ok(lock) => locks.push(lock)
      Err(msg) => return Err(msg)
    }
  }
  let options : @model.RoundOptions = {
    decimals,
    preserve_zero,
    locks,
    row_totals,
    col_totals,
  }

  if is_round {
    if positionals.length() != 1 {
      return Err("'round' expects exactly 1 input CSV path")
    }
    Ok(Round(positionals[0], out_path, options))
  } else {
    if positionals.length() != 2 {
      return Err(
        "'verify' expects exactly 2 CSV paths: <input.csv> <output.csv>",
      )
    }
    Ok(Verify(positionals[0], positionals[1], options))
  }
}

///|
fn run_round_text(
  input_text : String,
  options : @model.RoundOptions,
) -> CommandOutcome {
  let table = match @io.parse_input_csv(input_text, options.decimals) {
    Ok(t) => t
    Err(@io.CsvError(msg)) =>
      return {
        exit_code: 2,
        stdout_text: None,
        stderr_text: "error: \{msg}\n",
      }
  }
  let spec = @model.TableSpec::new(table.values, options~)
  match @solver.solve(spec) {
    Ok(result) => {
      let csv = @io.format_csv(table.labels, result.values, options.decimals)
      let rows = result.values.length()
      let cols = result.values[0].length()
      let total_str = @io.format_ticks(result.total, options.decimals)
      let err_str = @io.format_raw(result.error, options.decimals)
      let summary = "ok: rounded \{rows}x\{cols} table (decimals=\{options.decimals}, total=\{total_str}, l1_error=\{err_str}, raw_error=\{result.error})\n"
      { exit_code: 0, stdout_text: Some(csv), stderr_text: summary, }
    }
    Err(@model.InvalidInput(msg)) =>
      {
        exit_code: 2,
        stdout_text: None,
        stderr_text: "error: invalid input: \{msg}\n",
      }
    Err(@model.Infeasible(diag)) => {
      let msg = @io.format_diag(diag, options.decimals)
      { exit_code: 1, stdout_text: None, stderr_text: "\{msg}\n", }
    }
  }
}

///|
fn run_verify_text(
  input_text : String,
  output_text : String,
  options : @model.RoundOptions,
) -> CommandOutcome {
  let in_table = match @io.parse_input_csv(input_text, options.decimals) {
    Ok(t) => t
    Err(@io.CsvError(msg)) =>
      return {
        exit_code: 2,
        stdout_text: None,
        stderr_text: "error: input \{msg}\n",
      }
  }
  let spec = @model.TableSpec::new(in_table.values, options~)
  match @model.validate_spec(spec) {
    Err(@model.InputError(msg)) =>
      return {
        exit_code: 2,
        stdout_text: None,
        stderr_text: "error: invalid spec: \{msg}\n",
      }
    Ok(_) => ()
  }
  let out_table = match @io.parse_output_csv(output_text, options.decimals) {
    Ok(t) => t
    Err(@io.MalformedCsv(msg)) =>
      return {
        exit_code: 2,
        stdout_text: None,
        stderr_text: "error: output \{msg}\n",
      }
    Err(@io.OffGrid(msg)) =>
      return {
        exit_code: 1,
        stdout_text: None,
        stderr_text: "verify failed: \{msg}\n",
      }
  }
  match @io.check_labels(in_table.labels, out_table.labels) {
    Err(msg) =>
      return {
        exit_code: 1,
        stdout_text: None,
        stderr_text: "verify failed: \{msg}\n",
      }
    Ok(_) => ()
  }
  match @model.verify_values(spec, out_table.values) {
    Ok(result) => {
      let rows = result.values.length()
      let cols = result.values[0].length()
      let total_str = @io.format_ticks(result.total, options.decimals)
      let err_str = @io.format_raw(result.error, options.decimals)
      let summary = "ok: verified \{rows}x\{cols} table (decimals=\{options.decimals}, total=\{total_str}, l1_error=\{err_str}, raw_error=\{result.error})\n"
      { exit_code: 0, stdout_text: None, stderr_text: summary, }
    }
    Err(@model.InvalidSpec(msg)) =>
      {
        exit_code: 2,
        stdout_text: None,
        stderr_text: "error: invalid spec: \{msg}\n",
      }
    Err(@model.InvalidResult(msg)) =>
      {
        exit_code: 1,
        stdout_text: None,
        stderr_text: "verify failed: \{msg}\n",
      }
  }
}
