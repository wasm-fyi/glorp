import makefile_model
import makefile_parser

proc mk_wasm_reftype_check(x: uint32): uint32 {.importc.}

var gState: MakefileState
var gExpandOut: array[4096, uint8]
var gStemScratch: array[256, uint8]
var gProcBuf: array[4096, uint8]

proc fnv1aU64(h: uint64, v: uint64): uint64 {.inline.} =
  var acc = h
  for s in 0 ..< 8:
    acc = (acc xor ((v shr (s * 8)) and 0xFF'u64)) * 1099511628211'u64
  acc

proc fnv1aSpan(st: MakefileState, h: uint64, sp: Span): uint64 {.inline.} =
  var acc = h
  for i in 0'u32 ..< sp.len:
    acc = (acc xor uint64(st.pool[sp.off + i])) * 1099511628211'u64
  acc

const SAMPLE_MAKEFILE = """
CC := clang
OPT ?= -O3
CFLAGS := --target=wasm32 $(OPT) -msimd128
CFLAGS += -Wall -Wextra

SRCS := src/lex.c src/parse.c src/ast.c src/eval.c src/main.c
OBJS := $(patsubst src/%.c,obj/%.o,$(SRCS))

ifeq ($(OPT),-O3)
  LDFLAGS := --strip-all --gc-sections
else
  LDFLAGS := --gc-sections
endif

.PHONY: all clean test

all: out.wasm

out.wasm: $(OBJS) | obj
	wasm-ld --no-entry $^ $(LDFLAGS) -o $@
	@echo built $@ from $<

obj/%.o: src/%.c src/common.h | obj
	$(CC) $(CFLAGS) \
	  -c $< -o $@

obj:
	mkdir -p $@

clean:
	rm -rf obj out.wasm
"""

proc bufAppendStr(pos: var uint32, s: string) =
  for ch in s:
    if pos < 4096'u32:
      gProcBuf[pos] = uint8(ord(ch))
      inc pos

proc bufAppendNum(pos: var uint32, v: uint32) =
  if v == 0:
    if pos < 4096'u32:
      gProcBuf[pos] = uint8('0')
      inc pos
    return
  var tmp: array[12, uint8]
  var n = 0
  var x = v
  while x > 0:
    tmp[n] = uint8(ord('0') + int(x mod 10))
    x = x div 10
    inc n
  for i in countdown(n - 1, 0):
    if pos < 4096'u32:
      gProcBuf[pos] = tmp[i]
      inc pos

proc buildProceduralMakefile(seed: uint32): uint32 =
  var pos = 0'u32
  bufAppendStr(pos, "CC := clang\nMODE ?= release\nSRCS :=")
  for i in 0'u32 ..< 14'u32:
    bufAppendStr(pos, " mod_")
    bufAppendNum(pos, (seed * 7'u32 + i) and 63'u32)
    bufAppendStr(pos, ".c")
  bufAppendStr(pos, "\nOBJS := $(patsubst %.c,build/%.o,$(SRCS))\n")
  bufAppendStr(pos, "CFLAGS := -O2 -Iinclude\n")
  if (seed and 1'u32) == 0'u32:
    bufAppendStr(pos, "ifeq ($(MODE),release)\n  CFLAGS += -DNDEBUG\nelse\n  CFLAGS += -DDEBUG\nendif\n")
  bufAppendStr(pos, ".PHONY: all clean\nall: app.wasm\napp.wasm: $(OBJS) | build\n\twasm-ld $^ -o $@\n")
  bufAppendStr(pos, "build/%.o: %.c include/defs.h | build\n\t$(CC) $(CFLAGS) -c $< -o $@\n")
  bufAppendStr(pos, "build:\n\tmkdir -p $@\n")
  pos

proc findRuleForTarget(st: var MakefileState, target: Span, stem: var Span): int32 =
  for i in 0'u32 ..< st.ruleCount:
    if not st.rules[i].isPattern and spanEq(st, st.rules[i].target, target):
      stem = Span(off: 0, len: 0)
      return int32(i)
  for i in 0'u32 ..< st.ruleCount:
    if st.rules[i].isPattern:
      var sLen = 0'u32
      let patPtr = cast[ptr UncheckedArray[uint8]](addr st.pool[st.rules[i].target.off])
      let tgtPtr = cast[ptr UncheckedArray[uint8]](addr st.pool[target.off])
      if matchPattern(patPtr, st.rules[i].target.len, tgtPtr, target.len,
                      cast[ptr UncheckedArray[uint8]](addr gStemScratch[0]), sLen):
        st.patternMatches += 1'u32
        stem = pushBytes(st, addr gStemScratch[0], sLen)
        return int32(i)
  -1

proc walkDag(st: var MakefileState, target: Span, h: var uint64, depth: int32) =
  if depth > 16: return
  var stem: Span
  let rIdx = findRuleForTarget(st, target, stem)
  if rIdx < 0:
    h = fnv1aSpan(st, h, target)
    return
  if not st.rules[rIdx].isPattern and st.rules[rIdx].visited == 2'u8:
    return
  if not st.rules[rIdx].isPattern:
    st.rules[rIdx].visited = 1'u8

  # Build $^ (all deps) and $< (first dep), substituting '%' stem if pattern rule
  var firstDep = Span(off: 0, len: 0)
  let allDepsStart = st.poolLen
  let dc = st.rules[rIdx].depCount
  for d in 0 ..< int(dc):
    let rawDep = st.rules[rIdx].deps[d]
    var resolvedDep = rawDep
    if st.rules[rIdx].isPattern:
      let dStart = st.poolLen
      for k in 0'u32 ..< rawDep.len:
        let ch = st.pool[rawDep.off + k]
        if ch == uint8('%'):
          for m in 0'u32 ..< stem.len:
            if st.poolLen < uint32(MAX_POOL):
              st.pool[st.poolLen] = st.pool[stem.off + m]
              inc st.poolLen
        else:
          if st.poolLen < uint32(MAX_POOL):
            st.pool[st.poolLen] = ch
            inc st.poolLen
      resolvedDep = Span(off: dStart, len: st.poolLen - dStart)
    if d == 0:
      firstDep = resolvedDep
    walkDag(st, resolvedDep, h, depth + 1)

  # Reconstruct allDeps span cleanly
  var allDepsLen = 0'u32
  let allOff = st.poolLen
  for d in 0 ..< int(dc):
    if d > 0 and st.poolLen < uint32(MAX_POOL):
      st.pool[st.poolLen] = uint8(' ')
      inc st.poolLen
    let rawDep = st.rules[rIdx].deps[d]
    for k in 0'u32 ..< rawDep.len:
      let ch = st.pool[rawDep.off + k]
      if ch == uint8('%') and st.rules[rIdx].isPattern:
        for m in 0'u32 ..< stem.len:
          if st.poolLen < uint32(MAX_POOL):
            st.pool[st.poolLen] = st.pool[stem.off + m]
            inc st.poolLen
      else:
        if st.poolLen < uint32(MAX_POOL):
          st.pool[st.poolLen] = ch
          inc st.poolLen
  allDepsLen = st.poolLen - allOff
  let allDeps = Span(off: allOff, len: allDepsLen)
  discard allDepsStart

  # Expand each recipe line with $@, $<, $^, $*
  let rc = st.rules[rIdx].recipeCount
  for ri in 0 ..< int(rc):
    let rsp = st.rules[rIdx].recipes[ri]
    let elen = expandText(st, cast[ptr UncheckedArray[uint8]](addr st.pool[rsp.off]), rsp.len,
                          cast[ptr UncheckedArray[uint8]](addr gExpandOut[0]), 4096'u32,
                          target, firstDep, allDeps, stem, 0)
    for k in 0'u32 ..< elen:
      h = (h xor uint64(gExpandOut[k])) * 1099511628211'u64

  h = fnv1aSpan(st, h, target)
  if not st.rules[rIdx].isPattern:
    st.rules[rIdx].visited = 2'u8

proc benchmark*(): uint64 {.exportc.} =
  var h = 14695981039346656037'u64
  h = fnv1aU64(h, uint64(mk_wasm_reftype_check(0x5A5A'u32)))

  for pass in 0 ..< 8:
    parseMakefile(gState, SAMPLE_MAKEFILE)
    h = fnv1aU64(h, uint64(gState.ruleCount) or (uint64(gState.varCount) shl 16) or (uint64(gState.tabRecipes) shl 32))
    h = fnv1aU64(h, uint64(gState.logicalLines) or (uint64(gState.varExpansions) shl 20))
    if gState.defaultGoal >= 0:
      let goal = gState.rules[gState.defaultGoal].target
      walkDag(gState, goal, h, 0)
    h = fnv1aU64(h, uint64(gState.patternMatches))

    for k in 0'u32 ..< 16'u32:
      let plen = buildProceduralMakefile(k)
      parseMakefileBuf(gState, cast[ptr UncheckedArray[uint8]](addr gProcBuf[0]), plen)
      if gState.defaultGoal >= 0:
        let goal = gState.rules[gState.defaultGoal].target
        walkDag(gState, goal, h, 0)
      h = fnv1aU64(h, uint64(gState.ruleCount) or (uint64(gState.patternMatches) shl 16) or (uint64(gState.errors) shl 32))
  h
