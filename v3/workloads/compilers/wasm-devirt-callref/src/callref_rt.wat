(module
  (import "main" "memory" (memory $mem0 1))

  (type $binop_fn (func (param i32) (param i32) (result i32)))
  (type $step_fn (func (param i32) (param i32) (param (ref $binop_fn)) (result i32)))

  (table $binop_tbl 4 (ref null $binop_fn))

  (func $op_add (type $binop_fn) (param $a i32) (param $b i32) (result i32)
    (i32.add (local.get $a) (local.get $b))
  )

  (func $op_sub_mix (type $binop_fn) (param $a i32) (param $b i32) (result i32)
    (i32.xor (i32.mul (local.get $a) (i32.const 3)) (local.get $b))
  )

  (func $op_rot (type $binop_fn) (param $a i32) (param $b i32) (result i32)
    (i32.add (i32.rotl (local.get $a) (i32.and (local.get $b) (i32.const 15))) (i32.const 7))
  )

  (func $op_poly (type $binop_fn) (param $a i32) (param $b i32) (result i32)
    (i32.xor (i32.add (local.get $a) (i32.const 19)) (i32.mul (local.get $b) (i32.const 5)))
  )

  (elem (table $binop_tbl) (i32.const 0) (ref $binop_fn)
    (ref.func $op_add)
    (ref.func $op_sub_mix)
    (ref.func $op_rot)
    (ref.func $op_poly)
  )

  ;; Tail-recursive evaluator using direct return_call (devirtualized) vs return_call_ref (polymorphic)
  (func $eval_direct_add (param $n i32) (param $acc i32) (result i32)
    (if (i32.le_s (local.get $n) (i32.const 0))
      (then (return (local.get $acc)))
    )
    (return_call $eval_direct_add
      (i32.sub (local.get $n) (i32.const 1))
      (call $op_add (local.get $acc) (local.get $n))
    )
  )

  (func $eval_callref_tail (type $step_fn) (param $n i32) (param $acc i32) (param $fn (ref $binop_fn)) (result i32)
    (local $next i32)
    (if (i32.le_s (local.get $n) (i32.const 0))
      (then (return (local.get $acc)))
    )
    (local.set $next (call_ref $binop_fn (local.get $acc) (local.get $n) (local.get $fn)))
    (return_call_ref $step_fn
      (i32.sub (local.get $n) (i32.const 1))
      (local.get $next)
      (local.get $fn)
      (ref.func $eval_callref_tail)
    )
  )

  ;; Execute call sites described in memory: each site (8 bytes): i32 kind (0=direct_devirt, 1=call_ref), i32 arg
  (func (export "exec_devirt_sites") (param $ptr i32) (param $count i32) (result i32)
    (local $i i32)
    (local $p i32)
    (local $kind i32)
    (local $arg i32)
    (local $acc i32)
    (local $fn (ref $binop_fn))
    (local.set $acc (i32.const 0x13579bdf))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $count)))
        (local.set $p (i32.add (local.get $ptr) (i32.shl (local.get $i) (i32.const 3))))
        (local.set $kind (i32.load $mem0 (local.get $p)))
        (local.set $arg (i32.load $mem0 (i32.add (local.get $p) (i32.const 4))))
        (if (i32.eq (local.get $kind) (i32.const 0))
          (then
            (local.set $acc (i32.xor (local.get $acc) (call $eval_direct_add (i32.and (local.get $arg) (i32.const 15)) (local.get $acc))))
          )
          (else
            (local.set $fn (ref.as_non_null (table.get $binop_tbl (i32.and (local.get $arg) (i32.const 3)))))
            (local.set $acc (i32.xor (local.get $acc) (call_ref $step_fn (i32.and (local.get $arg) (i32.const 15)) (local.get $acc) (local.get $fn) (ref.func $eval_callref_tail))))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $acc)
  )
)
