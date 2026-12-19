(module
  (import "env" "memory" (memory $mem0 1))

  ;; LoopStmt (24 bytes):
  ;;   +0: u8 op, +1: u8 dst_arr, +2: u8 src_a, +3: u8 src_b
  ;;   +4: i32 dst_off, +8: i32 src_a_off, +12: i32 src_b_off
  ;; Checks whether fusing L1 followed by L2 introduces any fusion-preventing backward dependence (>):
  ;; If L1 writes (dst1, d_off) and L2 reads (dst1, r_off) with r_off > d_off, L2(i) would read L1(i + (r_off - d_off))
  ;; before L1 computes that future iteration! (distance < 0 => direction '>')
  ;; Returns 1 if legal, 0 if illegal.
  (func (export "hint_check_fusion_legality") (param $s1 i32) (param $n1 i32) (param $s2 i32) (param $n2 i32) (result i32)
    (local $i i32)
    (local $j i32)
    (local $p1 i32)
    (local $p2 i32)
    (local $dst1 i32)
    (local $doff1 i32)
    (local $ra i32)
    (local $rb i32)
    (local $roa i32)
    (local $rob i32)

    (local.set $i (i32.const 0))
    (block $done_i
      (loop $lp_i
        (br_if $done_i (i32.ge_s (local.get $i) (local.get $n1)))
        (local.set $p1 (i32.add (local.get $s1) (i32.mul (local.get $i) (i32.const 24))))
        (local.set $dst1 (i32.load8_u $mem0 (i32.add (local.get $p1) (i32.const 1))))
        (local.set $doff1 (i32.load $mem0 (i32.add (local.get $p1) (i32.const 4))))

        (local.set $j (i32.const 0))
        (block $done_j
          (loop $lp_j
            (br_if $done_j (i32.ge_s (local.get $j) (local.get $n2)))
            (local.set $p2 (i32.add (local.get $s2) (i32.mul (local.get $j) (i32.const 24))))
            (local.set $ra (i32.load8_u $mem0 (i32.add (local.get $p2) (i32.const 2))))
            (local.set $rb (i32.load8_u $mem0 (i32.add (local.get $p2) (i32.const 3))))
            (local.set $roa (i32.load $mem0 (i32.add (local.get $p2) (i32.const 8))))
            (local.set $rob (i32.load $mem0 (i32.add (local.get $p2) (i32.const 12))))

            ;; Likely same array doesn't match on every pair -> branch hint 0 (unlikely)
            (@metadata.code.branch_hint "\00")
            (if (i32.eq (local.get $ra) (local.get $dst1))
              (then
                (@metadata.code.branch_hint "\00")
                (if (i32.gt_s (local.get $roa) (local.get $doff1))
                  (then (return (i32.const 0)))
                )
              )
            )
            (@metadata.code.branch_hint "\00")
            (if (i32.eq (local.get $rb) (local.get $dst1))
              (then
                (@metadata.code.branch_hint "\00")
                (if (i32.gt_s (local.get $rob) (local.get $doff1))
                  (then (return (i32.const 0)))
                )
              )
            )
            (local.set $j (i32.add (local.get $j) (i32.const 1)))
            (br $lp_j)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp_i)
      )
    )
    (i32.const 1)
  )
)
