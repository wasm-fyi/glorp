(module
  ;; Extended-const Karlin-Altschul search space and scaling constants (Wasm 3.0 extended-const)
  (global $eff_search_space i64
    (i64.mul
      (i64.add (i64.const 18400) (i64.const 4600))
      (i64.add (i64.const 15200) (i64.const 3800))
    )
  )
  (global $bitscore_bias_x100 i32
    (i32.add
      (i32.mul (i32.const 42) (i32.const 100))
      (i32.sub (i32.const 315) (i32.const 15))
    )
  )

  ;; Multi-value Karlin-Altschul HSP threshold evaluator returning (adjusted_score, pass_flag)
  (func $ka_split (param $bits f64) (param $qcov f64) (param $pident f64) (result f64 i32)
    (local $q_bp_pct i32)
    (local $pid_pct i32)
    (local $pass i32)
    (local.set $q_bp_pct (i32.trunc_sat_f64_s (f64.mul (local.get $qcov) (f64.const 1000.0))))
    (local.set $pid_pct (i32.trunc_sat_f64_s (f64.mul (local.get $pident) (f64.const 10.0))))
    (local.set $pass
      (i32.and
        (i32.ge_s (local.get $q_bp_pct) (i32.const 500))
        (i32.ge_s (local.get $pid_pct) (i32.const 300))
      )
    )
    (if (result f64) (local.get $pass)
      (then
        (f64.mul
          (local.get $bits)
          (f64.add (f64.const 0.85) (f64.mul (f64.const 0.15) (local.get $qcov)))
        )
      )
      (else
        (f64.const 0.0)
      )
    )
    (local.get $pass)
  )

  (func (export "ka_eval_hsp") (param $bits f64) (param $qcov f64) (param $pident f64) (result f64)
    (local $adj f64)
    (local $pass i32)
    (call $ka_split (local.get $bits) (local.get $qcov) (local.get $pident))
    (local.set $pass)
    (local.set $adj)
    (if (result f64) (local.get $pass)
      (then (local.get $adj))
      (else (f64.const -1.0))
    )
  )

  ;; Non-trapping float-to-int E-value bucket using extended-const effective search space
  (func (export "ka_evalue_log10_q") (param $bits f64) (result i32)
    (local $space_log2 f64)
    (local $e_log2 f64)
    ;; log2(eff_search_space) ~ 28.71 + subtle bias term from extended-const globals
    (local.set $space_log2
      (f64.add
        (f64.const 28.71)
        (f64.div
          (f64.convert_i64_s (i64.rem_u (global.get $eff_search_space) (i64.const 997)))
          (f64.convert_i32_s (global.get $bitscore_bias_x100))
        )
      )
    )
    (local.set $e_log2 (f64.sub (local.get $space_log2) (local.get $bits)))
    ;; Convert log2(E) to quantized 10 * log10(E) safely via trunc_sat
    (i32.trunc_sat_f64_s (f64.mul (local.get $e_log2) (f64.const 3.010299956639812)))
  )
)
