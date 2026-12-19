(module
  ;; Wasm 3.0 Exception Handling (try_table / throw) route-feasibility verifier
  (import "env" "memory" (memory $m0 1))

  (tag $tag_cap_overflow (param i32))
  (tag $tag_tw_violation (param i32))

  ;; Inner checker that throws on capacity overflow or hard time-window miss
  (func $check_inner (param $load i32) (param $cap i32) (param $arrival f64) (param $due f64) (param $cust i32) (result f64)
    (if (i32.gt_s (local.get $load) (local.get $cap))
      (then (throw $tag_cap_overflow (local.get $cust)))
    )
    (if (f64.gt (local.get $arrival) (f64.add (local.get $due) (f64.const 1e-6)))
      (then (throw $tag_tw_violation (local.get $cust)))
    )
    (f64.sub (local.get $due) (local.get $arrival))
  )

  ;; Exported EH wrapper: returns slack >= 0 if feasible, or -1.0 / -2.0 on caught exception
  (func (export "vrp_eh_check_stop") (param $load i32) (param $cap i32) (param $arrival f64) (param $due f64) (param $cust i32) (result f64)
    (local $code i32)
    (block $on_cap (result i32)
      (block $on_tw (result i32)
        (try_table (result f64)
          (catch $tag_cap_overflow $on_cap)
          (catch $tag_tw_violation $on_tw)
          (return (call $check_inner (local.get $load) (local.get $cap) (local.get $arrival) (local.get $due) (local.get $cust)))
        )
        (return)
      )
      (drop)
      (return (f64.const -2.0))
    )
    (drop)
    (return (f64.const -1.0))
  )
)
