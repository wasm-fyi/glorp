(module
  ;; Wasm 3.0 multi-memory + extended-const ensemble state archive
  (import "env" "memory" (memory $m0 1))
  (memory $ensemble_mem 4)

  (global $BANK_STRIDE i32 (i32.mul (i32.const 2048) (i32.const 8)))
  (global $MEM_LIMIT i32 (i32.mul (i32.const 4) (i32.const 65536)))

  (func (export "sde_mm_reset")
    (memory.fill $ensemble_mem (i32.const 0) (i32.const 0) (i32.const 65536))
  )

  (func (export "sde_mm_store") (param $bank i32) (param $src_ptr i32) (param $nbytes i32)
    (local $dst i32)
    (local.set $dst (i32.mul (local.get $bank) (global.get $BANK_STRIDE)))
    (if (i32.le_u (i32.add (local.get $dst) (local.get $nbytes)) (global.get $MEM_LIMIT))
      (then
        (memory.copy $ensemble_mem $m0 (local.get $dst) (local.get $src_ptr) (local.get $nbytes))
      )
    )
  )

  (func (export "sde_mm_load") (param $bank i32) (param $dst_ptr i32) (param $nbytes i32)
    (local $src i32)
    (local.set $src (i32.mul (local.get $bank) (global.get $BANK_STRIDE)))
    (if (i32.le_u (i32.add (local.get $src) (local.get $nbytes)) (global.get $MEM_LIMIT))
      (then
        (memory.copy $m0 $ensemble_mem (local.get $dst_ptr) (local.get $src) (local.get $nbytes))
      )
    )
  )
)
