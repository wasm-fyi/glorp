(module
  (import "env" "memory" (memory $mem0 1))

  ;; Wasm 3.0 extended-const sentinel stride
  (global $STRIDE_F64 i32 (i32.mul (i32.const 1) (i32.const 8)))

  ;; Tail-recursive Fenwick tree binary-lifting search:
  ;; Finds smallest 1-based index idx in [1..n] whose prefix sum >= target.
  ;; Returns (idx_zero_based, remaining_residual) via Wasm multi-value.
  (func $bit_descend_tail
    (param $bit_ptr i32) (param $n i32) (param $mask i32)
    (param $idx i32) (param $target f64)
    (result i32 f64)
    (local $cand i32)
    (local $val f64)
    (local $next_idx i32)
    (local $next_target f64)

    (if (i32.eqz (local.get $mask))
      (then
        (return (local.get $idx) (local.get $target))
      )
    )

    (local.set $cand (i32.add (local.get $idx) (local.get $mask)))
    (local.set $next_idx (local.get $idx))
    (local.set $next_target (local.get $target))

    (if (i32.le_s (local.get $cand) (local.get $n))
      (then
        (local.set $val
          (f64.load (i32.add (local.get $bit_ptr) (i32.mul (local.get $cand) (global.get $STRIDE_F64))))
        )
        (if (f64.lt (local.get $val) (local.get $target))
          (then
            (local.set $next_idx (local.get $cand))
            (local.set $next_target (f64.sub (local.get $target) (local.get $val)))
          )
        )
      )
    )

    (return_call $bit_descend_tail
      (local.get $bit_ptr)
      (local.get $n)
      (i32.shr_u (local.get $mask) (i32.const 1))
      (local.get $next_idx)
      (local.get $next_target)
    )
  )

  (func (export "fenwick_select_tail")
    (param $bit_ptr i32) (param $n i32) (param $top_mask i32) (param $target f64)
    (result i32)
    (local $idx i32)
    (local $rem f64)
    (call $bit_descend_tail
      (local.get $bit_ptr)
      (local.get $n)
      (local.get $top_mask)
      (i32.const 0)
      (local.get $target)
    )
    (local.set $rem)
    (local.set $idx)
    ;; Clamp to [0, n - 1]
    (if (i32.ge_s (local.get $idx) (local.get $n))
      (then (return (i32.sub (local.get $n) (i32.const 1))))
    )
    (local.get $idx)
  )
)
