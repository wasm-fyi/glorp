(module
  (import "env" "memory" (memory $m0 1))

  ;; Tail-recursive k-shell energy accumulator using Wasm 3.0 return_call + f64x2.relaxed_madd
  (func $ewald_tail_loop (param $ptr i32) (param $rem i32) (param $acc v128) (result f64)
    (if (i32.le_s (local.get $rem) (i32.const 0))
      (then
        (return (f64.add
          (f64x2.extract_lane 0 (local.get $acc))
          (f64x2.extract_lane 1 (local.get $acc))
        ))
      )
    )
    (if (i32.eq (local.get $rem) (i32.const 1))
      (then
        (return (f64.add
          (f64.add
            (f64x2.extract_lane 0 (local.get $acc))
            (f64x2.extract_lane 1 (local.get $acc))
          )
          (f64.load (local.get $ptr))
        ))
      )
    )
    (return_call $ewald_tail_loop
      (i32.add (local.get $ptr) (i32.const 16))
      (i32.sub (local.get $rem) (i32.const 2))
      (f64x2.relaxed_madd
        (v128.load (local.get $ptr))
        (f64x2.splat (f64.const 1.0))
        (local.get $acc)
      )
    )
  )

  (func (export "ewald_tail_shell_sum") (param $ptr i32) (param $count i32) (param $init f64) (result f64)
    (return_call $ewald_tail_loop
      (local.get $ptr)
      (local.get $count)
      (f64x2.replace_lane 0 (f64x2.splat (f64.const 0.0)) (local.get $init))
    )
  )
)
