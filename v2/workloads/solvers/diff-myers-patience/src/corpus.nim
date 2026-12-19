import types

proc splitmix64*(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc appendLine(doc: var Document, s: string) =
  let start = int32(doc.buf.len)
  for ch in s:
    doc.buf.add(uint8(ch))
  doc.lines.add(LineSpan(off: start, len: int32(s.len), hash: 0, id: 0))

proc appendRawLine(doc: var Document, a: Document, idx: int) =
  let sp = a.lines[idx]
  let start = int32(doc.buf.len)
  for k in 0 ..< int(sp.len):
    doc.buf.add(a.buf[int(sp.off) + k])
  doc.lines.add(LineSpan(off: start, len: sp.len, hash: 0, id: 0))

proc hexTag(v: uint64): string =
  const digits = "0123456789abcdef"
  var s = newString(8)
  for i in 0 ..< 8:
    s[7 - i] = digits[int((v shr (i * 4)) and 0xF'u64)]
  s

## Generate a pair of realistic multi-function source files with shared boilerplate
## (where Patience unique-line anchoring prevents misaligned braces) + refactored blocks.
proc buildSourcePair*(pairId: int, numFuncs: int, seed: uint64): (Document, Document) =
  var docA = Document(buf: @[], lines: @[])
  var docB = Document(buf: @[], lines: @[])
  var rng = seed

  appendLine(docA, "// Generated module header id=" & $pairId)
  appendLine(docB, "// Generated module header id=" & $pairId)

  # Build blocks of functions in A
  var funcStarts = newSeq[int](numFuncs)
  var funcEnds = newSeq[int](numFuncs)

  for f in 0 ..< numFuncs:
    funcStarts[f] = docA.lines.len
    let tag = hexTag(splitmix64(rng))
    appendLine(docA, "fn pass_handler_" & $f & "_" & tag & "(ctx: &mut Context) -> Status {")
    appendLine(docA, "    let mut acc: u64 = 0;")
    let bodyLines = 6 + int(splitmix64(rng) mod 8'u64)
    for b in 0 ..< bodyLines:
      let r = splitmix64(rng)
      if (r and 3'u64) == 0'u64:
        appendLine(docA, "    if !ctx.check_guard() {")
        appendLine(docA, "        return Status::Invalid;")
        appendLine(docA, "    }")
      else:
        appendLine(docA, "    acc = mix_step(acc, 0x" & hexTag(r) & ");")
    appendLine(docA, "    ctx.commit(acc);")
    appendLine(docA, "    return Status::Ok;")
    appendLine(docA, "}")
    appendLine(docA, "")
    funcEnds[f] = docA.lines.len

  # Construct evolved docB: keep most functions, modify bodies in some, reorder two, insert new ones, delete some
  for f in 0 ..< numFuncs:
    let act = (f + pairId) mod 7
    if act == 1:
      # Deleted function + replaced with compact inline helper
      let tag = hexTag(splitmix64(rng))
      appendLine(docB, "fn inline_replacement_" & $f & "_" & tag & "(ctx: &mut Context) -> Status {")
      appendLine(docB, "    ctx.fast_path(" & $f & ");")
      appendLine(docB, "    return Status::Ok;")
      appendLine(docB, "}")
      appendLine(docB, "")
    elif act == 3:
      # Mutate middle lines while keeping signature & braces intact
      let s = funcStarts[f]
      let e = funcEnds[f]
      for li in s ..< e:
        if li == s + 2 or li == s + 3:
          appendLine(docB, "    // refactored step " & hexTag(splitmix64(rng)))
          appendLine(docB, "    acc = acc.wrapping_add(0x" & hexTag(splitmix64(rng)) & ");")
        else:
          appendRawLine(docB, docA, li)
    elif act == 5 and f + 1 < numFuncs:
      # Swap block f and f+1 (tests Patience LIS choosing largest monotonic chain)
      for li in funcStarts[f + 1] ..< funcEnds[f + 1]:
        appendRawLine(docB, docA, li)
      for li in funcStarts[f] ..< funcEnds[f]:
        appendRawLine(docB, docA, li)
    elif act == 6 and f > 0 and ((f + pairId) mod 7 == 6):
      continue
    else:
      for li in funcStarts[f] ..< funcEnds[f]:
        appendRawLine(docB, docA, li)

  (docA, docB)
