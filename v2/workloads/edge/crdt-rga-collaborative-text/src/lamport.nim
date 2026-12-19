type
  LamportId* = object
    ts*: uint32
    replica*: uint16

  OpKind* = enum
    opInsert
    opDelete

  RgaOp* = object
    kind*: OpKind
    id*: LamportId
    originLeft*: LamportId
    len*: uint8
    data*: array[8, uint8]

const
  RootId* = LamportId(ts: 0'u32, replica: 0'u16)

proc isRoot*(a: LamportId): bool {.inline.} =
  a.ts == 0'u32 and a.replica == 0'u16

proc `==`*(a, b: LamportId): bool {.inline.} =
  a.ts == b.ts and a.replica == b.replica

proc rgaGreater*(a, b: LamportId): bool {.inline.} =
  ## RGA total order: larger Lamport timestamp orders FIRST (to the left);
  ## ties broken by larger replica id.
  if a.ts != b.ts:
    return a.ts > b.ts
  return a.replica > b.replica

proc packLamport*(id: LamportId): uint64 {.inline.} =
  (uint64(id.ts) shl 16) or uint64(id.replica)
