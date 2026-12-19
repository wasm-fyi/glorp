(module
  ;; Wasm 3.0 multi-memory (wasm64) + extended-const bitstream archive
  (import "env" "memory" (memory $m0 i64 1))
  (memory $bs_mem i64 16)

  ;; Extended-const global constant offsets (Wasm 3.0 extended-const feature)
  (global $SLOT_STRIDE i64 (i64.add (i64.const 8192) (i64.const 0)))
  (global $ARCHIVE_LIMIT i64 (i64.mul (i64.const 16) (i64.const 65536)))
  (global $total_bytes (mut i64) (i64.const 0))

  (func (export "alac_mm_reset")
    (global.set $total_bytes (i64.const 0))
    (memory.fill $bs_mem (i64.const 0) (i32.const 0) (i64.const 131072))
  )

  (func (export "alac_mm_store_frame") (param $slot i64) (param $src_ptr i64) (param $nbytes i64)
    (local $dst i64)
    (local.set $dst (i64.mul (local.get $slot) (global.get $SLOT_STRIDE)))
    (if (i64.le_u (i64.add (local.get $dst) (local.get $nbytes)) (global.get $ARCHIVE_LIMIT))
      (then
        (memory.copy $bs_mem $m0 (local.get $dst) (local.get $src_ptr) (local.get $nbytes))
        (global.set $total_bytes (i64.add (global.get $total_bytes) (local.get $nbytes)))
      )
    )
  )

  (func (export "alac_mm_load_frame") (param $slot i64) (param $dst_ptr i64) (param $nbytes i64)
    (local $src i64)
    (local.set $src (i64.mul (local.get $slot) (global.get $SLOT_STRIDE)))
    (if (i64.le_u (i64.add (local.get $src) (local.get $nbytes)) (global.get $ARCHIVE_LIMIT))
      (then
        (memory.copy $m0 $bs_mem (local.get $dst_ptr) (local.get $src) (local.get $nbytes))
      )
    )
  )

  (func (export "alac_mm_total_bytes") (result i64)
    (global.get $total_bytes)
  )
)
