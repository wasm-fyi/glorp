import recursion_kernels

proc glorp_heap_reset() {.importc.}

proc verifyKat(): bool =
  if ackermann(2'u32, 5'u32) != 13'u32: return false
  if ackermann(3'u32, 4'u32) != 125'u32: return false
  if ackermann(3'u32, 6'u32) != 509'u32: return false
  if mccarthy91(45) != 91: return false
  if mccarthy91(100) != 91: return false
  if mccarthy91(115) != 105: return false
  if tak(18, 12, 6) != 7: return false
  if hofFemale(7'u32) != 5'u32: return false
  if hofMale(7'u32) != 4'u32: return false
  return true

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()
  if not verifyKat():
    return 0xDEAD0001'u64

  var h = 14695981039346656037'u64

  # 1. Bounded Ackermann sweep up to A(3, 7) = 1021 (deep linear call chain)
  for m in 0'u32 .. 3'u32:
    let maxN = if m < 3'u32: 12'u32 else: 7'u32
    for n in 0'u32 .. maxN:
      h = fnv64(h, uint64(ackermann(m, n)))

  # 2. McCarthy-91 sweep across sub-100 & above-100 ranges
  for x in 0'i32 .. 120'i32:
    h = fnv64(h, uint64(uint32(mccarthy91(x))))

  # 3. Takeuchi triply-recursive kernels
  h = fnv64(h, uint64(uint32(tak(18, 12, 6))))
  h = fnv64(h, uint64(uint32(tak(21, 14, 7))))

  # 4. Hofstadter Female/Male mutual recursion sequence
  for k in 0'u32 .. 22'u32:
    h = fnv64(h, (uint64(hofFemale(k)) shl 32) or uint64(hofMale(k)))

  # 5. Salted recursive Fibonacci tree
  for f in 10'u32 .. 22'u32:
    h = fnv64(h, recFibSplit(f, uint64(f) * 17'u64))

  # 6. Deep 12-argument mutual recursion with stack-allocated Frame12 structs
  for round in 0'u32 .. 7'u32:
    var outFrame: Frame12
    let base = uint64(round + 1'u32) * 0x1020304050607080'u64
    let res = ping12(
      180'u32,
      base + 1'u64, base + 2'u64, base + 3'u64, base + 4'u64,
      base + 5'u64, base + 6'u64, base + 7'u64, base + 8'u64,
      base + 9'u64, base + 10'u64, base + 11'u64, base + 12'u64,
      addr outFrame
    )
    h = fnv64(h, res)
    h = fnv64(h, outFrame.a0 xor outFrame.a6 xor outFrame.a11)

  result = h
