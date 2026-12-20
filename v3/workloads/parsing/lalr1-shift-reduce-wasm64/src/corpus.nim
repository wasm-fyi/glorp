{.push checks: off.}

const
  KAT_VALID_SRC* = cstring(
    "let a: int = (10 + 20) * 3 - 5 % 3;\n" &
    "let b: int = -a + 100 / 4;\n" &
    "let flag: bool = (a < b) && !(false || (a == 85));\n" &
    "if (flag) {\n" &
    "  if (a < 100) a = a + 1; else a = a - 1;\n" &
    "} else {\n" &
    "  while (a < 90) { a = a + 2; }\n" &
    "}\n"
  )

  KAT_PANIC_SRC* = cstring(
    "let x: int = 42;\n" &
    "let broken = + * 99 ;\n" &
    "let y: int = x * 2 + 7;\n" &
    "if (x < y) { x = x + 3; }\n" &
    "bad @@ syntax here ;\n" &
    "let ok: bool = x < y;\n"
  )

const
  MAX_GEN_BUF* = 4096

var
  gGenBuf*: array[MAX_GEN_BUF, char]

proc putStr(pos: var int, s: cstring) =
  var i = 0
  while s[i] != '\0' and pos < MAX_GEN_BUF - 1:
    gGenBuf[pos] = s[i]
    pos += 1
    i += 1

proc putInt(pos: var int, v: int32) =
  var n = v
  if n == 0:
    if pos < MAX_GEN_BUF - 1:
      gGenBuf[pos] = '0'
      pos += 1
    return
  var tmp: array[12, char]
  var t = 0
  while n > 0:
    tmp[t] = chr(ord('0') + (n mod 10))
    n = n div 10
    t += 1
  while t > 0 and pos < MAX_GEN_BUF - 1:
    t -= 1
    gGenBuf[pos] = tmp[t]
    pos += 1

proc splitmix(s: var uint64): uint64 {.inline.} =
  s += 0x9e3779b97f4a7c15'u64
  var z = s
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc generateProgram*(seed: uint64, injectErrors: bool): int =
  var rng = seed
  var pos = 0

  putStr(pos, "let acc: int = 1;\n")
  putStr(pos, "let lim: int = 64;\n")
  putStr(pos, "let cond: bool = true;\n")

  for s in 0 ..< 14:
    let kind = int(splitmix(rng) mod 5'u64)
    if injectErrors and (s == 4 or s == 10):
      putStr(pos, "let err")
      putInt(pos, int32(s))
      putStr(pos, ": int = (1 + * 2;\n")
      continue

    case kind
    of 0:
      putStr(pos, "let v")
      putInt(pos, int32(s))
      putStr(pos, ": int = (acc + ")
      putInt(pos, int32((splitmix(rng) mod 40'u64) + 1'u64))
      putStr(pos, ") * ")
      putInt(pos, int32((splitmix(rng) mod 7'u64) + 2'u64))
      putStr(pos, " - ")
      putInt(pos, int32((splitmix(rng) mod 13'u64) + 1'u64))
      putStr(pos, ";\n")
    of 1:
      putStr(pos, "acc = (acc * 3 + ")
      putInt(pos, int32((splitmix(rng) mod 19'u64) + 1'u64))
      putStr(pos, ") % 97 + -2;\n")
    of 2:
      putStr(pos, "cond = (acc < lim) && !(acc == ")
      putInt(pos, int32(splitmix(rng) mod 50'u64))
      putStr(pos, ") || false;\n")
    of 3:
      putStr(pos, "if (cond && acc < 120) { acc = acc + ")
      putInt(pos, int32((splitmix(rng) mod 9'u64) + 1'u64))
      putStr(pos, "; } else { acc = acc - 1; }\n")
    else:
      putStr(pos, "while (acc < ")
      putInt(pos, int32((splitmix(rng) mod 30'u64) + 10'u64))
      putStr(pos, ") { acc = acc + 5; }\n")

  gGenBuf[pos] = '\0'
  return pos
