{.push checks: off.}

proc appendStr(buf: ptr UncheckedArray[char], pos: var int32, cap: int32, s: cstring): bool =
  var i = 0
  while s[i] != '\0':
    if pos >= cap:
      return false
    buf[pos] = s[i]
    pos += 1
    i += 1
  true

proc appendInt(buf: ptr UncheckedArray[char], pos: var int32, cap: int32, v: int32): bool =
  var x = v
  if x < 0:
    if pos >= cap: return false
    buf[pos] = '-'
    pos += 1
    x = -x
  var rev: array[16, char]
  var n = 0
  if x == 0:
    rev[0] = '0'
    n = 1
  else:
    while x > 0:
      rev[n] = chr(ord('0') + (x mod 10))
      x = x div 10
      n += 1
  for i in 0 ..< n:
    if pos >= cap: return false
    buf[pos] = rev[n - 1 - i]
    pos += 1
  true

proc synthesizeLispProgram*(buf: ptr UncheckedArray[char], cap: int32, seed: uint64): int32 =
  var pos: int32 = 0
  var st = seed
  template nextRand(): uint64 =
    st += 0x9e3779b97f4a7c15'u64
    var z = st
    z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
    z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
    z xor (z shr 31)

  discard appendStr(buf, pos, cap, "; Synthesized Scheme/Lisp AST corpus\n")
  for idx in 0 ..< 24:
    let r = nextRand()
    let tag = int(r mod 4)
    discard appendStr(buf, pos, cap, "(define (fn-")
    discard appendInt(buf, pos, cap, int32(idx))
    discard appendStr(buf, pos, cap, " x y)\n  ")
    if tag == 0:
      discard appendStr(buf, pos, cap, "`(let ((a ,(+ x ")
      discard appendInt(buf, pos, cap, int32((r shr 8) mod 97))
      discard appendStr(buf, pos, cap, ")) (v #(1 2 ,y \"ok\\n\"))) (cons a (list ,@v))))\n")
    elif tag == 1:
      discard appendStr(buf, pos, cap, "(cond ((= x 0) '(base . #t)) ((< x 0) '(#\\a #\\space #x2a)) (else (list x y (* x y)))))\n")
    elif tag == 2:
      discard appendStr(buf, pos, cap, "#| nested #| block |# comment |# (apply #'list (append '(alpha beta) `(,x . ,y))))\n")
    else:
      discard appendStr(buf, pos, cap, "(letrec ((loop (lambda (n acc) (if (<= n 0) acc (loop (- n 1) (+ acc n)))))) (loop ")
      discard appendInt(buf, pos, cap, int32(10 + ((r shr 12) mod 40)))
      discard appendStr(buf, pos, cap, " #b10101)))\n")
  pos
