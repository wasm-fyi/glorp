(module
  (import "env" "memory" (memory $mem0 1))
  ;; Isolated memory 1 for SRS G1 powers (0x0000..0x0FFF),
  ;; selector & permutation commitments (0x1000..0x1FFF),
  ;; and domain roots / Lagrange / transcript cache (0x2000..0x2FFF).
  (memory $srs_mem 2)

  (global $srs_ready (mut i32) (i32.const 0))

  (func (export "plonk_mm_reset")
    (global.set $srs_ready (i32.const 0))
    (memory.fill $srs_mem (i32.const 0) (i32.const 0) (i32.const 0x3000))
  )

  (func (export "plonk_mm_set_ready") (param $v i32)
    (global.set $srs_ready (local.get $v))
  )

  ;; Copy 72-byte g1_aff_t (x[32], y[32], inf[4..8]) from $mem0 to $srs_mem slot
  ;; region 0 = SRS G1 powers (0x0000), region 1 = selectors/perms (0x1000)
  (func (export "plonk_mm_store_g1") (param $region i32) (param $idx i32) (param $src_ptr i32)
    (local $base i32)
    (local $i i32)
    (local.set $base
      (i32.add
        (select (i32.const 0x1000) (i32.const 0x0000) (local.get $region))
        (i32.mul (local.get $idx) (i32.const 72))
      )
    )
    (local.set $i (i32.const 0))
    (loop $copy_lp
      (i64.store $srs_mem
        (i32.add (local.get $base) (i32.shl (local.get $i) (i32.const 3)))
        (i64.load $mem0 (i32.add (local.get $src_ptr) (i32.shl (local.get $i) (i32.const 3))))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (i32.const 9))
      (@metadata.code.branch_hint "\01")
      (br_if $copy_lp)
    )
  )

  (func (export "plonk_mm_load_g1") (param $region i32) (param $idx i32) (param $dst_ptr i32) (result i32)
    (local $base i32)
    (local $i i32)
    (i32.eqz (global.get $srs_ready))
    (@metadata.code.branch_hint "\00")
    (if (then (return (i32.const -1))))

    (local.set $base
      (i32.add
        (select (i32.const 0x1000) (i32.const 0x0000) (local.get $region))
        (i32.mul (local.get $idx) (i32.const 72))
      )
    )
    (local.set $i (i32.const 0))
    (loop $copy_lp
      (i64.store $mem0
        (i32.add (local.get $dst_ptr) (i32.shl (local.get $i) (i32.const 3)))
        (i64.load $srs_mem (i32.add (local.get $base) (i32.shl (local.get $i) (i32.const 3))))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (i32.const 9))
      (@metadata.code.branch_hint "\01")
      (br_if $copy_lp)
    )
    (i32.const 0)
  )

  ;; Store/load 32-byte Fr scalar in $srs_mem region 2 (0x2000 + slot * 32)
  (func (export "plonk_mm_store_fr") (param $slot i32) (param $src_ptr i32)
    (local $base i32)
    (local $i i32)
    (local.set $base (i32.add (i32.const 0x2000) (i32.shl (local.get $slot) (i32.const 5))))
    (local.set $i (i32.const 0))
    (loop $lp
      (i64.store $srs_mem
        (i32.add (local.get $base) (i32.shl (local.get $i) (i32.const 3)))
        (i64.load $mem0 (i32.add (local.get $src_ptr) (i32.shl (local.get $i) (i32.const 3))))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (i32.const 4))
      (@metadata.code.branch_hint "\01")
      (br_if $lp)
    )
  )

  (func (export "plonk_mm_load_fr") (param $slot i32) (param $dst_ptr i32)
    (local $base i32)
    (local $i i32)
    (local.set $base (i32.add (i32.const 0x2000) (i32.shl (local.get $slot) (i32.const 5))))
    (local.set $i (i32.const 0))
    (loop $lp
      (i64.store $mem0
        (i32.add (local.get $dst_ptr) (i32.shl (local.get $i) (i32.const 3)))
        (i64.load $srs_mem (i32.add (local.get $base) (i32.shl (local.get $i) (i32.const 3))))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (i32.const 4))
      (@metadata.code.branch_hint "\01")
      (br_if $lp)
    )
  )

  ;; Branch-hinted check that challenge zeta does not collide with any root of unity omega^0..omega^15
  (func (export "plonk_mm_check_zeta_disjoint") (param $zeta_ptr i32) (param $n_roots i32) (result i32)
    (local $i i32)
    (local $base i32)
    (local $eq i32)
    (local.set $i (i32.const 0))
    (loop $lp
      (local.set $base (i32.add (i32.const 0x2000) (i32.shl (local.get $i) (i32.const 5))))
      (local.set $eq
        (i32.and
          (i32.and
            (i64.eq (i64.load $srs_mem (local.get $base)) (i64.load $mem0 (local.get $zeta_ptr)))
            (i64.eq (i64.load $srs_mem (i32.add (local.get $base) (i32.const 8))) (i64.load $mem0 (i32.add (local.get $zeta_ptr) (i32.const 8))))
          )
          (i32.and
            (i64.eq (i64.load $srs_mem (i32.add (local.get $base) (i32.const 16))) (i64.load $mem0 (i32.add (local.get $zeta_ptr) (i32.const 16))))
            (i64.eq (i64.load $srs_mem (i32.add (local.get $base) (i32.const 24))) (i64.load $mem0 (i32.add (local.get $zeta_ptr) (i32.const 24))))
          )
        )
      )
      (local.get $eq)
      (@metadata.code.branch_hint "\00")
      (if (then (return (i32.const 0))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (local.get $n_roots))
      (@metadata.code.branch_hint "\01")
      (br_if $lp)
    )
    (i32.const 1)
  )
)
