///|
fn main {
  let raw_args = @env.args()
  let args : Array[String] = []
  for i in 1..<raw_args.length() {
    args.push(raw_args[i])
  }
  let code = execute_cli(args)
  if code != 0 {
    exit_ffi(code)
  }
}

///|
fn execute_cli(args : Array[String]) -> Int32 {
  let cmd = match parse_args(args) {
    Ok(c) => c
    Err(msg) => {
      write_stderr("error: \{msg}\n")
      return 2
    }
  }
  match cmd {
    Help =>
      match write_stdout(USAGE) {
        Ok(_) => 0
        Err(msg) => {
          write_stderr("error: \{msg}\n")
          2
        }
      }
    Version =>
      match write_stdout(VERSION_TEXT) {
        Ok(_) => 0
        Err(msg) => {
          write_stderr("error: \{msg}\n")
          2
        }
      }
    Round(in_path, out_path, options) => {
      match out_path {
        Some(dest) =>
          if is_same_file(in_path, dest) {
            write_stderr("error: --out path cannot be the same as input file\n")
            return 2
          }
        None => ()
      }
      let input_text = match read_utf8_file(in_path) {
        Ok(s) => s
        Err(msg) => {
          write_stderr("error: \{msg}\n")
          return 2
        }
      }
      let outcome = run_round_text(input_text, options)
      if outcome.exit_code == 0 {
        match outcome.stdout_text {
          Some(csv) =>
            match out_path {
              Some(dest) =>
                match write_utf8_file(dest, csv) {
                  Ok(_) => ()
                  Err(msg) => {
                    write_stderr("error: \{msg}\n")
                    return 2
                  }
                }
              None =>
                match write_stdout(csv) {
                  Ok(_) => ()
                  Err(msg) => {
                    write_stderr("error: \{msg}\n")
                    return 2
                  }
                }
            }
          None => ()
        }
      }
      if !outcome.stderr_text.is_empty() {
        write_stderr(outcome.stderr_text)
      }
      outcome.exit_code
    }
    Verify(in_path, out_path, options) => {
      let input_text = match read_utf8_file(in_path) {
        Ok(s) => s
        Err(msg) => {
          write_stderr("error: \{msg}\n")
          return 2
        }
      }
      let output_text = match read_utf8_file(out_path) {
        Ok(s) => s
        Err(msg) => {
          write_stderr("error: \{msg}\n")
          return 2
        }
      }
      let outcome = run_verify_text(input_text, output_text, options)
      if !outcome.stderr_text.is_empty() {
        write_stderr(outcome.stderr_text)
      }
      outcome.exit_code
    }
  }
}
