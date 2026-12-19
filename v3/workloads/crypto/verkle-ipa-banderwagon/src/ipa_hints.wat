(module
  (import "main" "memory" (memory $m0 1))

  ;; Branch-hinted IPA multiproof domain-index scanner & schedule validator.
  ;; Scans 256-entry domain opening mask for non-zero openings (expected sparse / fast skip).
  (func (export "ipa_scan_domain_hits") (param $mask_ptr i32) (param $n i32) (param $out_idx_ptr i32) (result i32)
    (local $i i32)
    (local $cnt i32)
    (local $v i32)
    (local.set $i (i32.const 0))
    (local.set $cnt (i32.const 0))
    (block $done
      (loop $lp
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $v (i32.load8_u $m0 (i32.add (local.get $mask_ptr) (local.get $i))))
        (@metadata.code.branch_hint "\00")
        (if (i32.ne (local.get $v) (i32.const 0))
          (then
            (i32.store $m0 (i32.add (local.get $out_idx_ptr) (i32.shl (local.get $cnt) (i32.const 2))) (local.get $i))
            (local.set $cnt (i32.add (local.get $cnt) (i32.const 1)))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $cnt)
  )

  ;; Branch-hinted fast-path check for zero-coefficient MSM skip during Verkle commitment
  (func (export "ipa_count_nonzero_limbs") (param $scalars_ptr i32) (param $count i32) (result i32)
    (local $i i32)
    (local $p i32)
    (local $nz i32)
    (local $or_acc i64)
    (local.set $i (i32.const 0))
    (local.set $nz (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $count)))
        (local.set $p (i32.add (local.get $scalars_ptr) (i32.shl (local.get $i) (i32.const 5))))
        (local.set $or_acc
          (i64.or
            (i64.or (i64.load $m0 (local.get $p)) (i64.load $m0 (i32.add (local.get $p) (i32.const 8))))
            (i64.or (i64.load $m0 (i32.add (local.get $p) (i32.const 16))) (i64.load $m0 (i32.add (local.get $p) (i32.const 24))))
          )
        )
        (@metadata.code.branch_hint "\01")
        (if (i64.ne (local.get $or_acc) (i64.const 0))
          (then (local.set $nz (i32.add (local.get $nz) (i32.const 1))))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $nz)
  )
)
