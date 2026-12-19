# 6-Permutation RDF Triple Index (SPO, SOP, PSO, POS, OSP, OPS)

const
  MAX_TRIPLES* = 4096

  PERM_SPO* = 0
  PERM_SOP* = 1
  PERM_PSO* = 2
  PERM_POS* = 3
  PERM_OSP* = 4
  PERM_OPS* = 5

type
  RdfTriple* {.bycopy.} = object
    k0*: uint64
    k1*: uint64
    k2*: uint64

  IndexRange* = object
    lo*: int32
    hi*: int32

proc sparql_lower_bound_tail*(
  arr: ptr RdfTriple,
  lo: int32,
  hi: int32,
  k0: uint64,
  k1: uint64,
  matchK1: int32
): int32 {.importc, cdecl.}

proc sparql_upper_bound_tail*(
  arr: ptr RdfTriple,
  lo: int32,
  hi: int32,
  k0: uint64,
  k1: uint64,
  matchK1: int32
): int32 {.importc, cdecl.}

var
  gRawTriples*: array[MAX_TRIPLES, RdfTriple]
  gNumTriples*: int32 = 0
  gPermIdx*: array[6, array[MAX_TRIPLES, RdfTriple]]

proc tripleStoreReset*() =
  gNumTriples = 0

proc addTriple*(s, p, o: uint64) =
  if gNumTriples >= MAX_TRIPLES: return
  gRawTriples[gNumTriples].k0 = s
  gRawTriples[gNumTriples].k1 = p
  gRawTriples[gNumTriples].k2 = o
  gNumTriples += 1

proc tripleLess(a, b: RdfTriple): bool {.inline.} =
  if a.k0 != b.k0: return a.k0 < b.k0
  if a.k1 != b.k1: return a.k1 < b.k1
  a.k2 < b.k2

proc sortTripleArray(arr: var array[MAX_TRIPLES, RdfTriple], n: int32) =
  # Shell sort with Knuth-like gaps (deterministic & fast in freestanding Nim)
  var gap = n shr 1
  while gap > 0'i32:
    for i in gap ..< n:
      let temp = arr[i]
      var j = i
      while j >= gap and tripleLess(temp, arr[j - gap]):
        arr[j] = arr[j - gap]
        j -= gap
      arr[j] = temp
    gap = gap shr 1

proc buildAllPermutations*() =
  let n = gNumTriples
  for i in 0 ..< n:
    let t = gRawTriples[i]
    let s = t.k0
    let p = t.k1
    let o = t.k2
    gPermIdx[PERM_SPO][i] = RdfTriple(k0: s, k1: p, k2: o)
    gPermIdx[PERM_SOP][i] = RdfTriple(k0: s, k1: o, k2: p)
    gPermIdx[PERM_PSO][i] = RdfTriple(k0: p, k1: s, k2: o)
    gPermIdx[PERM_POS][i] = RdfTriple(k0: p, k1: o, k2: s)
    gPermIdx[PERM_OSP][i] = RdfTriple(k0: o, k1: s, k2: p)
    gPermIdx[PERM_OPS][i] = RdfTriple(k0: o, k1: p, k2: s)

  for perm in 0 ..< 6:
    sortTripleArray(gPermIdx[perm], n)

proc seekRange*(perm: int, k0: uint64): IndexRange =
  let p = addr gPermIdx[perm][0]
  let lo = sparql_lower_bound_tail(p, 0'i32, gNumTriples, k0, 0'u64, 0'i32)
  let hi = sparql_upper_bound_tail(p, lo, gNumTriples, k0, 0'u64, 0'i32)
  IndexRange(lo: lo, hi: hi)

proc seekRange2*(perm: int, k0: uint64, k1: uint64): IndexRange =
  let p = addr gPermIdx[perm][0]
  let lo = sparql_lower_bound_tail(p, 0'i32, gNumTriples, k0, k1, 1'i32)
  let hi = sparql_upper_bound_tail(p, lo, gNumTriples, k0, k1, 1'i32)
  IndexRange(lo: lo, hi: hi)
