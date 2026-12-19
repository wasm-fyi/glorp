(module
  ;; Wasm 3.0 Memory64 + Relaxed-SIMD + Bulk-Memory + Non-Trapping FP-to-Int
  ;; Risk-Class Matrix & Bilateral Margin Ledger Arena for ISDA SIMM v2.6
  (import "main" "memory" (memory $mem0 1))

  ;; 64-bit addressed linear memory (16 pages = 1 MiB)
  ;; Layout:
  ;;   0x00000 .. 0x0FFFF : Vector slots (16 slots x 4096 B = up to 512 f64 per slot)
  ;;   0x10000 .. 0x7FFFF : Matrix slots (14 slots x 32768 B = up to 64x64 f64 per slot)
  ;;   0x80000 .. 0x8FFFF : Bilateral Netting-Set Margin Ledger (up to 1024 entries x 64 B)
  (memory $simm_m64 i64 16)

  (global $VEC_BASE i64 (i64.const 0))
  (global $MAT_BASE i64 (i64.const 65536))
  (global $LEDGER_BASE i64 (i64.const 524288))

  ;; Reset entire 64-bit arena via Wasm bulk-memory memory.fill on memory64
  (func (export "simm_m64_reset")
    (memory.fill $simm_m64 (i64.const 0) (i32.const 0) (i64.const 589824))
  )

  ;; Upload an f64 vector from wasm32 $mem0 into memory64 vector slot `slot`
  (func (export "simm_m64_store_vec") (param $slot i32) (param $src32 i32) (param $len i32)
    (local $dst64 i64)
    (local $i i32)
    (local $off64 i64)
    (local.set $dst64
      (i64.add (global.get $VEC_BASE) (i64.shl (i64.extend_i32_u (local.get $slot)) (i64.const 12))))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $off64 (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 3)))
        (f64.store $simm_m64
          (i64.add (local.get $dst64) (local.get $off64))
          (f64.load $mem0 (i32.add (local.get $src32) (i32.shl (local.get $i) (i32.const 3)))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Upload an n*n row-major f64 correlation matrix from wasm32 $mem0 into memory64 matrix slot
  (func (export "simm_m64_store_mat") (param $slot i32) (param $src32 i32) (param $total_elems i32)
    (local $dst64 i64)
    (local $i i32)
    (local $off64 i64)
    (local.set $dst64
      (i64.add (global.get $MAT_BASE) (i64.shl (i64.extend_i32_u (local.get $slot)) (i64.const 15))))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $total_elems)))
        (local.set $off64 (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 3)))
        (f64.store $simm_m64
          (i64.add (local.get $dst64) (local.get $off64))
          (f64.load $mem0 (i32.add (local.get $src32) (i32.shl (local.get $i) (i32.const 3)))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Compute quadratic form v^T * M * v directly inside 64-bit memory using f64x2.relaxed_madd
  (func (export "simm_m64_quad_form") (param $vec_slot i32) (param $mat_slot i32) (param $n i32) (result f64)
    (local $vbase i64)
    (local $mbase i64)
    (local $i i32)
    (local $j i32)
    (local $n2 i32)
    (local $row_ptr i64)
    (local $vi f64)
    (local $row_acc v128)
    (local $row_sum f64)
    (local $total f64)

    (local.set $vbase
      (i64.add (global.get $VEC_BASE) (i64.shl (i64.extend_i32_u (local.get $vec_slot)) (i64.const 12))))
    (local.set $mbase
      (i64.add (global.get $MAT_BASE) (i64.shl (i64.extend_i32_u (local.get $mat_slot)) (i64.const 15))))
    (local.set $n2 (i32.and (local.get $n) (i32.const -2)))
    (local.set $total (f64.const 0.0))

    (local.set $i (i32.const 0))
    (block $done_i
      (loop $lp_i
        (br_if $done_i (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $vi
          (f64.load $simm_m64
            (i64.add (local.get $vbase) (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 3)))))
        (local.set $row_ptr
          (i64.add (local.get $mbase)
            (i64.shl (i64.extend_i32_u (i32.mul (local.get $i) (local.get $n))) (i64.const 3))))
        (local.set $row_acc (v128.const f64x2 0.0 0.0))

        (local.set $j (i32.const 0))
        (block $done_j2
          (loop $lp_j2
            (br_if $done_j2 (i32.ge_u (local.get $j) (local.get $n2)))
            (local.set $row_acc
              (f64x2.relaxed_madd
                (v128.load $simm_m64
                  (i64.add (local.get $row_ptr) (i64.shl (i64.extend_i32_u (local.get $j)) (i64.const 3))))
                (v128.load $simm_m64
                  (i64.add (local.get $vbase) (i64.shl (i64.extend_i32_u (local.get $j)) (i64.const 3))))
                (local.get $row_acc)))
            (local.set $j (i32.add (local.get $j) (i32.const 2)))
            (br $lp_j2)
          )
        )
        (local.set $row_sum
          (f64.add
            (f64x2.extract_lane 0 (local.get $row_acc))
            (f64x2.extract_lane 1 (local.get $row_acc))))
        (if (i32.lt_u (local.get $j) (local.get $n))
          (then
            (local.set $row_sum
              (f64.add
                (local.get $row_sum)
                (f64.mul
                  (f64.load $simm_m64
                    (i64.add (local.get $row_ptr) (i64.shl (i64.extend_i32_u (local.get $j)) (i64.const 3))))
                  (f64.load $simm_m64
                    (i64.add (local.get $vbase) (i64.shl (i64.extend_i32_u (local.get $j)) (i64.const 3)))))))
          )
        )
        (local.set $total (f64.add (local.get $total) (f64.mul (local.get $vi) (local.get $row_sum))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp_i)
      )
    )
    (local.get $total)
  )

  ;; Record one bilateral netting-set margin breakdown into memory64 ledger (64 bytes/entry)
  (func (export "simm_m64_record_ledger")
    (param $idx i32)
    (param $im_total f64)
    (param $im_ratesfx f64)
    (param $im_credit f64)
    (param $im_eq f64)
    (param $im_cm f64)
    (param $call_amt f64)
    (param $euler_err f64)
    (local $base i64)
    (local.set $base
      (i64.add (global.get $LEDGER_BASE) (i64.shl (i64.extend_i32_u (local.get $idx)) (i64.const 6))))
    (f64.store $simm_m64 (i64.add (local.get $base) (i64.const 0)) (local.get $im_total))
    (f64.store $simm_m64 (i64.add (local.get $base) (i64.const 8)) (local.get $im_ratesfx))
    (f64.store $simm_m64 (i64.add (local.get $base) (i64.const 16)) (local.get $im_credit))
    (f64.store $simm_m64 (i64.add (local.get $base) (i64.const 24)) (local.get $im_eq))
    (f64.store $simm_m64 (i64.add (local.get $base) (i64.const 32)) (local.get $im_cm))
    (f64.store $simm_m64 (i64.add (local.get $base) (i64.const 40)) (local.get $call_amt))
    (f64.store $simm_m64 (i64.add (local.get $base) (i64.const 48)) (local.get $euler_err))
    (f64.store $simm_m64 (i64.add (local.get $base) (i64.const 56))
      (f64.add (local.get $im_ratesfx) (f64.add (local.get $im_credit) (f64.add (local.get $im_eq) (local.get $im_cm)))))
  )

  ;; Quantize ledger entries via saturating f64->i64 truncation (nontrapping-fptoint) & FNV-1a hash
  (func (export "simm_m64_ledger_digest") (param $count i32) (result i64)
    (local $h i64)
    (local $i i32)
    (local $k i32)
    (local $base i64)
    (local $val f64)
    (local $q i64)
    (local.set $h (i64.const 14695981039346656037))
    (local.set $i (i32.const 0))
    (block $done_i
      (loop $lp_i
        (br_if $done_i (i32.ge_u (local.get $i) (local.get $count)))
        (local.set $base
          (i64.add (global.get $LEDGER_BASE) (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 6))))
        (local.set $k (i32.const 0))
        (block $done_k
          (loop $lp_k
            (br_if $done_k (i32.ge_u (local.get $k) (i32.const 8)))
            (local.set $val
              (f64.load $simm_m64
                (i64.add (local.get $base) (i64.shl (i64.extend_i32_u (local.get $k)) (i64.const 3)))))
            ;; Quantize USD to nearest $10 (0.1 scale) using saturating truncation
            (local.set $q (i64.trunc_sat_f64_s (f64.nearest (f64.mul (local.get $val) (f64.const 0.1)))))
            (local.set $h (i64.mul (i64.xor (local.get $h) (local.get $q)) (i64.const 1099511628211)))
            (local.set $k (i32.add (local.get $k) (i32.const 1)))
            (br $lp_k)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp_i)
      )
    )
    (local.get $h)
  )
)
