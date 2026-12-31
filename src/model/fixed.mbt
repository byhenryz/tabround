///|
/// Number of raw fixed-point sub-units per single output grid tick (`1_000_000`).
pub const SUB_SCALE : Int64 = 1_000_000

///|
/// Error raised when parsing or validating fixed-point table inputs.
#derive(Eq, Debug)
pub suberror InputError {
  InputError(String)
}

///|
/// Checked `Int64` addition returning `InputError` on overflow.
pub fn checked_add(
  a : Int64,
  b : Int64,
  field : String,
) -> Int64 raise InputError {
  if (b > 0L && a > @int64.MAX_VALUE - b) ||
    (b < 0L && a < @int64.MIN_VALUE - b) {
    raise InputError("\{field}: Int64 overflow")
  }
  a + b
}

///|
/// Checked `Int64` subtraction returning `InputError` on overflow.
pub fn checked_sub(
  a : Int64,
  b : Int64,
  field : String,
) -> Int64 raise InputError {
  if (b > 0L && a < @int64.MIN_VALUE + b) ||
    (b < 0L && a > @int64.MAX_VALUE + b) {
    raise InputError("\{field}: Int64 overflow")
  }
  a - b
}

///|
/// Mathematical floor of `raw` to output grid ticks (`floor(raw / SUB_SCALE)`).
pub fn floor_tick(raw : Int64) -> Int64 {
  let truncated = raw / SUB_SCALE
  if raw % SUB_SCALE < 0L {
    truncated - 1L
  } else {
    truncated
  }
}

///|
/// Non-negative fractional remainder in `[0, SUB_SCALE)` above `floor_tick(raw)`.
pub fn fraction(raw : Int64) -> Int64 {
  let remainder = raw % SUB_SCALE
  if remainder < 0L {
    remainder + SUB_SCALE
  } else {
    remainder
  }
}

///|
/// Mathematical ceiling of `raw` to output grid ticks (`ceil(raw / SUB_SCALE)`).
pub fn ceil_tick(raw : Int64) -> Int64 {
  let truncated = raw / SUB_SCALE
  if raw % SUB_SCALE > 0L {
    truncated + 1L
  } else {
    truncated
  }
}

///|
fn parse_fixed(
  text : String,
  decimals : Int32,
  extra : Int32,
) -> Int64 raise InputError {
  if decimals < 0 || decimals > 4 {
    raise InputError("decimals: expected 0..4")
  }
  let places = decimals + extra
  let mut whole_digits = false
  let mut point = false
  let mut fractional_digits = false
  let mut used = 0
  let mut negative = false
  // Accumulate negatively so the magnitude of Int64.MIN_VALUE is representable.
  let mut acc = 0L
  for i, ch in text.iter2() {
    match ch {
      '-' | '+' if i == 0 => negative = ch == '-'
      '.' if whole_digits && !point => point = true
      '0'..<='9' => {
        if point {
          fractional_digits = true
          if used == places {
            guard ch == '0' else {
              raise InputError("value: excess decimal precision")
            }
            continue
          }
          used += 1
        } else {
          whole_digits = true
        }
        acc = append_digit(acc, (ch.to_int() - '0'.to_int()).to_int64())
      }
      _ => raise InputError("value: expected an ordinary decimal")
    }
  }
  if !whole_digits || (point && !fractional_digits) {
    raise InputError("value: expected an ordinary decimal")
  }
  for i = used; i < places; i = i + 1 {
    acc = append_digit(acc, 0L)
  }
  if negative {
    acc
  } else {
    checked_sub(0L, acc, "value")
  }
}

///|
fn append_digit(acc : Int64, digit : Int64) -> Int64 raise InputError {
  guard acc >= @int64.MIN_VALUE / 10L else {
    raise InputError("value: Int64 overflow")
  }
  checked_sub(acc * 10L, digit, "value")
}

///|
/// Parse an original value in units of one millionth of an output tick.
#warnings("-result_error_return")
pub fn parse_raw(text : String, decimals : Int32) -> Result[Int64, InputError] {
  Ok(parse_fixed(text, decimals, 6)) catch {
    error => Err(error)
  }
}

///|
/// Parse a value that must already lie on the output grid.
#warnings("-result_error_return")
pub fn parse_ticks(
  text : String,
  decimals : Int32,
) -> Result[Int64, InputError] {
  Ok(parse_fixed(text, decimals, 0)) catch {
    error => Err(error)
  }
}
