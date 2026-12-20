const
  INF_COST*: int64 = 1_000_000_000_000'i64
  COST_CARD*: int64 = 1000'i64
  COST_DIAG*: int64 = 1414'i64

type
  Key* = object
    k1*: int64
    k2*: int64

  Coord* = object
    x*: int32
    y*: int32

const
  DX*: array[8, int32] = [1, 1, 0, -1, -1, -1, 0, 1]
  DY*: array[8, int32] = [0, 1, 1, 1, 0, -1, -1, -1]
  IS_DIAG*: array[8, bool] = [false, true, false, true, false, true, false, true]

proc `<`*(a, b: Key): bool {.inline.} =
  if a.k1 != b.k1:
    return a.k1 < b.k1
  return a.k2 < b.k2

proc `<=`*(a, b: Key): bool {.inline.} =
  if a.k1 != b.k1:
    return a.k1 < b.k1
  return a.k2 <= b.k2

proc octileHeuristic*(ax, ay, bx, by: int32): int64 {.inline.} =
  let dx = abs(int64(ax) - int64(bx))
  let dy = abs(int64(ay) - int64(by))
  let mn = if dx < dy: dx else: dy
  let mx = if dx > dy: dx else: dy
  result = mn * COST_DIAG + (mx - mn) * COST_CARD
