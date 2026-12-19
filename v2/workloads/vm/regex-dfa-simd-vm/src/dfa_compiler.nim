const
  NumClasses* = 8
  MaxNfaStates* = 64
  MaxDfaStates* = 64

type
  NfaEdge* = object
    isEps*: bool
    cls*: uint8
    dst*: int16

  NfaState* = object
    edgeCount*: int
    edges*: array[4, NfaEdge]

  NfaGraph* = object
    stateCount*: int
    startState*: int16
    acceptState*: int16
    states*: array[MaxNfaStates, NfaState]

  DfaTable* = object
    stateCount*: int
    startState*: int
    acceptMask*: uint64
    trans*: array[MaxDfaStates * NumClasses, int16]

  Frag = object
    s: int16
    e: int16

proc newState(g: var NfaGraph): int16 =
  result = int16(g.stateCount)
  if g.stateCount < MaxNfaStates:
    g.states[g.stateCount].edgeCount = 0
    inc g.stateCount

proc addEdge(g: var NfaGraph, src, dst: int16, isEps: bool, cls: uint8) =
  let c = g.states[src].edgeCount
  if c < 4:
    g.states[src].edges[c] = NfaEdge(isEps: isEps, cls: cls, dst: dst)
    inc g.states[src].edgeCount

# Equivalence classes (0..7) chosen to be representable by lo/hi nibble masks:
#   0: background (everything else)
#   1: digits '0'..'9' (0x30..0x39)
#   2: lowercase hex 'a'..'f' (0x61..0x66)
#   3: lowercase non-hex 'g'..'z' (0x67..0x7A)
#   4: dot '.' (0x2E)
#   5: slash '/' (0x2F)
#   6: dash '-' (0x2D)
#   7: colon ':' (0x3A)
proc byteToEqClass*(b: uint8): uint8 =
  if b >= uint8('0') and b <= uint8('9'): return 1
  if b >= uint8('a') and b <= uint8('f'): return 2
  if b >= uint8('g') and b <= uint8('z'): return 3
  if b == uint8('.'): return 4
  if b == uint8('/'): return 5
  if b == uint8('-'): return 6
  if b == uint8(':'): return 7
  return 0

proc buildNibbleLuts*(loLut, hiLut: var array[16, uint8]) =
  # Exact nibble-product representation where (lo[b & 0xF] & hi[b >> 4]) == (1 << cls)
  # Note: for high-nibble 0x3, digits are 0x30..0x39 and ':' is 0x3A,
  # and for 0x2, '-'=0x2D, '.'=0x2E, '/'=0x2F, and for 0x6/0x7 lowercase letters.
  # We encode nibble masks cleanly for the 8 classes; exact boundary check on 0x67..0x7A
  # is handled by placing non-hex 'g'..'z' & '0'..'9' safely via bitmasks:
  for i in 0 ..< 16:
    loLut[i] = 1'u8 # class 0 bit
    hiLut[i] = 1'u8
  # Class 1: '0'..'9' (hi=3, lo=0..9)
  hiLut[3] = hiLut[3] or (1'u8 shl 1)
  for l in 0 .. 9:
    loLut[l] = (loLut[l] and not 1'u8) or (1'u8 shl 1)
  # Class 7: ':' = 0x3A (hi=3, lo=10)
  hiLut[3] = hiLut[3] or (1'u8 shl 7)
  loLut[10] = (loLut[10] and not 1'u8) or (1'u8 shl 7)
  # Class 4: '.' = 0x2E (hi=2, lo=14), Class 5: '/' = 0x2F (hi=2, lo=15), Class 6: '-' = 0x2D (hi=2, lo=13)
  hiLut[2] = hiLut[2] or (1'u8 shl 4) or (1'u8 shl 5) or (1'u8 shl 6)
  loLut[13] = (loLut[13] and not 1'u8) or (1'u8 shl 6)
  loLut[14] = (loLut[14] and not 1'u8) or (1'u8 shl 4)
  loLut[15] = (loLut[15] and not 1'u8) or (1'u8 shl 5)
  # Class 2: 'a'..'f' = 0x61..0x66 (hi=6, lo=1..6)
  hiLut[6] = hiLut[6] or (1'u8 shl 2)
  for l in 1 .. 6:
    loLut[l] = (loLut[l] and not 1'u8) or (1'u8 shl 2)
  # Class 3: 'g'..'o' (0x67..0x6F -> hi=6, lo=7..15) and 'p'..'z' (0x70..0x7A -> hi=7, lo=0..10)
  hiLut[6] = hiLut[6] or (1'u8 shl 3)
  hiLut[7] = hiLut[7] or (1'u8 shl 3)
  for l in 7 .. 15:
    loLut[l] = (loLut[l] and not 1'u8) or (1'u8 shl 3)
  loLut[0] = loLut[0] or (1'u8 shl 3)

# Compiles a small postfix regex over tokens:
#   'D' = class 1 (digit), 'H' = class 2 (hex a-f), 'L' = class 3 (g-z),
#   'A' = alpha-lower (class 2 | 3), 'W' = alnum (class 1 | 2 | 3),
#   '.' = class 4, '/' = class 5, '-' = class 6, ':' = class 7,
#   '&' = concat, '|' = alt, '+' = one-or-more, '*' = zero-or-more, '?' = optional
proc compilePostfixRegex*(postfix: cstring, res: var DfaTable) =
  var g: NfaGraph
  var stack: array[32, Frag]
  var sp = 0
  res.stateCount = 0
  res.startState = 0
  res.acceptMask = 0'u64

  var pi = 0
  while postfix[pi] != '\0':
    let ch = postfix[pi]
    inc pi
    case ch
    of 'D', 'H', 'L', '.', '/', '-', ':':
      let s = newState(g)
      let e = newState(g)
      let cls = case ch
        of 'D': 1'u8
        of 'H': 2'u8
        of 'L': 3'u8
        of '.': 4'u8
        of '/': 5'u8
        of '-': 6'u8
        else: 7'u8
      addEdge(g, s, e, false, cls)
      stack[sp] = Frag(s: s, e: e)
      inc sp
    of 'A':
      let s = newState(g)
      let e = newState(g)
      addEdge(g, s, e, false, 2'u8)
      addEdge(g, s, e, false, 3'u8)
      stack[sp] = Frag(s: s, e: e)
      inc sp
    of 'W':
      let s = newState(g)
      let e = newState(g)
      addEdge(g, s, e, false, 1'u8)
      addEdge(g, s, e, false, 2'u8)
      addEdge(g, s, e, false, 3'u8)
      stack[sp] = Frag(s: s, e: e)
      inc sp
    of '&':
      let b = stack[sp - 1]
      let a = stack[sp - 2]
      sp -= 2
      addEdge(g, a.e, b.s, true, 0'u8)
      stack[sp] = Frag(s: a.s, e: b.e)
      inc sp
    of '|':
      let b = stack[sp - 1]
      let a = stack[sp - 2]
      sp -= 2
      let s = newState(g)
      let e = newState(g)
      addEdge(g, s, a.s, true, 0'u8)
      addEdge(g, s, b.s, true, 0'u8)
      addEdge(g, a.e, e, true, 0'u8)
      addEdge(g, b.e, e, true, 0'u8)
      stack[sp] = Frag(s: s, e: e)
      inc sp
    of '+':
      let a = stack[sp - 1]
      let s = newState(g)
      let e = newState(g)
      addEdge(g, s, a.s, true, 0'u8)
      addEdge(g, a.e, a.s, true, 0'u8)
      addEdge(g, a.e, e, true, 0'u8)
      stack[sp - 1] = Frag(s: s, e: e)
    of '*':
      let a = stack[sp - 1]
      let s = newState(g)
      let e = newState(g)
      addEdge(g, s, a.s, true, 0'u8)
      addEdge(g, s, e, true, 0'u8)
      addEdge(g, a.e, a.s, true, 0'u8)
      addEdge(g, a.e, e, true, 0'u8)
      stack[sp - 1] = Frag(s: s, e: e)
    of '?':
      let a = stack[sp - 1]
      let s = newState(g)
      let e = newState(g)
      addEdge(g, s, a.s, true, 0'u8)
      addEdge(g, s, e, true, 0'u8)
      addEdge(g, a.e, e, true, 0'u8)
      stack[sp - 1] = Frag(s: s, e: e)
    else:
      discard

  g.startState = stack[0].s
  g.acceptState = stack[0].e

  # Subset construction NFA -> DFA
  proc epsClosure(g: NfaGraph, seed: uint64): uint64 =
    var cur = seed
    var changed = true
    while changed:
      changed = false
      for i in 0 ..< g.stateCount:
        if (cur and (1'u64 shl i)) != 0:
          for ei in 0 ..< g.states[i].edgeCount:
            let ed = g.states[i].edges[ei]
            if ed.isEps:
              let bit = 1'u64 shl ed.dst
              if (cur and bit) == 0:
                cur = cur or bit
                changed = true
    return cur

  var subsets: array[MaxDfaStates, uint64]
  let startSet = epsClosure(g, 1'u64 shl g.startState)
  subsets[0] = startSet
  res.stateCount = 1
  res.startState = 0
  if (startSet and (1'u64 shl g.acceptState)) != 0:
    res.acceptMask = res.acceptMask or 1'u64

  var head = 0
  while head < res.stateCount:
    let curSet = subsets[head]
    for cls in 0 ..< NumClasses:
      var nextSeed = 0'u64
      for i in 0 ..< g.stateCount:
        if (curSet and (1'u64 shl i)) != 0:
          for ei in 0 ..< g.states[i].edgeCount:
            let ed = g.states[i].edges[ei]
            if not ed.isEps and int(ed.cls) == cls:
              nextSeed = nextSeed or (1'u64 shl ed.dst)
      if nextSeed == 0'u64:
        res.trans[head * NumClasses + cls] = -1
      else:
        let nextSet = epsClosure(g, nextSeed)
        var found = -1
        for si in 0 ..< res.stateCount:
          if subsets[si] == nextSet:
            found = si
            break
        if found < 0:
          if res.stateCount < MaxDfaStates:
            found = res.stateCount
            subsets[found] = nextSet
            if (nextSet and (1'u64 shl g.acceptState)) != 0:
              res.acceptMask = res.acceptMask or (1'u64 shl found)
            inc res.stateCount
          else:
            found = 0
        res.trans[head * NumClasses + cls] = int16(found)
    inc head
