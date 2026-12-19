const
  MAX_POOL* = 65536
  MAX_VARS* = 128
  MAX_RULES* = 192
  MAX_RULE_DEPS* = 16
  MAX_RECIPES* = 8

type
  Span* = object
    off*: uint32
    len*: uint32

  VarFlavor* = enum
    vfRecursive = 0  # =
    vfSimple = 1     # := / ::=
    vfAppend = 2     # +=
    vfCond = 3       # ?=

  VarEntry* = object
    name*: Span
    val*: Span
    flavor*: VarFlavor
    active*: bool

  RuleEntry* = object
    target*: Span
    deps*: array[MAX_RULE_DEPS, Span]
    depCount*: uint8
    orderDeps*: array[8, Span]
    orderDepCount*: uint8
    recipes*: array[MAX_RECIPES, Span]
    recipeCount*: uint8
    isPattern*: bool
    isPhony*: bool
    visited*: uint8

  MakefileState* = object
    pool*: array[MAX_POOL, uint8]
    poolLen*: uint32
    vars*: array[MAX_VARS, VarEntry]
    varCount*: uint32
    rules*: array[MAX_RULES, RuleEntry]
    ruleCount*: uint32
    defaultGoal*: int32
    lastRule*: int32
    logicalLines*: uint32
    tabRecipes*: uint32
    patternMatches*: uint32
    varExpansions*: uint32
    errors*: uint32

proc resetState*(st: var MakefileState) =
  st.poolLen = 0
  st.varCount = 0
  st.ruleCount = 0
  st.defaultGoal = -1
  st.lastRule = -1
  st.logicalLines = 0
  st.tabRecipes = 0
  st.patternMatches = 0
  st.varExpansions = 0
  st.errors = 0

proc pushBytes*(st: var MakefileState, src: ptr uint8, n: uint32): Span =
  if n == 0'u32:
    return Span(off: st.poolLen, len: 0'u32)
  if st.poolLen + n > uint32(MAX_POOL):
    st.errors += 1'u32
    return Span(off: 0'u32, len: 0'u32)
  let off = st.poolLen
  for i in 0'u32 ..< n:
    st.pool[off + i] = cast[ptr UncheckedArray[uint8]](src)[i]
  st.poolLen += n
  Span(off: off, len: n)

proc pushStr*(st: var MakefileState, s: string): Span =
  if s.len == 0:
    return Span(off: st.poolLen, len: 0'u32)
  pushBytes(st, cast[ptr uint8](unsafeAddr s[0]), uint32(s.len))

proc spanEq*(st: MakefileState, a: Span, b: Span): bool =
  if a.len != b.len: return false
  for i in 0'u32 ..< a.len:
    if st.pool[a.off + i] != st.pool[b.off + i]: return false
  true

proc spanEqLit*(st: MakefileState, sp: Span, lit: string): bool =
  if sp.len != uint32(lit.len): return false
  for i in 0'u32 ..< sp.len:
    if st.pool[sp.off + i] != uint8(ord(lit[int(i)])): return false
  true

proc spanBytesEq*(st: MakefileState, a: Span, buf: ptr uint8, n: uint32): bool =
  if a.len != n: return false
  let p = cast[ptr UncheckedArray[uint8]](buf)
  for i in 0'u32 ..< n:
    if st.pool[a.off + i] != p[i]: return false
  true
