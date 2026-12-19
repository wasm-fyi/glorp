(module
  (import "main" "memory" (memory $m0 1))

  ;; Branch-hinted scan for highest nonzero 32-bit limb in a multi-limb buffer [0..n-1]
  ;; Returns index of highest nonzero limb, or -1 if all zero.
  (func (export "mpfr_find_msb_limb") (param $ptr i32) (param $n i32) (result i32)
    (local $i i32)
    (local $v i32)
    (local.set $i (i32.sub (local.get $n) (i32.const 1)))
    (block $done
      (loop $lp
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.lt_s (local.get $i) (i32.const 0)))
        (local.set $v (i32.load $m0 (i32.add (local.get $ptr) (i32.shl (local.get $i) (i32.const 2)))))
        (@metadata.code.branch_hint "\01")
        (if (i32.ne (local.get $v) (i32.const 0))
          (then (return (local.get $i)))
        )
        (local.set $i (i32.sub (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (i32.const -1)
  )

  ;; Tail-recursive 256-bit fixed-point (8x u32 signed limbs, 2.254 format) CORDIC shift-add kernel.
  ;; State layout at $state_ptr (96 bytes):
  ;;   0..31  : X (8 x u32 little-endian signed 256-bit two's complement)
  ;;  32..63  : Y (8 x u32)
  ;;  64..95  : Z (8 x u32 angle residual)
  ;; $atan_tbl: array of 64 entries x 32 bytes each (256-bit atan(2^-k))
  (func $cordic_step_tail
    (param $state_ptr i32)
    (param $atan_tbl i32)
    (param $tmp_ptr i32)
    (param $k i32)
    (param $max_k i32)
    (result i32)
    (local $x_neg i32)
    (local $z_neg i32)
    (local $wshift i32)
    (local $bshift i32)
    (local $i i32)
    (local $src_i i32)
    (local $lo i32)
    (local $hi i32)
    (local $fill i32)
    (local $carry i64)
    (local $borrow i64)
    (local $xv i64)
    (local $yv i64)
    (local $zv i64)
    (local $av i64)
    (local $s i64)

    (if (i32.ge_s (local.get $k) (local.get $max_k))
      (then (return (local.get $k)))
    )

    ;; Sign of Z is top bit of limb 7 (offset 64 + 28 = 92)
    (local.set $z_neg
      (i32.lt_s (i32.load $m0 (i32.add (local.get $state_ptr) (i32.const 92))) (i32.const 0)))

    (local.set $wshift (i32.shr_u (local.get $k) (i32.const 5)))
    (local.set $bshift (i32.and (local.get $k) (i32.const 31)))

    ;; Compute shifted X -> tmp[0..31], shifted Y -> tmp[32..63]
    (local.set $fill
      (select (i32.const -1) (i32.const 0)
        (i32.lt_s (i32.load $m0 (i32.add (local.get $state_ptr) (i32.const 28))) (i32.const 0))))
    (local.set $i (i32.const 0))
    (block $sx_done
      (loop $sx_lp
        (br_if $sx_done (i32.ge_s (local.get $i) (i32.const 8)))
        (local.set $src_i (i32.add (local.get $i) (local.get $wshift)))
        (if (i32.ge_s (local.get $src_i) (i32.const 8))
          (then (local.set $lo (local.get $fill)))
          (else (local.set $lo (i32.load $m0 (i32.add (local.get $state_ptr) (i32.shl (local.get $src_i) (i32.const 2))))))
        )
        (if (i32.eqz (local.get $bshift))
          (then
            (i32.store $m0 (i32.add (local.get $tmp_ptr) (i32.shl (local.get $i) (i32.const 2))) (local.get $lo))
          )
          (else
            (if (i32.ge_s (i32.add (local.get $src_i) (i32.const 1)) (i32.const 8))
              (then (local.set $hi (local.get $fill)))
              (else (local.set $hi (i32.load $m0 (i32.add (local.get $state_ptr) (i32.shl (i32.add (local.get $src_i) (i32.const 1)) (i32.const 2))))))
            )
            (i32.store $m0 (i32.add (local.get $tmp_ptr) (i32.shl (local.get $i) (i32.const 2)))
              (i32.or (i32.shr_u (local.get $lo) (local.get $bshift))
                      (i32.shl (local.get $hi) (i32.sub (i32.const 32) (local.get $bshift)))))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $sx_lp)
      )
    )

    ;; Shifted Y -> tmp[32..63]
    (local.set $fill
      (select (i32.const -1) (i32.const 0)
        (i32.lt_s (i32.load $m0 (i32.add (local.get $state_ptr) (i32.const 60))) (i32.const 0))))
    (local.set $i (i32.const 0))
    (block $sy_done
      (loop $sy_lp
        (br_if $sy_done (i32.ge_s (local.get $i) (i32.const 8)))
        (local.set $src_i (i32.add (local.get $i) (local.get $wshift)))
        (if (i32.ge_s (local.get $src_i) (i32.const 8))
          (then (local.set $lo (local.get $fill)))
          (else (local.set $lo (i32.load $m0 (i32.add (local.get $state_ptr) (i32.add (i32.const 32) (i32.shl (local.get $src_i) (i32.const 2)))))))
        )
        (if (i32.eqz (local.get $bshift))
          (then
            (i32.store $m0 (i32.add (local.get $tmp_ptr) (i32.add (i32.const 32) (i32.shl (local.get $i) (i32.const 2)))) (local.get $lo))
          )
          (else
            (if (i32.ge_s (i32.add (local.get $src_i) (i32.const 1)) (i32.const 8))
              (then (local.set $hi (local.get $fill)))
              (else (local.set $hi (i32.load $m0 (i32.add (local.get $state_ptr) (i32.add (i32.const 32) (i32.shl (i32.add (local.get $src_i) (i32.const 1)) (i32.const 2)))))))
            )
            (i32.store $m0 (i32.add (local.get $tmp_ptr) (i32.add (i32.const 32) (i32.shl (local.get $i) (i32.const 2))))
              (i32.or (i32.shr_u (local.get $lo) (local.get $bshift))
                      (i32.shl (local.get $hi) (i32.sub (i32.const 32) (local.get $bshift)))))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $sy_lp)
      )
    )

    ;; Apply rotation step: if z >= 0: X' = X - sy, Y' = Y + sx, Z' = Z - atan[k]
    ;;                       if z <  0: X' = X + sy, Y' = Y - sx, Z' = Z + atan[k]
    (local.set $carry (i64.const 0))
    (local.set $borrow (i64.const 0))
    (local.set $i (i32.const 0))
    (block $upd_done
      (loop $upd_lp
        (br_if $upd_done (i32.ge_s (local.get $i) (i32.const 8)))
        (local.set $xv (i64.load32_u $m0 (i32.add (local.get $state_ptr) (i32.shl (local.get $i) (i32.const 2)))))
        (local.set $yv (i64.load32_u $m0 (i32.add (local.get $state_ptr) (i32.add (i32.const 32) (i32.shl (local.get $i) (i32.const 2))))))
        (local.set $zv (i64.load32_u $m0 (i32.add (local.get $state_ptr) (i32.add (i32.const 64) (i32.shl (local.get $i) (i32.const 2))))))
        (local.set $av (i64.load32_u $m0 (i32.add (local.get $atan_tbl) (i32.add (i32.shl (local.get $k) (i32.const 5)) (i32.shl (local.get $i) (i32.const 2))))))

        (@metadata.code.branch_hint "\00")
        (if (local.get $z_neg)
          (then
            ;; X += sy (using carry), Y -= sx (using borrow)
            (local.set $s (i64.add (local.get $xv) (i64.add (i64.load32_u $m0 (i32.add (local.get $tmp_ptr) (i32.add (i32.const 32) (i32.shl (local.get $i) (i32.const 2))))) (local.get $carry))))
            (i32.store $m0 (i32.add (local.get $state_ptr) (i32.shl (local.get $i) (i32.const 2))) (i32.wrap_i64 (local.get $s)))
            (local.set $carry (i64.shr_u (local.get $s) (i64.const 32)))

            (local.set $s (i64.sub (local.get $yv) (i64.add (i64.load32_u $m0 (i32.add (local.get $tmp_ptr) (i32.shl (local.get $i) (i32.const 2)))) (local.get $borrow))))
            (i32.store $m0 (i32.add (local.get $state_ptr) (i32.add (i32.const 32) (i32.shl (local.get $i) (i32.const 2)))) (i32.wrap_i64 (local.get $s)))
            (local.set $borrow (i64.and (i64.shr_u (local.get $s) (i64.const 63)) (i64.const 1)))
          )
          (else
            ;; X -= sy (using borrow), Y += sx (using carry)
            (local.set $s (i64.sub (local.get $xv) (i64.add (i64.load32_u $m0 (i32.add (local.get $tmp_ptr) (i32.add (i32.const 32) (i32.shl (local.get $i) (i32.const 2))))) (local.get $borrow))))
            (i32.store $m0 (i32.add (local.get $state_ptr) (i32.shl (local.get $i) (i32.const 2))) (i32.wrap_i64 (local.get $s)))
            (local.set $borrow (i64.and (i64.shr_u (local.get $s) (i64.const 63)) (i64.const 1)))

            (local.set $s (i64.add (local.get $yv) (i64.add (i64.load32_u $m0 (i32.add (local.get $tmp_ptr) (i32.shl (local.get $i) (i32.const 2)))) (local.get $carry))))
            (i32.store $m0 (i32.add (local.get $state_ptr) (i32.add (i32.const 32) (i32.shl (local.get $i) (i32.const 2)))) (i32.wrap_i64 (local.get $s)))
            (local.set $carry (i64.shr_u (local.get $s) (i64.const 32)))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $upd_lp)
      )
    )

    ;; Update Z += atan[k] or Z -= atan[k]
    (local.set $carry (i64.const 0))
    (local.set $borrow (i64.const 0))
    (local.set $i (i32.const 0))
    (block $z_done
      (loop $z_lp
        (br_if $z_done (i32.ge_s (local.get $i) (i32.const 8)))
        (local.set $zv (i64.load32_u $m0 (i32.add (local.get $state_ptr) (i32.add (i32.const 64) (i32.shl (local.get $i) (i32.const 2))))))
        (local.set $av (i64.load32_u $m0 (i32.add (local.get $atan_tbl) (i32.add (i32.shl (local.get $k) (i32.const 5)) (i32.shl (local.get $i) (i32.const 2))))))
        (if (local.get $z_neg)
          (then
            (local.set $s (i64.add (local.get $zv) (i64.add (local.get $av) (local.get $carry))))
            (i32.store $m0 (i32.add (local.get $state_ptr) (i32.add (i32.const 64) (i32.shl (local.get $i) (i32.const 2)))) (i32.wrap_i64 (local.get $s)))
            (local.set $carry (i64.shr_u (local.get $s) (i64.const 32)))
          )
          (else
            (local.set $s (i64.sub (local.get $zv) (i64.add (local.get $av) (local.get $borrow))))
            (i32.store $m0 (i32.add (local.get $state_ptr) (i32.add (i32.const 64) (i32.shl (local.get $i) (i32.const 2)))) (i32.wrap_i64 (local.get $s)))
            (local.set $borrow (i64.and (i64.shr_u (local.get $s) (i64.const 63)) (i64.const 1)))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $z_lp)
      )
    )

    (return_call $cordic_step_tail
      (local.get $state_ptr)
      (local.get $atan_tbl)
      (local.get $tmp_ptr)
      (i32.add (local.get $k) (i32.const 1))
      (local.get $max_k))
  )

  (func (export "mpfr_cordic_rotate_tail")
    (param $state_ptr i32) (param $atan_tbl i32) (param $tmp_ptr i32) (param $iters i32) (result i32)
    (return_call $cordic_step_tail
      (local.get $state_ptr)
      (local.get $atan_tbl)
      (local.get $tmp_ptr)
      (i32.const 0)
      (local.get $iters))
  )
)
