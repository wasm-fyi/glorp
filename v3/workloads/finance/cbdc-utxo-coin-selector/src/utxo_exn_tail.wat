(module
  (import "main" "memory" (memory $mem0 1))

  ;; Wasm 3.0 Exception Tags for CBDC/Bitcoin UTXO selection invariants
  (tag $exn_dust_output (param i64))
  (tag $exn_fee_overflow (param i64 i32))
  (tag $exn_insufficient (param i64))

  ;; Tail-recursive UTXO chain accumulator returning multivalue (sum_eff, total_weight)
  (func $eval_utxo_tail
    (param $ptr i32)
    (param $idx i32)
    (param $count i32)
    (param $fee_rate i64)
    (param $acc_val i64)
    (param $acc_wt i32)
    (result i64 i32)
    (local $v i64)
    (local $wt i32)
    (local $fee i64)
    (local $eff i64)

    (if (i32.ge_s (local.get $idx) (local.get $count))
      (then (return (local.get $acc_val) (local.get $acc_wt)))
    )

    ;; Each UtxoRecord in linear memory: { value: i64 (0), weight: i32 (8), pad: i32 (12) } => 16 bytes
    (local.set $v (i64.load (i32.add (local.get $ptr) (i32.mul (local.get $idx) (i32.const 16)))))
    (local.set $wt (i32.load (i32.add (local.get $ptr) (i32.add (i32.mul (local.get $idx) (i32.const 16)) (i32.const 8)))))
    (local.set $fee (i64.mul (local.get $fee_rate) (i64.extend_i32_s (local.get $wt))))
    (local.set $eff (i64.sub (local.get $v) (local.get $fee)))

    ;; Throw if individual UTXO effective value is negative (uneconomical)
    (if (i64.le_s (local.get $eff) (i64.const 0))
      (then (throw $exn_fee_overflow (local.get $eff) (local.get $wt)))
    )

    (return_call $eval_utxo_tail
      (local.get $ptr)
      (i32.add (local.get $idx) (i32.const 1))
      (local.get $count)
      (local.get $fee_rate)
      (i64.add (local.get $acc_val) (local.get $eff))
      (i32.add (local.get $acc_wt) (local.get $wt))
    )
  )

  (func $validate_selection_inner
    (param $ptr i32)
    (param $count i32)
    (param $target i64)
    (param $fee_rate i64)
    (param $dust_limit i64)
    (result i64)
    (local $sum_eff i64)
    (local $total_wt i32)
    (local $change i64)

    (call $eval_utxo_tail
      (local.get $ptr)
      (i32.const 0)
      (local.get $count)
      (local.get $fee_rate)
      (i64.const 0)
      (i32.const 0)
    )
    (local.set $total_wt)
    (local.set $sum_eff)

    (if (i64.lt_s (local.get $sum_eff) (local.get $target))
      (then (throw $exn_insufficient (i64.sub (local.get $target) (local.get $sum_eff))))
    )

    (local.set $change (i64.sub (local.get $sum_eff) (local.get $target)))
    (if (i32.and (i64.gt_s (local.get $change) (i64.const 0)) (i64.lt_s (local.get $change) (local.get $dust_limit)))
      (then (throw $exn_dust_output (local.get $change)))
    )

    ;; Return signed packed digest: (sum_eff ^ ((i64.extend_i32_s total_wt) << 32))
    (i64.xor (local.get $sum_eff) (i64.shl (i64.extend_i32_s (local.get $total_wt)) (i64.const 32)))
  )

  ;; Guarded validator using nested Wasm 3.0 try_table + catch_ref + throw_ref
  ;; Returns >= 0 on valid selection, negative sentinel code on caught exception
  (func (export "utxo_exn_guard")
    (param $ptr i32)
    (param $count i32)
    (param $target i64)
    (param $fee_rate i64)
    (param $dust_limit i64)
    (result i64)
    (local $a0 i64)
    (local $a1 i32)
    (local $ex exnref)

    (block $on_insuff (result i64)
      (block $on_fee (result i64 i32)
        (block $on_dust (result i64)
          (try_table
            (catch $exn_dust_output $on_dust)
            (catch $exn_fee_overflow $on_fee)
            (catch $exn_insufficient $on_insuff)
            ;; Inner rethrow guard testing catch_ref + throw_ref
            (block $rethrow_dust (result i64 exnref)
              (try_table (catch_ref $exn_dust_output $rethrow_dust)
                (return (call $validate_selection_inner
                  (local.get $ptr)
                  (local.get $count)
                  (local.get $target)
                  (local.get $fee_rate)
                  (local.get $dust_limit)
                ))
              )
              (return (i64.const 0))
            )
            (local.set $ex)
            (local.set $a0)
            (throw_ref (local.get $ex))
          )
          (return (i64.const 0))
        )
        ;; Caught dust output: return -1000 - change
        (local.set $a0)
        (return (i64.sub (i64.const -1000) (local.get $a0)))
      )
      ;; Caught fee overflow
      (local.set $a1)
      (local.set $a0)
      (return (i64.sub (i64.const -2000) (i64.extend_i32_s (local.get $a1))))
    )
    ;; Caught insufficient funds
    (local.set $a0)
    (return (i64.sub (i64.const -3000) (local.get $a0)))
  )
)
