{.push checks: off.}

type
  ColKind* = enum
    ckScore = 0
    ckDept = 1
    ckLatency = 2
    ckFlags = 3

  SortKey* = object
    col*: ColKind
    desc*: bool
    nullsFirst*: bool

  OrderSpec* = object
    keys*: array[4, SortKey]
    numKeys*: int32

  RowTuple* = object
    score*: int64
    deptId*: int32
    latencyUs*: int32
    flags*: uint16
    nullMask*: uint8
    rowId*: uint32

proc isNull*(r: RowTuple, col: ColKind): bool {.inline.} =
  ((r.nullMask shr ord(col)) and 1'u8) != 0'u8

proc cmpInt64(a, b: int64): int32 {.inline.} =
  if a < b: -1'i32
  elif a > b: 1'i32
  else: 0'i32

proc cmpInt32(a, b: int32): int32 {.inline.} =
  if a < b: -1'i32
  elif a > b: 1'i32
  else: 0'i32

proc compareTuples*(a, b: RowTuple, spec: OrderSpec): int32 =
  for i in 0 ..< int(spec.numKeys):
    let k = spec.keys[i]
    let na = isNull(a, k.col)
    let nb = isNull(b, k.col)
    if na or nb:
      if na and nb:
        continue
      if na:
        return if k.nullsFirst: -1'i32 else: 1'i32
      else:
        return if k.nullsFirst: 1'i32 else: -1'i32

    var c = 0'i32
    case k.col
    of ckScore:
      c = cmpInt64(a.score, b.score)
    of ckDept:
      c = cmpInt32(a.deptId, b.deptId)
    of ckLatency:
      c = cmpInt32(a.latencyUs, b.latencyUs)
    of ckFlags:
      c = cmpInt32(int32(a.flags), int32(b.flags))

    if c != 0'i32:
      return if k.desc: -c else: c

  # Deterministic tie-breaker on rowId ASC
  if a.rowId < b.rowId: -1'i32
  elif a.rowId > b.rowId: 1'i32
  else: 0'i32
