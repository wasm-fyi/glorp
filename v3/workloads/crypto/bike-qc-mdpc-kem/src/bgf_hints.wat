(module
  (import "main" "memory" (memory $m0 1))

  ;; Extended-const mask constant for R = 12323 bit indexing
  (global $R_BITS i32 (i32.add (i32.mul (i32.const 192) (i32.const 64)) (i32.const 35)))

  ;; Branch-hinted BGF bit-flipper over UPC counters [0..R_BITS):
  ;; Scans upc[0..len), marks black (upc >= thresh) and gray (upc >= thresh - tau) masks,
  ;; flips error bits in e_bytes (1 bit per byte for fast BGF updates), and tracks flip count.
  (func (export "bgf_flip_pass")
    (param $upc_ptr i32)
    (param $e_ptr i32)
    (param $black_ptr i32)
    (param $gray_ptr i32)
    (param $thresh i32)
    (param $tau i32)
    (param $record_masks i32)
    (result i32)
    (local $i i32)
    (local $cnt i32)
    (local $flips i32)
    (local $gray_thresh i32)
    (local $len i32)
    (local $eb i32)

    (local.set $len (global.get $R_BITS))
    (local.set $gray_thresh (i32.sub (local.get $thresh) (local.get $tau)))
    (local.set $i (i32.const 0))
    (local.set $flips (i32.const 0))

    (block $done
      (loop $lp
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))

        (local.set $cnt (i32.load8_u $m0 (i32.add (local.get $upc_ptr) (local.get $i))))

        ;; Common case: UPC < thresh (no bit flip)
        (@metadata.code.branch_hint "\00")
        (if (i32.ge_u (local.get $cnt) (local.get $thresh))
          (then
            (local.set $eb (i32.load8_u $m0 (i32.add (local.get $e_ptr) (local.get $i))))
            (i32.store8 $m0 (i32.add (local.get $e_ptr) (local.get $i)) (i32.xor (local.get $eb) (i32.const 1)))
            (local.set $flips (i32.add (local.get $flips) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (if (local.get $record_masks)
              (then
                (i32.store8 $m0 (i32.add (local.get $black_ptr) (local.get $i)) (i32.const 1))
                (i32.store8 $m0 (i32.add (local.get $gray_ptr) (local.get $i)) (i32.const 0))
              )
            )
          )
          (else
            (@metadata.code.branch_hint "\00")
            (if (local.get $record_masks)
              (then
                (i32.store8 $m0 (i32.add (local.get $black_ptr) (local.get $i)) (i32.const 0))
                (@metadata.code.branch_hint "\00")
                (if (i32.ge_u (local.get $cnt) (local.get $gray_thresh))
                  (then (i32.store8 $m0 (i32.add (local.get $gray_ptr) (local.get $i)) (i32.const 1)))
                  (else (i32.store8 $m0 (i32.add (local.get $gray_ptr) (local.get $i)) (i32.const 0)))
                )
              )
            )
          )
        )

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $flips)
  )

  ;; Branch-hinted masked BGF pass (only checks positions where mask[i] == 1)
  (func (export "bgf_masked_pass")
    (param $upc_ptr i32)
    (param $e_ptr i32)
    (param $mask_ptr i32)
    (param $thresh i32)
    (result i32)
    (local $i i32)
    (local $len i32)
    (local $flips i32)
    (local $m i32)
    (local $cnt i32)
    (local $eb i32)

    (local.set $len (global.get $R_BITS))
    (local.set $i (i32.const 0))
    (local.set $flips (i32.const 0))

    (block $done
      (loop $lp
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $m (i32.load8_u $m0 (i32.add (local.get $mask_ptr) (local.get $i))))
        (@metadata.code.branch_hint "\00")
        (if (local.get $m)
          (then
            (local.set $cnt (i32.load8_u $m0 (i32.add (local.get $upc_ptr) (local.get $i))))
            (@metadata.code.branch_hint "\01")
            (if (i32.ge_u (local.get $cnt) (local.get $thresh))
              (then
                (local.set $eb (i32.load8_u $m0 (i32.add (local.get $e_ptr) (local.get $i))))
                (i32.store8 $m0 (i32.add (local.get $e_ptr) (local.get $i)) (i32.xor (local.get $eb) (i32.const 1)))
                (local.set $flips (i32.add (local.get $flips) (i32.const 1)))
              )
            )
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $flips)
  )

  ;; Branch-hinted syndrome-weight convergence check (tail-callable)
  (func $syndrome_weight_words (param $ptr i32) (param $idx i32) (param $acc i32) (result i32)
    (local $w i64)
    (@metadata.code.branch_hint "\00")
    (if (i32.ge_u (local.get $idx) (i32.const 193))
      (then (return (local.get $acc)))
    )
    (local.set $w (i64.load $m0 (i32.add (local.get $ptr) (i32.shl (local.get $idx) (i32.const 3)))))
    (local.set $acc (i32.add (local.get $acc) (i32.wrap_i64 (i64.popcnt (local.get $w)))))
    (return_call $syndrome_weight_words
      (local.get $ptr)
      (i32.add (local.get $idx) (i32.const 1))
      (local.get $acc))
  )

  (func (export "bgf_syndrome_converged") (param $s_words_ptr i32) (result i32)
    (local $wt i32)
    (local.set $wt (call $syndrome_weight_words (local.get $s_words_ptr) (i32.const 0) (i32.const 0)))
    ;; Hint: convergence check returns weight (0 == converged)
    (@metadata.code.branch_hint "\01")
    (if (i32.eqz (local.get $wt))
      (then (return (i32.const 0)))
    )
    (local.get $wt)
  )
)
