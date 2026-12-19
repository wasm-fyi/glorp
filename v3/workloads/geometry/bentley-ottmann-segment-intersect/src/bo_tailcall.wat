(module
  ;; Wasm 3.0 tail-call (`return_call`) mutual recursion helpers for sweep event digesting
  ;; and iterative 64-bit Euclidean GCD reduction
  (func $gcd_tail (param $a i64) (param $b i64) (result i64)
    (if (i64.eqz (local.get $b))
      (then (return (local.get $a)))
    )
    (return_call $gcd_tail (local.get $b) (i64.rem_u (local.get $a) (local.get $b)))
  )

  (func (export "bo_gcd_tail") (param $a i64) (param $b i64) (result i64)
    (if (i64.lt_s (local.get $a) (i64.const 0))
      (then (local.set $a (i64.sub (i64.const 0) (local.get $a))))
    )
    (if (i64.lt_s (local.get $b) (i64.const 0))
      (then (local.set $b (i64.sub (i64.const 0) (local.get $b))))
    )
    (return_call $gcd_tail (local.get $a) (local.get $b))
  )

  (func $chain_mix_a (param $h i64) (param $x i64) (param $steps i32) (result i64)
    (if (i32.le_s (local.get $steps) (i32.const 0))
      (then (return (local.get $h)))
    )
    (return_call $chain_mix_b
      (i64.mul (i64.xor (local.get $h) (local.get $x)) (i64.const 1099511628211))
      (i64.rotl (local.get $x) (i64.const 11))
      (i32.sub (local.get $steps) (i32.const 1)))
  )

  (func $chain_mix_b (param $h i64) (param $x i64) (param $steps i32) (result i64)
    (if (i32.le_s (local.get $steps) (i32.const 0))
      (then (return (local.get $h)))
    )
    (return_call $chain_mix_a
      (i64.xor (local.get $h) (i64.shr_u (local.get $x) (i64.const 7)))
      (i64.add (local.get $x) (i64.const 0x9e3779b97f4a7c15))
      (i32.sub (local.get $steps) (i32.const 1)))
  )

  (func (export "bo_tail_mix") (param $h i64) (param $x i64) (param $steps i32) (result i64)
    (return_call $chain_mix_a (local.get $h) (local.get $x) (local.get $steps))
  )
)
