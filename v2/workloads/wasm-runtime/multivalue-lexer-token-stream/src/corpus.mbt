fn append_bytes(buf : @buffer.Buffer, b : Bytes) -> Unit {
  buf.write_bytes(b)
}

fn append_uint(buf : @buffer.Buffer, val_in : Int) -> Unit {
  let mut v = val_in
  if v == 0 {
    buf.write_byte(b'0')
    return
  }
  let digits = FixedArray::make(12, b'0')
  let mut n = 0
  while v > 0 {
    digits[n] = (48 + (v % 10)).to_byte()
    v = v / 10
    n = n + 1
  }
  for i = n - 1; i >= 0; i = i - 1 {
    buf.write_byte(digits[i])
  }
}

pub fn build_kat_source() -> Bytes {
  b"/* outer /* nested */ comment */\nfn demo(x : Int) -> Bool {\n  let hex = 0xDEAD_BEEF;\n  let flt = 6.022e+23;\n  let s = \"a\\\"b\\\\c\";\n  if x <<= 2 && hex >= 0x10 {\n    return true;\n  }\n  false\n}\n"
}

pub fn build_error_kat_source() -> Bytes {
  b"let bad = \"unterminated\nlet ok = 0x + 42;\n"
}

pub fn build_large_corpus(num_funcs : Int) -> Bytes {
  let buf = @buffer.new(size_hint=16384)
  append_bytes(buf, b"// Synthesized multi-module source corpus\n")
  append_bytes(
    buf,
    b"pub struct Vec3 { x : Float, y : Float, z : Float }\npub enum Mode { Fast, Exact, Safe }\n\n",
  )

  for f = 0; f < num_funcs; f = f + 1 {
    append_bytes(buf, b"/* Function #")
    append_uint(buf, f)
    append_bytes(buf, b" /* nested block */ */\npub fn kernel_")
    append_uint(buf, f)
    append_bytes(buf, b"(acc : Int, n : Int) -> Int {\n")
    append_bytes(buf, b"  let mut sum = acc + 0x")
    let hex_digits = b"0123456789ABCDEF"
    buf.write_byte(hex_digits[(f * 7 + 3) & 15])
    buf.write_byte(hex_digits[(f * 11 + 5) & 15])
    buf.write_byte(b'_')
    buf.write_byte(hex_digits[(f * 13 + 1) & 15])
    buf.write_byte(hex_digits[(f * 3 + 9) & 15])
    append_bytes(buf, b";\n  let scale = 1.")
    append_uint(buf, 10 + (f % 89))
    append_bytes(buf, b"5e-2;\n  let tag = \"kern_\\\"")
    append_uint(buf, f)
    append_bytes(buf, b"\\\"\";\n")
    append_bytes(buf, b"  let mut i = 0;\n")
    append_bytes(buf, b"  while i < n {\n")
    append_bytes(buf, b"    if (i & 0b11) == 0 && sum != 0 {\n")
    append_bytes(buf, b"      sum += (i << 2) ^ ")
    append_uint(buf, (f * 17 + 23) % 97)
    append_bytes(buf, b";\n    } else if i >= 8 || sum <= 100 {\n")
    append_bytes(buf, b"      sum -= 1;\n    } else {\n")
    append_bytes(buf, b"      sum <<= 1;\n    }\n")
    append_bytes(buf, b"    i += 1;\n  }\n")
    append_bytes(buf, b"  match sum {\n")
    append_bytes(buf, b"    0 => 1,\n")
    append_bytes(buf, b"    _ => sum,\n  }\n}\n\n")
  }
  buf.to_bytes()
}
