{.push checks: off.}

const
  ARRAY_LEN* = 8192
  HIST_LEN* = 1024
  BLOCK_SCRATCH* = 256

proc simd_inclusive_scan_i32*(src, dst, scratch: ptr int32, n: int32) {.importc.}
proc simd_exclusive_scan_i32*(src, dst, scratch: ptr int32, n: int32) {.importc.}
proc simd_stream_compact_gt_i32*(src, dst, flags, offsets, scratch: ptr int32, n, threshold: int32): int32 {.importc.}
proc simd_bulk_copy_i32*(dst, src: ptr int32, n: int32) {.importc.}
