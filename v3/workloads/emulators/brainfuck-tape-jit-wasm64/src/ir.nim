const
  MAX_IR_OPS* = 8192

type
  IrKind* = enum
    opHalt
    opAdd
    opMove
    opClear
    opMulAdd
    opScan
    opJz
    opJnz
    opOut
    opIn

  IrOp* = object
    kind*: IrKind
    arg*: int32
    factor*: int16

  IrProgram* = object
    ops*: array[MAX_IR_OPS, IrOp]
    len*: int
    rawOps*: int
    fusedLoops*: int

proc isBfChar(c: char): bool {.inline.} =
  c in {'+', '-', '>', '<', '[', ']', '.', ','}

proc tryPeepholeLoop(
  src: string,
  startIdx: int,
  prog: var IrProgram
): int =
  ## Attempts to compile simple inner `[...]` loops starting at `startIdx`:
  ## 1) `[-]` or `[+]` -> opClear
  ## 2) `[>]` or `[<]` or `[>>]` -> opScan(stride)
  ## 3) Balanced multiply/copy loop `[->+++>+<<]` -> opMulAdd(...) + opClear
  ## Returns index after matching `]` if fused, or -1 if general loop.
  let n = src.len
  var i = startIdx + 1
  var ptrOff: int32 = 0
  var offsets: array[16, int32]
  var deltas: array[16, int16]
  var numEntries = 0

  while i < n:
    let c = src[i]
    if c == '[' or c == '.' or c == ',':
      return -1
    elif c == ']':
      # Check scan loop: only pointer moves, non-zero net offset, no cell deltas
      if numEntries == 0 and ptrOff != 0:
        if prog.len < MAX_IR_OPS:
          prog.ops[prog.len] = IrOp(kind: opScan, arg: ptrOff, factor: 0)
          prog.len += 1
          prog.fusedLoops += 1
        return i + 1

      # Must return to offset 0 and decrement origin cell by -1 (or +1 for clear)
      if ptrOff != 0:
        return -1

      var originDelta: int16 = 0
      var otherCount = 0
      for k in 0 ..< numEntries:
        if offsets[k] == 0:
          originDelta = deltas[k]
        elif deltas[k] != 0:
          otherCount += 1

      if otherCount == 0 and (originDelta == -1 or originDelta == 1):
        if prog.len < MAX_IR_OPS:
          prog.ops[prog.len] = IrOp(kind: opClear, arg: 0, factor: 0)
          prog.len += 1
          prog.fusedLoops += 1
        return i + 1

      if originDelta == -1 and otherCount > 0 and prog.len + otherCount + 1 < MAX_IR_OPS:
        for k in 0 ..< numEntries:
          if offsets[k] != 0 and deltas[k] != 0:
            prog.ops[prog.len] = IrOp(kind: opMulAdd, arg: offsets[k], factor: deltas[k])
            prog.len += 1
        prog.ops[prog.len] = IrOp(kind: opClear, arg: 0, factor: 0)
        prog.len += 1
        prog.fusedLoops += 1
        return i + 1

      return -1
    elif c == '>' or c == '<':
      ptrOff += (if c == '>': 1'i32 else: -1'i32)
    elif c == '+' or c == '-':
      let d: int16 = if c == '+': 1'i16 else: -1'i16
      var found = false
      for k in 0 ..< numEntries:
        if offsets[k] == ptrOff:
          deltas[k] += d
          found = true
          break
      if not found:
        if numEntries >= 16:
          return -1
        offsets[numEntries] = ptrOff
        deltas[numEntries] = d
        numEntries += 1
    i += 1

  return -1

proc compileBf*(src: string, prog: var IrProgram): bool =
  prog.len = 0
  prog.rawOps = 0
  prog.fusedLoops = 0

  var bracketStack: array[512, int]
  var sp = 0
  var i = 0
  let n = src.len

  while i < n:
    let c = src[i]
    if not isBfChar(c):
      i += 1
      continue
    prog.rawOps += 1

    if c == '+' or c == '-':
      var delta: int32 = 0
      while i < n:
        let ch = src[i]
        if ch == '+':
          delta += 1
          prog.rawOps += 1
        elif ch == '-':
          delta -= 1
          prog.rawOps += 1
        elif isBfChar(ch):
          break
        i += 1
      prog.rawOps -= 1 # counted first char twice
      let wrapped = ((delta mod 256) + 256) mod 256
      if wrapped != 0:
        if prog.len >= MAX_IR_OPS: return false
        prog.ops[prog.len] = IrOp(kind: opAdd, arg: wrapped, factor: 0)
        prog.len += 1
      continue

    elif c == '>' or c == '<':
      var shift: int32 = 0
      while i < n:
        let ch = src[i]
        if ch == '>':
          shift += 1
          prog.rawOps += 1
        elif ch == '<':
          shift -= 1
          prog.rawOps += 1
        elif isBfChar(ch):
          break
        i += 1
      prog.rawOps -= 1
      if shift != 0:
        if prog.len >= MAX_IR_OPS: return false
        prog.ops[prog.len] = IrOp(kind: opMove, arg: shift, factor: 0)
        prog.len += 1
      continue

    elif c == '[':
      let fusedEnd = tryPeepholeLoop(src, i, prog)
      if fusedEnd >= 0:
        # Count raw ops inside fused loop
        for k in (i + 1) ..< fusedEnd:
          if isBfChar(src[k]):
            prog.rawOps += 1
        i = fusedEnd
        continue
      if sp >= 512 or prog.len >= MAX_IR_OPS: return false
      bracketStack[sp] = prog.len
      sp += 1
      prog.ops[prog.len] = IrOp(kind: opJz, arg: 0, factor: 0)
      prog.len += 1

    elif c == ']':
      if sp <= 0 or prog.len >= MAX_IR_OPS: return false
      sp -= 1
      let openIdx = bracketStack[sp]
      let closeIdx = prog.len
      prog.ops[openIdx].arg = int32(closeIdx + 1)
      prog.ops[closeIdx] = IrOp(kind: opJnz, arg: int32(openIdx + 1), factor: 0)
      prog.len += 1

    elif c == '.':
      if prog.len >= MAX_IR_OPS: return false
      prog.ops[prog.len] = IrOp(kind: opOut, arg: 0, factor: 0)
      prog.len += 1

    elif c == ',':
      if prog.len >= MAX_IR_OPS: return false
      prog.ops[prog.len] = IrOp(kind: opIn, arg: 0, factor: 0)
      prog.len += 1

    i += 1

  if sp != 0 or prog.len >= MAX_IR_OPS:
    return false
  prog.ops[prog.len] = IrOp(kind: opHalt, arg: 0, factor: 0)
  prog.len += 1
  true
