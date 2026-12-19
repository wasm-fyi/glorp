(module
  (import "main" "memory" (memory $m0 1))

  ;; Tail-recursive ISO 11172-3 Layer-III Mask-to-Noise Ratio (MNR) greedy bit allocator.
  ;; Inputs in linear memory at $smr_ptr (22 f32 SMR_dB values) and $bits_ptr (22 i32 allocated bits).
  ;; Each recursive step finds the scalefactor band with lowest MNR (= allocated_SNR - SMR),
  ;; assigns +6 dB (1.0 bit-step * band width cost), and tail-calls itself until bit budget is exhausted.
  (func $alloc_step
    (param $smr_ptr i32)
    (param $bits_ptr i32)
    (param $n_bands i32)
    (param $budget i32)
    (param $iter i32)
    (param $acc i64)
    (result i64)
    (local $b i32)
    (local $best_b i32)
    (local $worst_mnr f32)
    (local $mnr f32)
    (local $smr f32)
    (local $bits i32)
    (local $cost i32)

    (if (i32.le_s (local.get $budget) (i32.const 0))
      (then (return (local.get $acc)))
    )
    (if (i32.ge_s (local.get $iter) (i32.const 96))
      (then (return (local.get $acc)))
    )

    (local.set $best_b (i32.const -1))
    (local.set $worst_mnr (f32.const 1.0e9))
    (local.set $b (i32.const 0))

    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $b) (local.get $n_bands)))
        (local.set $bits (i32.load (i32.add (local.get $bits_ptr) (i32.shl (local.get $b) (i32.const 2)))))
        (if (i32.lt_s (local.get $bits) (i32.const 15))
          (then
            (local.set $smr (f32.load (i32.add (local.get $smr_ptr) (i32.shl (local.get $b) (i32.const 2)))))
            ;; SNR ≈ 6.02 * bits - SMR
            (local.set $mnr (f32.sub (f32.mul (f32.convert_i32_s (local.get $bits)) (f32.const 6.02)) (local.get $smr)))
            (if (f32.lt (local.get $mnr) (local.get $worst_mnr))
              (then
                (local.set $worst_mnr (local.get $mnr))
                (local.set $best_b (local.get $b))
              )
            )
          )
        )
        (local.set $b (i32.add (local.get $b) (i32.const 1)))
        (br $lp)
      )
    )

    (if (i32.lt_s (local.get $best_b) (i32.const 0))
      (then (return (local.get $acc)))
    )

    (local.set $bits (i32.load (i32.add (local.get $bits_ptr) (i32.shl (local.get $best_b) (i32.const 2)))))
    (i32.store
      (i32.add (local.get $bits_ptr) (i32.shl (local.get $best_b) (i32.const 2)))
      (i32.add (local.get $bits) (i32.const 1)))

    ;; Band bit cost scales monotonically with critical band width: 1 + (best_b >> 2)
    (local.set $cost (i32.add (i32.const 1) (i32.shr_s (local.get $best_b) (i32.const 2))))
    (local.set $acc
      (i64.mul
        (i64.xor
          (local.get $acc)
          (i64.extend_i32_u (i32.add (i32.shl (local.get $best_b) (i32.const 8)) (i32.add (local.get $bits) (i32.const 1)))))
        (i64.const 1099511628211)))

    (return_call $alloc_step
      (local.get $smr_ptr)
      (local.get $bits_ptr)
      (local.get $n_bands)
      (i32.sub (local.get $budget) (local.get $cost))
      (i32.add (local.get $iter) (i32.const 1))
      (local.get $acc))
  )

  (func (export "allocate_bits_tailcall")
    (param $smr_ptr i32)
    (param $bits_ptr i32)
    (param $n_bands i32)
    (param $budget i32)
    (result i64)
    (local $i i32)
    (local.set $i (i32.const 0))
    (block $zdone
      (loop $zlp
        (br_if $zdone (i32.ge_s (local.get $i) (local.get $n_bands)))
        (i32.store (i32.add (local.get $bits_ptr) (i32.shl (local.get $i) (i32.const 2))) (i32.const 0))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $zlp)
      )
    )
    (return_call $alloc_step
      (local.get $smr_ptr)
      (local.get $bits_ptr)
      (local.get $n_bands)
      (local.get $budget)
      (i32.const 0)
      (i64.const 14695981039346656037))
  )
)
