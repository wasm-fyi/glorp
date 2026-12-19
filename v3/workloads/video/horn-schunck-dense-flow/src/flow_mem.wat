(module
  ;; Wasm 3.0 multi-memory + memory64 + relaxed-simd + extended-const ping-pong flow archive
  (import "main" "memory" (memory $m0 i64 1))
  (memory $flow_mem i64 10)

  ;; Extended-const archive layout: up to 8 slots, 40 KiB per u/v plane
  (global $SLOT_STRIDE i64 (i64.mul (i64.const 40960) (i64.const 2)))
  (global $V_OFFSET i64 (i64.add (i64.const 32768) (i64.const 8192)))

  (func (export "flow_mem_reset")
    (memory.fill $flow_mem (i64.const 0) (i32.const 0) (i64.const 655360))
  )

  ;; Archive u and v f32 flow fields from $m0 into secondary memory64 $flow_mem
  (func (export "flow_mem_archive_uv") (param $slot i64) (param $u_ptr i64) (param $v_ptr i64) (param $n_floats i64)
    (local $base i64)
    (local $nbytes i64)
    (local.set $base (i64.mul (local.get $slot) (global.get $SLOT_STRIDE)))
    (local.set $nbytes (i64.shl (local.get $n_floats) (i64.const 2)))
    (memory.copy $flow_mem $m0 (local.get $base) (local.get $u_ptr) (local.get $nbytes))
    (memory.copy $flow_mem $m0 (i64.add (local.get $base) (global.get $V_OFFSET)) (local.get $v_ptr) (local.get $nbytes))
  )

  ;; Compute total flow kinetic energy sum(u^2 + v^2) directly in $flow_mem using f32x4.relaxed_madd
  (func (export "flow_mem_energy_relaxed") (param $slot i64) (param $n_floats i64) (result f32)
    (local $u_base i64)
    (local $v_base i64)
    (local $end_off i64)
    (local $off i64)
    (local $acc v128)
    (local $vu v128)
    (local $vv v128)

    (local.set $u_base (i64.mul (local.get $slot) (global.get $SLOT_STRIDE)))
    (local.set $v_base (i64.add (local.get $u_base) (global.get $V_OFFSET)))
    (local.set $end_off (i64.shl (i64.and (local.get $n_floats) (i64.const -4)) (i64.const 2)))
    (local.set $off (i64.const 0))
    (local.set $acc (v128.const f32x4 0.0 0.0 0.0 0.0))

    (block $done
      (loop $lp
        (br_if $done (i64.ge_u (local.get $off) (local.get $end_off)))
        (local.set $vu (v128.load $flow_mem (i64.add (local.get $u_base) (local.get $off))))
        (local.set $vv (v128.load $flow_mem (i64.add (local.get $v_base) (local.get $off))))
        (local.set $acc (f32x4.relaxed_madd (local.get $vu) (local.get $vu) (local.get $acc)))
        (local.set $acc (f32x4.relaxed_madd (local.get $vv) (local.get $vv) (local.get $acc)))
        (local.set $off (i64.add (local.get $off) (i64.const 16)))
        (br $lp)
      )
    )

    (f32.add
      (f32.add (f32x4.extract_lane 0 (local.get $acc)) (f32x4.extract_lane 1 (local.get $acc)))
      (f32.add (f32x4.extract_lane 2 (local.get $acc)) (f32x4.extract_lane 3 (local.get $acc))))
  )
)
