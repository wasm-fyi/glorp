(module
  ;; Wasm 3.0 Exception Handling + Nontrapping FP-to-Int guard for BAM MM/ML decoding
  (tag $tag_malformed_mm (param i32))
  (tag $tag_ml_mismatch (param i32 i32))
  (tag $tag_oob_cpg (param i32 i32))

  (func $validate_mm_ml_and_llr
    (param $mm_valid i32)
    (param $mm_count i32)
    (param $ml_count i32)
    (param $cpg_idx i32)
    (param $num_cpg i32)
    (param $llr_scaled f64)
    (result i32)
    (local $q i32)

    (if (i32.eqz (local.get $mm_valid))
      (then (throw $tag_malformed_mm (local.get $mm_count)))
    )
    (if (i32.ne (local.get $mm_count) (local.get $ml_count))
      (then (throw $tag_ml_mismatch (local.get $mm_count) (local.get $ml_count)))
    )
    (if (i32.or
          (i32.lt_s (local.get $cpg_idx) (i32.const 0))
          (i32.ge_s (local.get $cpg_idx) (local.get $num_cpg)))
      (then (throw $tag_oob_cpg (local.get $cpg_idx) (local.get $num_cpg)))
    )

    ;; Nontrapping saturating conversion of scaled LLR
    (local.set $q (i32.trunc_sat_f64_s (local.get $llr_scaled)))
    (local.get $q)
  )

  ;; Returns quantized LLR on success, or negative sentinel (-1000000 - code) on caught exception
  (func (export "mm_ml_validate_guard")
    (param $mm_valid i32)
    (param $mm_count i32)
    (param $ml_count i32)
    (param $cpg_idx i32)
    (param $num_cpg i32)
    (param $llr_scaled f64)
    (result i32)
    (local $a i32)
    (local $b i32)

    (block $on_oob (result i32 i32)
      (block $on_mismatch (result i32 i32)
        (block $on_malformed (result i32)
          (try_table
            (catch $tag_malformed_mm $on_malformed)
            (catch $tag_ml_mismatch $on_mismatch)
            (catch $tag_oob_cpg $on_oob)
            (return
              (call $validate_mm_ml_and_llr
                (local.get $mm_valid) (local.get $mm_count) (local.get $ml_count)
                (local.get $cpg_idx) (local.get $num_cpg) (local.get $llr_scaled)
              )
            )
          )
        )
        (local.set $a)
        (return (i32.sub (i32.const -1000000) (i32.and (local.get $a) (i32.const 1023))))
      )
      (local.set $b)
      (local.set $a)
      (return (i32.sub (i32.const -2000000) (i32.and (i32.xor (local.get $a) (local.get $b)) (i32.const 1023))))
    )
    (local.set $b)
    (local.set $a)
    (i32.sub (i32.const -3000000) (i32.and (i32.add (local.get $a) (local.get $b)) (i32.const 1023)))
  )
)
