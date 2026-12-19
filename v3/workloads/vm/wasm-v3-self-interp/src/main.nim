import wasm_types
import guest_modules
import interp

proc xxh64(input: pointer, len: csize_t, seed: uint64): uint64 {.importc: "XXH64", cdecl.}

proc mix64(h: var uint64, v: uint64) {.inline.} =
  var buf: array[2, uint64] = [h, v]
  h = xxh64(addr buf[0], csize_t(sizeof(buf)), 0x5741_534d_5633_0001'u64)

proc benchmark*(): uint64 {.exportc.} =
  glorpHeapReset()

  var h = xxh64(unsafeAddr ModFibTail[0], csize_t(ModFibTail.len), 0x1111'u64) xor
          xxh64(unsafeAddr ModMemSortCrc[0], csize_t(ModMemSortCrc.len), 0x2222'u64) xor
          xxh64(unsafeAddr ModSieveIndirect[0], csize_t(ModSieveIndirect.len), 0x3333'u64) xor
          xxh64(unsafeAddr ModLifeGrid[0], csize_t(ModLifeGrid.len), 0x4444'u64)

  var ops1, tails1: uint32
  var mhash1: uint64
  let r1 = runGuestModule(cast[ptr UncheckedArray[uint8]](unsafeAddr ModFibTail[0]), int32(ModFibTail.len), ops1, tails1, mhash1)
  mix64(h, r1)
  mix64(h, uint64(ops1))
  mix64(h, uint64(tails1))

  var ops2, tails2: uint32
  var mhash2: uint64
  let r2 = runGuestModule(cast[ptr UncheckedArray[uint8]](unsafeAddr ModMemSortCrc[0]), int32(ModMemSortCrc.len), ops2, tails2, mhash2)
  mix64(h, r2)
  mix64(h, mhash2)
  mix64(h, uint64(ops2))

  var ops3, tails3: uint32
  var mhash3: uint64
  let r3 = runGuestModule(cast[ptr UncheckedArray[uint8]](unsafeAddr ModSieveIndirect[0]), int32(ModSieveIndirect.len), ops3, tails3, mhash3)
  mix64(h, r3)
  mix64(h, mhash3)
  mix64(h, uint64(tails3))

  var ops4, tails4: uint32
  var mhash4: uint64
  let r4 = runGuestModule(cast[ptr UncheckedArray[uint8]](unsafeAddr ModLifeGrid[0]), int32(ModLifeGrid.len), ops4, tails4, mhash4)
  mix64(h, r4)
  mix64(h, mhash4)
  mix64(h, uint64(ops4))

  # Verify exact semantic equivalence against Wasmtime ground truth for all 4 guest modules
  if r1 != 5109576595'u64 or r2 != 2086693915'u64 or r3 != 3961418853'u64 or r4 != 19783'u64:
    return 0'u64

  h
