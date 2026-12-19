(module
  (import "main" "memory" (memory $mem0 1))
  ;; Wasm 3.0 Memory64 arena holding ACELP correlation matrix Phi[40][40] (6400 B),
  ;; target correlation d[40] (160 B), and reconstructed speech history.
  (memory $celp_mem i64 4)

  (global $PHI_OFF i64 (i64.const 0))
  (global $D_OFF   i64 (i64.const 8192))

  (func (export "celp_m64_reset")
    (memory.fill $celp_mem (i64.const 0) (i32.const 0) (i64.const 16384))
  )

  (func (export "celp_m64_upload_subframe") (param $phi32 i32) (param $d32 i32)
    (local $i i32)
    (local $v f32)
    ;; Copy 1600 floats of Phi[40][40] from mem0 to memory64 $celp_mem
    (local.set $i (i32.const 0))
    (block $done_phi
      (loop $lp_phi
        (br_if $done_phi (i32.ge_u (local.get $i) (i32.const 1600)))
        (local.set $v (f32.load $mem0 (i32.add (local.get $phi32) (i32.shl (local.get $i) (i32.const 2)))))
        (f32.store $celp_mem
          (i64.add (global.get $PHI_OFF) (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 2)))
          (local.get $v))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp_phi)
      )
    )
    ;; Copy 40 floats of d[40]
    (local.set $i (i32.const 0))
    (block $done_d
      (loop $lp_d
        (br_if $done_d (i32.ge_u (local.get $i) (i32.const 40)))
        (local.set $v (f32.load $mem0 (i32.add (local.get $d32) (i32.shl (local.get $i) (i32.const 2)))))
        (f32.store $celp_mem
          (i64.add (global.get $D_OFF) (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 2)))
          (local.get $v))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp_d)
      )
    )
  )

  ;; Tail-recursive branch-hinted search over Track 3 positions {3, 7, ..., 39}
  ;; given partial numerator `c3` and partial energy `e3` from pulses (0, 1, 2).
  ;; Returns best (track3_pos << 1) | polarity_bit or -1 if none improved (best_num2, best_den).
  (func $track3_tail
    (param $m0 i32) (param $s0 f32)
    (param $m1 i32) (param $s1 f32)
    (param $m2 i32) (param $s2 f32)
    (param $c3 f32) (param $e3 f32)
    (param $m3 i32)
    (param $best_num2 f32) (param $best_den f32) (param $best_m3 i32)
    (result i32)
    (local $d3 f32)
    (local $s3 f32)
    (local $c4 f32)
    (local $p03 f32)
    (local $p13 f32)
    (local $p23 f32)
    (local $p33 f32)
    (local $e4 f32)
    (local $num2 f32)
    (local $lhs f32)
    (local $rhs f32)

    (if (i32.ge_s (local.get $m3) (i32.const 40))
      (then (return (local.get $best_m3)))
    )

    (local.set $d3
      (f32.load $celp_mem
        (i64.add (global.get $D_OFF) (i64.shl (i64.extend_i32_u (local.get $m3)) (i64.const 2)))))
    (local.set $s3
      (if (result f32) (f32.ge (local.get $d3) (f32.const 0.0))
        (then (f32.const 1.0))
        (else (f32.const -1.0))
      )
    )
    (local.set $c4 (f32.add (local.get $c3) (f32.mul (local.get $s3) (local.get $d3))))

    (local.set $p03
      (f32.load $celp_mem
        (i64.add (global.get $PHI_OFF)
          (i64.shl (i64.extend_i32_u (i32.add (i32.mul (local.get $m0) (i32.const 40)) (local.get $m3))) (i64.const 2)))))
    (local.set $p13
      (f32.load $celp_mem
        (i64.add (global.get $PHI_OFF)
          (i64.shl (i64.extend_i32_u (i32.add (i32.mul (local.get $m1) (i32.const 40)) (local.get $m3))) (i64.const 2)))))
    (local.set $p23
      (f32.load $celp_mem
        (i64.add (global.get $PHI_OFF)
          (i64.shl (i64.extend_i32_u (i32.add (i32.mul (local.get $m2) (i32.const 40)) (local.get $m3))) (i64.const 2)))))
    (local.set $p33
      (f32.load $celp_mem
        (i64.add (global.get $PHI_OFF)
          (i64.shl (i64.extend_i32_u (i32.add (i32.mul (local.get $m3) (i32.const 40)) (local.get $m3))) (i64.const 2)))))

    (local.set $e4
      (f32.add
        (local.get $e3)
        (f32.add
          (local.get $p33)
          (f32.mul
            (f32.mul (f32.const 2.0) (local.get $s3))
            (f32.add
              (f32.mul (local.get $s0) (local.get $p03))
              (f32.add
                (f32.mul (local.get $s1) (local.get $p13))
                (f32.mul (local.get $s2) (local.get $p23))))))))
    (if (f32.lt (local.get $e4) (f32.const 1e-6))
      (then (local.set $e4 (f32.const 1e-6)))
    )

    (local.set $num2 (f32.mul (local.get $c4) (local.get $c4)))
    (local.set $lhs (f32.mul (local.get $num2) (local.get $best_den)))
    (local.set $rhs (f32.mul (local.get $best_num2) (local.get $e4)))

    ;; Most candidate positions do NOT beat the running best -> hint not-taken (\00)
    (@metadata.code.branch_hint "\00")
    (if (f32.gt (local.get $lhs) (local.get $rhs))
      (then
        (return_call $track3_tail
          (local.get $m0) (local.get $s0)
          (local.get $m1) (local.get $s1)
          (local.get $m2) (local.get $s2)
          (local.get $c3) (local.get $e3)
          (i32.add (local.get $m3) (i32.const 4))
          (local.get $num2) (local.get $e4) (local.get $m3))
      )
    )
    (return_call $track3_tail
      (local.get $m0) (local.get $s0)
      (local.get $m1) (local.get $s1)
      (local.get $m2) (local.get $s2)
      (local.get $c3) (local.get $e3)
      (i32.add (local.get $m3) (i32.const 4))
      (local.get $best_num2) (local.get $best_den) (local.get $best_m3))
  )

  (func (export "celp_m64_search_track3")
    (param $m0 i32) (param $s0 f32)
    (param $m1 i32) (param $s1 f32)
    (param $m2 i32) (param $s2 f32)
    (param $c3 f32) (param $e3 f32)
    (param $best_num2 f32) (param $best_den f32)
    (result i32)
    (return_call $track3_tail
      (local.get $m0) (local.get $s0)
      (local.get $m1) (local.get $s1)
      (local.get $m2) (local.get $s2)
      (local.get $c3) (local.get $e3)
      (i32.const 3)
      (local.get $best_num2) (local.get $best_den) (i32.const -1))
  )
)
