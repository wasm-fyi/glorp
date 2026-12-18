{.push checks: off.}

import tuple_key, topn_heap

proc glorp_heap_reset() {.importc, cdecl.}

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc fnvU64(h: uint64, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc genRow(rowId: uint32, rng: var uint64, skewed: bool): RowTuple =
  let r1 = splitmix64(rng)
  let r2 = splitmix64(rng)
  result.rowId = rowId
  if skewed:
    result.deptId = int32(r1 and 0x1F'u64)
    result.score = int64((r1 shr 8) and 0xFFF'u64) - 2048'i64
    result.latencyUs = int32((r2 and 0x3FFF'u64) + 10'u64)
  else:
    result.deptId = int32(r1 and 0xFF'u64)
    result.score = int64(r1 shr 16) - 0x7FFF_FFFF_FFFF'i64
    result.latencyUs = int32((r2 and 0xFFFFF'u64) + 1'u64)
  result.flags = uint16((r2 shr 24) and 0xFFFF'u64)
  var nm = 0'u8
  if (r2 and 0x1F'u64) == 0'u64:
    nm = nm or 1'u8 # null score (~3%)
  if ((r2 shr 5) and 0x1F'u64) == 0'u64:
    nm = nm or 2'u8 # null dept (~3%)
  if ((r2 shr 10) and 0x3F'u64) == 0'u64:
    nm = nm or 4'u8 # null latency
  result.nullMask = nm

proc runQuery(
  nRows: int,
  limit: int,
  offset: int,
  skewed: bool,
  spec: OrderSpec,
  seed: uint64,
  h: var uint64
): bool =
  var rng = seed
  var heap = initTopNHeap(limit + offset, spec)
  var bestRow: RowTuple
  var hasBest = false

  for i in 0 ..< nRows:
    let row = genRow(uint32(i), rng, skewed)
    heap.push(row)
    if not hasBest or compareTuples(row, bestRow, spec) < 0'i32:
      bestRow = row
      hasBest = true

  heap.sortAndExtract()

  if heap.items.len == 0:
    return false

  # Verify global minimum matches element 0
  if heap.items[0].rowId != bestRow.rowId:
    return false

  # Verify strict total order across all K kept items
  for i in 0 ..< (heap.items.len - 1):
    if compareTuples(heap.items[i], heap.items[i + 1], spec) > 0'i32:
      return false

  let startIdx = if offset < heap.items.len: offset else: heap.items.len
  let endIdx = if offset + limit < heap.items.len: offset + limit else: heap.items.len
  h = fnvU64(h, heap.pushed)
  h = fnvU64(h, heap.evicted)
  for i in startIdx ..< endIdx:
    let r = heap.items[i]
    h = fnvU64(h, uint64(r.rowId))
    h = fnvU64(h, cast[uint64](r.score))
    h = fnvU64(h, uint64(uint32(r.deptId)))
    h = fnvU64(h, uint64(uint32(r.latencyUs)))
    h = fnvU64(h, uint64(r.nullMask))
  true

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  var h = 14695981039346656037'u64

  # Query 1: ORDER BY score DESC NULLS LAST, latencyUs ASC, flags DESC LIMIT 32
  var spec1: OrderSpec
  spec1.numKeys = 3
  spec1.keys[0] = SortKey(col: ckScore, desc: true, nullsFirst: false)
  spec1.keys[1] = SortKey(col: ckLatency, desc: false, nullsFirst: false)
  spec1.keys[2] = SortKey(col: ckFlags, desc: true, nullsFirst: false)
  if not runQuery(12000, 32, 0, false, spec1, 0x546F_704E_0000_0001'u64, h):
    return 0xDEAD0001'u64

  # Query 2: Skewed ties + NULLS FIRST + LIMIT 64 OFFSET 16
  var spec2: OrderSpec
  spec2.numKeys = 3
  spec2.keys[0] = SortKey(col: ckDept, desc: false, nullsFirst: true)
  spec2.keys[1] = SortKey(col: ckScore, desc: true, nullsFirst: false)
  spec2.keys[2] = SortKey(col: ckLatency, desc: true, nullsFirst: false)
  if not runQuery(12000, 64, 16, true, spec2, 0x546F_704E_0000_0002'u64, h):
    return 0xDEAD0002'u64

  # Query 3: Larger heap K=256 over 16000 rows
  var spec3: OrderSpec
  spec3.numKeys = 2
  spec3.keys[0] = SortKey(col: ckLatency, desc: false, nullsFirst: false)
  spec3.keys[1] = SortKey(col: ckScore, desc: true, nullsFirst: true)
  if not runQuery(16000, 256, 0, false, spec3, 0x546F_704E_0000_0003'u64, h):
    return 0xDEAD0003'u64

  h
