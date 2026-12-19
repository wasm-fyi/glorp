(module
  (import "main" "memory" (memory $mem0 1))
  ;; Auxiliary memory 1: stores ASTC 4x4 partition LUTs and BISE unquantization tables
  ;; Layout:
  ;;   0..1023: BISE weight unquantization LUT (256 * 4 bytes)
  ;;   1024..8191: 4x4 partition assignment LUT (partition_count * seed -> 16 bytes)
  (memory $lut_mem 1)

  (func (export "astc_lut_init")
    (memory.fill $lut_mem (i32.const 0) (i32.const 0) (i32.const 8192))
  )

  (func (export "astc_lut_store_u32") (param $off i32) (param $val i32)
    (i32.store $lut_mem (local.get $off) (local.get $val))
  )

  (func (export "astc_lut_store_u8") (param $off i32) (param $val i32)
    (i32.store8 $lut_mem (local.get $off) (local.get $val))
  )

  ;; Fast branch-hinted bounded-error SSE evaluation over a 4x4 RGBA block (64 bytes in $mem0)
  ;; Compares candidate reconstructed 16 RGBA texels (cand_ptr) against orig_ptr with early-out best_sse.
  ;; Also accumulates partition-masked error using $lut_mem partition mask at mask_off!
  (func (export "astc_eval_block_sse")
    (param $orig_ptr i32) (param $cand_ptr i32) (param $mask_off i32) (param $best_sse i32)
    (result i32)
    (local $i i32)
    (local $sse i32)
    (local $p_orig i32)
    (local $p_cand i32)
    (local $dr i32)
    (local $dg i32)
    (local $db i32)
    (local $da i32)
    (local $w i32)

    (local.set $sse (i32.const 0))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 16)))
        (local.set $p_orig (i32.add (local.get $orig_ptr) (i32.shl (local.get $i) (i32.const 2))))
        (local.set $p_cand (i32.add (local.get $cand_ptr) (i32.shl (local.get $i) (i32.const 2))))
        (local.set $dr (i32.sub (i32.load8_u $mem0 (local.get $p_orig)) (i32.load8_u $mem0 (local.get $p_cand))))
        (local.set $dg (i32.sub (i32.load8_u $mem0 (i32.add (local.get $p_orig) (i32.const 1))) (i32.load8_u $mem0 (i32.add (local.get $p_cand) (i32.const 1)))))
        (local.set $db (i32.sub (i32.load8_u $mem0 (i32.add (local.get $p_orig) (i32.const 2))) (i32.load8_u $mem0 (i32.add (local.get $p_cand) (i32.const 2)))))
        (local.set $da (i32.sub (i32.load8_u $mem0 (i32.add (local.get $p_orig) (i32.const 3))) (i32.load8_u $mem0 (i32.add (local.get $p_cand) (i32.const 3)))))
        ;; Read partition importance weight (1 or 2) from auxiliary $lut_mem
        (local.set $w (i32.add (i32.const 1) (i32.and (i32.load8_u $lut_mem (i32.add (local.get $mask_off) (local.get $i))) (i32.const 1))))
        (local.set $sse
          (i32.add
            (local.get $sse)
            (i32.mul
              (local.get $w)
              (i32.add
                (i32.add (i32.mul (local.get $dr) (local.get $dr)) (i32.mul (local.get $dg) (local.get $dg)))
                (i32.add (i32.mul (local.get $db) (local.get $db)) (i32.mul (local.get $da) (local.get $da)))
              )
            )
          )
        )
        ;; Most candidates do not abort on pixel 0..3 -> early-out branch hinted unlikely (0)
        (@metadata.code.branch_hint "\00")
        (if (i32.gt_u (local.get $sse) (local.get $best_sse))
          (then (return (local.get $sse)))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $sse)
  )
)
