import panicoverride
import regex_engine

proc glorpHeapReset() {.importc: "glorp_heap_reset", cdecl.}
proc xxh64(input: pointer, len: csize_t, seed: uint64): uint64 {.importc: "XXH64", cdecl.}
proc exnAuditReset() {.importc: "exn_audit_reset", cdecl.}
proc regexRunGuarded(patId: int32, caseId: int32, budget: int32): int32 {.importc: "regex_run_guarded", cdecl.}
proc exnAuditDigest(): uint64 {.importc: "exn_audit_digest", cdecl.}

type
  RegexCase = object
    patId: int32
    pat: cstring
    text: cstring
    budget: int32
    expectRc: int32 # >=0: match start pos, -1: no match, -2: BacktrackLimitExceeded

proc cstrlen(s: cstring): int32 =
  let p = cast[ptr UncheckedArray[uint8]](s)
  var i: int32 = 0
  while p[i] != 0:
    i += 1
  i

const CASES: array[8, RegexCase] = [
  RegexCase(
    patId: 1,
    pat: "([a-z]+)-\\1",
    text: "id:alpha-alpha!",
    budget: 2000,
    expectRc: 3,
  ),
  RegexCase(
    patId: 2,
    pat: "<([a-z]+)>(.*?)</\\1>",
    text: "hdr <code>wasm3</code> tail",
    budget: 4000,
    expectRc: 4,
  ),
  RegexCase(
    patId: 3,
    pat: "(\\d{4})/(\\d{2})/\\1",
    text: "dt=2026/12/2026",
    budget: 2000,
    expectRc: 3,
  ),
  RegexCase(
    patId: 4,
    pat: "(?:warn|err):([a-z_]+)=\\1",
    text: "err:retry_ok=retry_ok",
    budget: 2000,
    expectRc: 0,
  ),
  RegexCase(
    patId: 5,
    pat: "([a-z]+)-\\1",
    text: "alpha-beta",
    budget: 2000,
    expectRc: -1,
  ),
  # ReDoS catastrophic backtracking cases -> must throw $BacktrackLimitExceeded
  RegexCase(
    patId: 6,
    pat: "^(a+)+$",
    text: "aaaaaaaaaaaaaaaaaaaa!",
    budget: 5000,
    expectRc: -2,
  ),
  RegexCase(
    patId: 7,
    pat: "^(a|aa)+b$",
    text: "aaaaaaaaaaaaaaaaaac",
    budget: 5000,
    expectRc: -2,
  ),
  RegexCase(
    patId: 8,
    pat: "^([a-z]+)+[0-9]$",
    text: "redosbacktrackzz!",
    budget: 4000,
    expectRc: -2,
  ),
]

var gProg: RegexProgram
var gLastMatchLen: int32
var gLastGroupsMask: uint32

proc nim_regex_exec*(patId: int32, caseId: int32, budget: int32): int32 {.exportc, cdecl.} =
  let c = CASES[caseId]
  compileRegex(c.pat, cstrlen(c.pat), gProg)
  runMatcher(addr gProg, patId, c.text, cstrlen(c.text), budget, gLastMatchLen, gLastGroupsMask)

proc benchmark*(): uint64 {.exportc, cdecl.} =
  glorpHeapReset()
  exnAuditReset()

  var acc: uint64 = 0x517cc1b727220a95'u64
  var round: int32 = 0
  while round < 10:
    var i: int32 = 0
    while i < 8:
      let c = CASES[i]
      gLastMatchLen = 0
      gLastGroupsMask = 0
      let rc = regexRunGuarded(c.patId, i, c.budget)
      if rc != c.expectRc:
        return 0xDEAD6000'u64 or uint64(i shl 8) or uint64(rc and 0xFF)
      var rec: array[4, uint32]
      rec[0] = uint32(rc)
      rec[1] = uint32(gLastMatchLen)
      rec[2] = gLastGroupsMask
      rec[3] = uint32(round * 31 + i)
      acc = xxh64(addr rec[0], csize_t(sizeof(rec)), acc)
      i += 1
    round += 1

  let audit = exnAuditDigest()
  var fin: array[2, uint64]
  fin[0] = acc
  fin[1] = audit
  xxh64(addr fin[0], csize_t(sizeof(fin)), 0x9E3779B97F4A7C15'u64)
