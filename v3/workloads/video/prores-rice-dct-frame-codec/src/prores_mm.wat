(module
  ;; Wasm 3.0 memory64 + multi-memory ProRes slice bitstream container
  ;; Secondary memory $slice_mem: 16 pages = 1 MiB (256 slots x 4 KiB stride)
  (import "env" "memory" (memory $m0 i64 1))
  (memory $slice_mem i64 16)

  ;; Extended-const offsets in memory64
  (global $SLOT_STRIDE i64 (i64.mul (i64.const 4096) (i64.const 1)))
  (global $MEM_LIMIT   i64 (i64.mul (i64.const 16) (i64.const 65536)))
  (global $total_slice_bytes (mut i64) (i64.const 0))

  (func (export "prores_mm_reset")
    (global.set $total_slice_bytes (i64.const 0))
    (memory.fill $slice_mem (i64.const 0) (i32.const 0) (i64.const 1048576))
  )

  (func (export "prores_mm_write_slice") (param $slot i64) (param $src_ptr i64) (param $nbytes i64)
    (local $dst i64)
    (local.set $dst (i64.mul (local.get $slot) (global.get $SLOT_STRIDE)))
    (if (i64.le_u (i64.add (local.get $dst) (local.get $nbytes)) (global.get $MEM_LIMIT))
      (then
        (memory.copy $slice_mem $m0 (local.get $dst) (local.get $src_ptr) (local.get $nbytes))
        (global.set $total_slice_bytes (i64.add (global.get $total_slice_bytes) (local.get $nbytes)))
      )
    )
  )

  (func (export "prores_mm_read_slice") (param $slot i64) (param $dst_ptr i64) (param $nbytes i64)
    (local $src i64)
    (local.set $src (i64.mul (local.get $slot) (global.get $SLOT_STRIDE)))
    (if (i64.le_u (i64.add (local.get $src) (local.get $nbytes)) (global.get $MEM_LIMIT))
      (then
        (memory.copy $m0 $slice_mem (local.get $dst_ptr) (local.get $src) (local.get $nbytes))
      )
    )
  )

  (func (export "prores_mm_total_bytes") (result i64)
    (global.get $total_slice_bytes)
  )
)
