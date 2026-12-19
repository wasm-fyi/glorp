(module
  (import "env" "memory" (memory $mem0 1))
  ;; Private Wasm 3.0 multi-memory bank storing converged DC operating point sweeps
  ;; Layout: 256 slots * 256 bytes/slot = 65536 bytes (1 page)
  (memory $mna_bank 1)

  (global $SLOT_STRIDE i32 (i32.const 256))
  (global $MAX_SLOTS   i32 (i32.const 256))
  (global $CLEAR_BYTES i32 (i32.mul (i32.const 256) (i32.const 256)))

  (func (export "mna_mem_reset")
    (memory.fill $mna_bank (i32.const 0) (i32.const 0) (global.get $CLEAR_BYTES))
  )

  (func (export "mna_mem_archive_op") (param $slot i32) (param $src i32) (param $count i32)
    (local $dst i32)
    (local $bytes i32)
    (if (i32.ge_u (local.get $slot) (global.get $MAX_SLOTS))
      (then (return)))
    (local.set $dst (i32.mul (local.get $slot) (global.get $SLOT_STRIDE)))
    (local.set $bytes (i32.shl (local.get $count) (i32.const 3)))
    (if (i32.gt_u (local.get $bytes) (global.get $SLOT_STRIDE))
      (then (local.set $bytes (global.get $SLOT_STRIDE))))
    (memory.copy $mna_bank $mem0 (local.get $dst) (local.get $src) (local.get $bytes))
  )

  (func (export "mna_mem_digest") (param $num_slots i32) (result i64)
    (local $h i64)
    (local $s i32)
    (local $off i32)
    (local $i i32)
    (local $v f64)
    (local $q i64)
    (local.set $h (i64.const -3750763034362895579))
    (local.set $s (i32.const 0))
    (block $done
      (loop $slot_lp
        (br_if $done (i32.ge_u (local.get $s) (local.get $num_slots)))
        (local.set $off (i32.mul (local.get $s) (global.get $SLOT_STRIDE)))
        (local.set $i (i32.const 0))
        (block $inner_done
          (loop $inner_lp
            (br_if $inner_done (i32.ge_u (local.get $i) (i32.const 16)))
            (local.set $v (f64.load $mna_bank (i32.add (local.get $off) (i32.shl (local.get $i) (i32.const 3)))))
            ;; Quantize to microvolts/microamps using saturating trunc
            (local.set $q (i64.trunc_sat_f64_s (f64.mul (local.get $v) (f64.const 1000000.0))))
            (local.set $h (i64.mul (i64.xor (local.get $h) (local.get $q)) (i64.const 1099511628211)))
            (local.set $h (i64.xor (local.get $h) (i64.shr_u (local.get $h) (i64.const 29))))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $inner_lp)
          )
        )
        (local.set $s (i32.add (local.get $s) (i32.const 1)))
        (br $slot_lp)
      )
    )
    (local.get $h)
  )
)
