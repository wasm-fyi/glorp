(module
  (import "main" "memory" (memory $m0 1))

  ;; Typed function reference for CPS continuation & tail-call dispatch
  ;; (state, step, acc) -> i32
  (type $cont_fn (func (param i32 i32 i32) (result i32)))

  (table $cont_tbl 4 (ref null $cont_fn))

  (func $k_halt (type $cont_fn) (param $st i32) (param $step i32) (param $acc i32) (result i32)
    (i32.xor (local.get $acc) (i32.mul (local.get $st) (i32.const 0x9e3779b1)))
  )

  (func $k_even (type $cont_fn) (param $st i32) (param $step i32) (param $acc i32) (result i32)
    (if (i32.le_s (local.get $step) (i32.const 0))
      (then
        (return_call_ref $cont_fn
          (local.get $st) (i32.const 0) (local.get $acc)
          (ref.as_non_null (table.get $cont_tbl (i32.const 0)))
        )
      )
    )
    (return_call_ref $cont_fn
      (i32.add (local.get $st) (i32.const 3))
      (i32.sub (local.get $step) (i32.const 1))
      (i32.add (local.get $acc) (i32.mul (local.get $step) (i32.const 5)))
      (ref.as_non_null (table.get $cont_tbl (i32.const 2)))
    )
  )

  (func $k_odd (type $cont_fn) (param $st i32) (param $step i32) (param $acc i32) (result i32)
    (if (i32.le_s (local.get $step) (i32.const 0))
      (then
        (return_call_ref $cont_fn
          (i32.xor (local.get $st) (i32.const 1)) (i32.const 0) (local.get $acc)
          (ref.as_non_null (table.get $cont_tbl (i32.const 0)))
        )
      )
    )
    (return_call_ref $cont_fn
      (i32.xor (local.get $st) (local.get $step))
      (i32.sub (local.get $step) (i32.const 1))
      (i32.xor (i32.mul (local.get $acc) (i32.const 3)) (local.get $st))
      (ref.as_non_null (table.get $cont_tbl (i32.const 1)))
    )
  )

  (elem (table $cont_tbl) (i32.const 0) (ref $cont_fn)
    (ref.func $k_halt)
    (ref.func $k_even)
    (ref.func $k_odd)
  )

  ;; Runs CPS continuation chains using call_ref + return_call_ref
  (func (export "exec_cps_refs") (param $pairs_ptr i32) (param $count i32) (result i32)
    (local $i i32)
    (local $acc i32)
    (local $p i32)
    (local $st i32)
    (local $steps i32)
    (local $fn (ref $cont_fn))
    (local.set $acc (i32.const 0x811c9dc5))
    (loop $L
      (if (i32.lt_u (local.get $i) (local.get $count))
        (then
          (local.set $p (i32.add (local.get $pairs_ptr) (i32.shl (local.get $i) (i32.const 3))))
          (local.set $st (i32.load (local.get $p)))
          (local.set $steps (i32.load (i32.add (local.get $p) (i32.const 4))))
          (local.set $fn (ref.as_non_null (table.get $cont_tbl (i32.const 1))))
          (local.set $acc
            (i32.mul
              (i32.xor
                (local.get $acc)
                (call_ref $cont_fn (local.get $st) (local.get $steps) (i32.const 17) (local.get $fn))
              )
              (i32.const 0x01000193)
            )
          )
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $L)
        )
      )
    )
    (local.get $acc)
  )
)
