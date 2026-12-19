(module
  ;; Wasm 3.0 memory64 + multi-memory + extended-const weight snapshot archive
  (import "env" "memory" (memory $m0 i64 1))
  (memory $archive_mem i64 4)

  ;; Extended-const slot stride: 10 * 64 * 4 = 2560 bytes -> 4096 aligned
  (global $SLOT_STRIDE i64 (i64.mul (i64.const 4) (i64.const 1024)))
  (global $ARCHIVE_LIMIT i64 (i64.mul (i64.const 4) (i64.const 65536)))

  (func (export "pa_mm_reset")
    (memory.fill $archive_mem (i64.const 0) (i32.const 0) (i64.const 65536))
  )

  (func (export "pa_mm_store_weights") (param $slot i64) (param $src_ptr i64) (param $nbytes i64)
    (local $dst i64)
    (local.set $dst (i64.mul (local.get $slot) (global.get $SLOT_STRIDE)))
    (if (i64.le_u (i64.add (local.get $dst) (local.get $nbytes)) (global.get $ARCHIVE_LIMIT))
      (then
        (memory.copy $archive_mem $m0 (local.get $dst) (local.get $src_ptr) (local.get $nbytes))
      )
    )
  )

  (func (export "pa_mm_load_weights") (param $slot i64) (param $dst_ptr i64) (param $nbytes i64)
    (local $src i64)
    (local.set $src (i64.mul (local.get $slot) (global.get $SLOT_STRIDE)))
    (if (i64.le_u (i64.add (local.get $src) (local.get $nbytes)) (global.get $ARCHIVE_LIMIT))
      (then
        (memory.copy $m0 $archive_mem (local.get $dst_ptr) (local.get $src) (local.get $nbytes))
      )
    )
  )
)
