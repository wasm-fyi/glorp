(module
  ;; Wasm 3.0 memory64 + multi-memory + extended-const BiGRU state archive
  (import "env" "memory" (memory $m0 i64 1))
  (memory $state_mem i64 8)

  ;; Extended-const slot stride: 40 * 96 * 4 = 15360 bytes -> 16384 aligned
  (global $SEQ_STRIDE i64 (i64.mul (i64.const 16) (i64.const 1024)))
  (global $STATE_LIMIT i64 (i64.mul (i64.const 8) (i64.const 65536)))

  (func (export "gru_mm_reset")
    (memory.fill $state_mem (i64.const 0) (i32.const 0) (i64.const 65536))
  )

  (func (export "gru_mm_store_seq") (param $slot i64) (param $src_ptr i64) (param $nbytes i64)
    (local $dst i64)
    (local.set $dst (i64.mul (local.get $slot) (global.get $SEQ_STRIDE)))
    (if (i64.le_u (i64.add (local.get $dst) (local.get $nbytes)) (global.get $STATE_LIMIT))
      (then
        (memory.copy $state_mem $m0 (local.get $dst) (local.get $src_ptr) (local.get $nbytes))
      )
    )
  )

  (func (export "gru_mm_load_seq") (param $slot i64) (param $dst_ptr i64) (param $nbytes i64)
    (local $src i64)
    (local.set $src (i64.mul (local.get $slot) (global.get $SEQ_STRIDE)))
    (if (i64.le_u (i64.add (local.get $src) (local.get $nbytes)) (global.get $STATE_LIMIT))
      (then
        (memory.copy $m0 $state_mem (local.get $dst_ptr) (local.get $src) (local.get $nbytes))
      )
    )
  )
)
