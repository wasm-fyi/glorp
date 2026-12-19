(module
  (import "env" "memory" (memory $mem0 1))
  ;; Secondary linear memory ($fmm_mem) storing FMM narrow-band tags, heap backpointers,
  ;; and per-cell Sussman curvature / Eikonal distance telemetry independently of Memory 0.
  ;; Layout (for up to 16384 cells):
  ;;   0x00000..0x0FFFF : cell state u8 (FMM_FAR=0, FMM_TRIAL=1, FMM_FROZEN=2) + padding
  ;;   0x10000..0x1FFFF : heap_pos[cell] (i32)
  ;;   0x20000..0x2FFFF : band_dist[cell] (f32)
  ;;   0x30000..0x3FFFF : band_curv[cell] (f32)
  (memory $fmm_mem 6)

  ;; Wasm 3.0 exception tags for numerical guards
  (tag $tag_eikonal_neg_disc (param f32))
  (tag $tag_cfl_exceeded (param f32 f32))

  (global $exn_eikonal_caught (mut i32) (i32.const 0))
  (global $exn_cfl_caught (mut i32) (i32.const 0))
  (global $fmm_writes (mut i32) (i32.const 0))

  (func (export "mm_fmm_reset") (param $total i32)
    (memory.fill $fmm_mem (i32.const 0) (i32.const 0) (local.get $total))
    (memory.fill $fmm_mem (i32.const 0x10000) (i32.const 255) (i32.shl (local.get $total) (i32.const 2)))
    (memory.fill $fmm_mem (i32.const 0x20000) (i32.const 0) (i32.shl (local.get $total) (i32.const 2)))
    (memory.fill $fmm_mem (i32.const 0x30000) (i32.const 0) (i32.shl (local.get $total) (i32.const 2)))
    (global.set $exn_eikonal_caught (i32.const 0))
    (global.set $exn_cfl_caught (i32.const 0))
    (global.set $fmm_writes (i32.const 0))
  )

  (func (export "mm_fmm_set_state") (param $idx i32) (param $state i32)
    (i32.store8 $fmm_mem (local.get $idx) (local.get $state))
  )

  (func (export "mm_fmm_get_state") (param $idx i32) (result i32)
    (i32.load8_u $fmm_mem (local.get $idx))
  )

  (func (export "mm_fmm_set_heap_pos") (param $idx i32) (param $pos i32)
    (i32.store $fmm_mem
      (i32.add (i32.const 0x10000) (i32.shl (local.get $idx) (i32.const 2)))
      (local.get $pos))
  )

  (func (export "mm_fmm_get_heap_pos") (param $idx i32) (result i32)
    (i32.load $fmm_mem
      (i32.add (i32.const 0x10000) (i32.shl (local.get $idx) (i32.const 2))))
  )

  (func (export "mm_fmm_record_band") (param $idx i32) (param $dist f32) (param $curv f32)
    (local $off i32)
    (local.set $off (i32.shl (local.get $idx) (i32.const 2)))
    (f32.store $fmm_mem (i32.add (i32.const 0x20000) (local.get $off)) (local.get $dist))
    (f32.store $fmm_mem (i32.add (i32.const 0x30000) (local.get $off)) (local.get $curv))
    (global.set $fmm_writes (i32.add (global.get $fmm_writes) (i32.const 1)))
  )

  ;; Inner 3D quadratic Eikonal solver: throws $tag_eikonal_neg_disc if discriminant < 0
  (func $solve_eikonal_inner (param $a0 f32) (param $a1 f32) (param $a2 f32) (param $ndims i32) (param $dx f32) (result f32)
    (local $sum f32)
    (local $sumsq f32)
    (local $disc f32)
    (local $n f32)
    (if (i32.eq (local.get $ndims) (i32.const 1))
      (then (return (f32.add (local.get $a0) (local.get $dx))))
    )
    (if (i32.eq (local.get $ndims) (i32.const 2))
      (then
        (local.set $sum (f32.add (local.get $a0) (local.get $a1)))
        (local.set $sumsq (f32.add (f32.mul (local.get $a0) (local.get $a0)) (f32.mul (local.get $a1) (local.get $a1))))
        (local.set $disc (f32.sub (f32.mul (local.get $sum) (local.get $sum))
                                  (f32.mul (f32.const 2.0) (f32.sub (local.get $sumsq) (f32.mul (local.get $dx) (local.get $dx))))))
        (if (f32.lt (local.get $disc) (f32.const 0.0))
          (then (throw $tag_eikonal_neg_disc (local.get $disc)))
        )
        (return (f32.mul (f32.const 0.5) (f32.add (local.get $sum) (f32.sqrt (local.get $disc)))))
      )
    )
    ;; 3D quadratic: 3*T^2 - 2*(a0+a1+a2)*T + (a0^2+a1^2+a2^2 - dx^2) = 0
    (local.set $n (f32.const 3.0))
    (local.set $sum (f32.add (f32.add (local.get $a0) (local.get $a1)) (local.get $a2)))
    (local.set $sumsq
      (f32.add
        (f32.add (f32.mul (local.get $a0) (local.get $a0)) (f32.mul (local.get $a1) (local.get $a1)))
        (f32.mul (local.get $a2) (local.get $a2))))
    (local.set $disc
      (f32.sub
        (f32.mul (local.get $sum) (local.get $sum))
        (f32.mul (local.get $n) (f32.sub (local.get $sumsq) (f32.mul (local.get $dx) (local.get $dx))))))
    (if (f32.lt (local.get $disc) (f32.const 0.0))
      (then (throw $tag_eikonal_neg_disc (local.get $disc)))
    )
    (f32.div (f32.add (local.get $sum) (f32.sqrt (local.get $disc))) (local.get $n))
  )

  ;; Guarded 3D Eikonal solver: catches negative discriminant and falls back to lower-dimensional upwind
  (func (export "ls_guard_eikonal_solve") (param $a0 f32) (param $a1 f32) (param $a2 f32) (param $ndims i32) (param $dx f32) (result f32)
    (local $d f32)
    (block $on_neg (result f32)
      (try_table (catch $tag_eikonal_neg_disc $on_neg)
        (return (call $solve_eikonal_inner (local.get $a0) (local.get $a1) (local.get $a2) (local.get $ndims) (local.get $dx)))
      )
      (unreachable)
    )
    (local.set $d)
    (global.set $exn_eikonal_caught (i32.add (global.get $exn_eikonal_caught) (i32.const 1)))
    ;; Fallback to 2D or 1D upwind update
    (if (result f32) (i32.eq (local.get $ndims) (i32.const 3))
      (then
        (block $on_neg2 (result f32)
          (try_table (catch $tag_eikonal_neg_disc $on_neg2)
            (return (call $solve_eikonal_inner (local.get $a0) (local.get $a1) (f32.const 0.0) (i32.const 2) (local.get $dx)))
          )
          (unreachable)
        )
        (drop)
        (f32.add (local.get $a0) (local.get $dx))
      )
      (else
        (f32.add (local.get $a0) (local.get $dx))
      )
    )
  )

  ;; CFL guard using Wasm 3.0 exception handling
  (func $cfl_inner (param $max_vel f32) (param $dx f32) (param $cfl f32) (result f32)
    (local $dt f32)
    (if (f32.gt (local.get $max_vel) (f32.const 2.5))
      (then (throw $tag_cfl_exceeded (local.get $max_vel) (local.get $dx)))
    )
    (f32.div (f32.mul (local.get $cfl) (local.get $dx)) (f32.add (local.get $max_vel) (f32.const 1e-4)))
  )

  (func (export "ls_guard_cfl_dt") (param $max_vel f32) (param $dx f32) (param $cfl f32) (result f32)
    (local $v f32)
    (local $d f32)
    (block $on_cfl (result f32 f32)
      (try_table (catch $tag_cfl_exceeded $on_cfl)
        (return (call $cfl_inner (local.get $max_vel) (local.get $dx) (local.get $cfl)))
      )
      (unreachable)
    )
    (local.set $d)
    (local.set $v)
    (global.set $exn_cfl_caught (i32.add (global.get $exn_cfl_caught) (i32.const 1)))
    (f32.mul (f32.const 0.5) (f32.div (f32.mul (local.get $cfl) (local.get $d)) (local.get $v)))
  )

  (func (export "mm_fmm_digest") (param $total i32) (result i64)
    (local $h i64)
    (local $i i32)
    (local $off i32)
    (local $q0 i32)
    (local $q1 i32)
    (local.set $h (i64.const 14695981039346656037))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $total)))
        (local.set $off (i32.shl (local.get $i) (i32.const 2)))
        (local.set $q0 (i32.trunc_sat_f32_s (f32.mul (f32.load $fmm_mem (i32.add (i32.const 0x20000) (local.get $off))) (f32.const 1024.0))))
        (local.set $q1 (i32.trunc_sat_f32_s (f32.mul (f32.load $fmm_mem (i32.add (i32.const 0x30000) (local.get $off))) (f32.const 64.0))))
        (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (local.get $q0))) (i64.const 1099511628211)))
        (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (local.get $q1))) (i64.const 1099511628211)))
        (local.set $i (i32.add (local.get $i) (i32.const 4)))
        (br $lp)
      )
    )
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $exn_eikonal_caught))) (i64.const 1099511628211)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $exn_cfl_caught))) (i64.const 1099511628211)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $fmm_writes))) (i64.const 1099511628211)))
    (local.get $h)
  )
)
