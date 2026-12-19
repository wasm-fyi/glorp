(module
  (import "main" "memory" (memory $m0 1))

  ;; WasmGC closure environments and typed function reference recursion group
  (rec
    (type $env_base (sub (struct (field $tag i32))))
    (type $env_1 (sub final $env_base (struct (field $tag i32) (field $v0 (mut i32)))))
    (type $env_2 (sub final $env_base (struct (field $tag i32) (field $v0 (mut i32)) (field $v1 (mut i32)))))
    (type $env_3 (sub final $env_base (struct (field $tag i32) (field $v0 (mut i32)) (field $v1 (mut i32)) (field $v2 (mut i32)))))

    (type $clos_fn (func (param (ref null $env_base)) (param i32) (result i32)))
    (type $closure (struct (field $code (ref $clos_fn)) (field $env (ref null $env_base))))
  )

  ;; Typed function reference table for lowered lambda bodies
  (table $fn_table 6 (ref null $clos_fn))

  ;; Lowered WasmGC lambda 0: adder closure capturing x -> (x + arg)
  (func $lam_add (type $clos_fn) (param $env (ref null $env_base)) (param $arg i32) (result i32)
    (local $e1 (ref $env_1))
    (block $not_e1
      (block $is_e1 (result (ref $env_1))
        (drop (br_on_cast $is_e1 (ref $env_base) (ref $env_1) (ref.as_non_null (local.get $env))))
        (br $not_e1)
      )
      (local.set $e1)
      (return (i32.add (struct.get $env_1 $v0 (local.get $e1)) (local.get $arg)))
    )
    (local.get $arg)
  )

  ;; Lowered WasmGC lambda 1: affine closure (a * arg + b)
  (func $lam_affine (type $clos_fn) (param $env (ref null $env_base)) (param $arg i32) (result i32)
    (local $e2 (ref $env_2))
    (block $not_e2
      (block $is_e2 (result (ref $env_2))
        (drop (br_on_cast $is_e2 (ref $env_base) (ref $env_2) (ref.as_non_null (local.get $env))))
        (br $not_e2)
      )
      (local.set $e2)
      (return
        (i32.add
          (i32.mul (struct.get $env_2 $v0 (local.get $e2)) (local.get $arg))
          (struct.get $env_2 $v1 (local.get $e2))
        )
      )
    )
    (local.get $arg)
  )

  ;; Lowered WasmGC lambda 2: tail-recursive accumulator via return_call_ref
  (func $lam_tail_sum (type $clos_fn) (param $env (ref null $env_base)) (param $n i32) (result i32)
    (local $e2 (ref $env_2))
    (local $acc i32)
    (local $step i32)
    (local $self (ref $clos_fn))
    (block $not_e2
      (block $is_e2 (result (ref $env_2))
        (drop (br_on_cast $is_e2 (ref $env_base) (ref $env_2) (ref.as_non_null (local.get $env))))
        (br $not_e2)
      )
      (local.set $e2)
      (local.set $acc (struct.get $env_2 $v0 (local.get $e2)))
      (local.set $step (struct.get $env_2 $v1 (local.get $e2)))
      (if (i32.le_s (local.get $n) (i32.const 0))
        (then (return (local.get $acc)))
      )
      (struct.set $env_2 $v0 (local.get $e2) (i32.add (local.get $acc) (i32.mul (local.get $n) (local.get $step))))
      (local.set $self (ref.as_non_null (table.get $fn_table (i32.const 2))))
      (return_call_ref $clos_fn (local.get $e2) (i32.sub (local.get $n) (i32.const 1)) (local.get $self))
    )
    (local.get $n)
  )

  ;; Lowered WasmGC lambda 3: 3-capture polynomial closure (c0*x*x + c1*x + c2)
  (func $lam_poly (type $clos_fn) (param $env (ref null $env_base)) (param $x i32) (result i32)
    (local $e3 (ref $env_3))
    (local $c0 i32)
    (local $c1 i32)
    (local $c2 i32)
    (block $not_e3
      (block $is_e3 (result (ref $env_3))
        (drop (br_on_cast $is_e3 (ref $env_base) (ref $env_3) (ref.as_non_null (local.get $env))))
        (br $not_e3)
      )
      (local.set $e3)
      (local.set $c0 (struct.get $env_3 $v0 (local.get $e3)))
      (local.set $c1 (struct.get $env_3 $v1 (local.get $e3)))
      (local.set $c2 (struct.get $env_3 $v2 (local.get $e3)))
      (return
        (i32.add
          (i32.mul (local.get $c0) (i32.mul (local.get $x) (local.get $x)))
          (i32.add (i32.mul (local.get $c1) (local.get $x)) (local.get $c2))
        )
      )
    )
    (local.get $x)
  )

  ;; Compose two WasmGC closures: f(g(x)) using call_ref and return_call_ref
  (func $compose_invoke (param $f (ref $closure)) (param $g (ref $closure)) (param $x i32) (result i32)
    (local $gx i32)
    (local.set $gx
      (call_ref $clos_fn
        (struct.get $closure $env (local.get $g))
        (local.get $x)
        (struct.get $closure $code (local.get $g))
      )
    )
    (return_call_ref $clos_fn
      (struct.get $closure $env (local.get $f))
      (local.get $gx)
      (struct.get $closure $code (local.get $f))
    )
  )

  (elem (table $fn_table) (i32.const 0) (ref $clos_fn)
    (ref.func $lam_add)
    (ref.func $lam_affine)
    (ref.func $lam_tail_sum)
    (ref.func $lam_poly)
  )

  (func (export "exec_closure_suite")
    (param $fns_ptr i32) (param $n_fns i32) (param $ops_ptr i32) (param $n_ops i32) (param $seed i32)
    (result i64)
    (local $i i32)
    (local $acc i64)
    (local $fn_ptr i32)
    (local $slot i32)
    (local $n_free i32)
    (local $c_add (ref $closure))
    (local $c_aff (ref $closure))
    (local $c_poly (ref $closure))
    (local $c_tail (ref $closure))
    (local $v i32)

    (local.set $acc (i64.extend_i32_u (local.get $seed)))
    (loop $L
      (if (i32.lt_u (local.get $i) (local.get $n_fns))
        (then
          ;; FlatClosedFn is 32 bytes
          (local.set $fn_ptr (i32.add (local.get $fns_ptr) (i32.shl (local.get $i) (i32.const 5))))
          (local.set $n_free (i32.load (i32.add (local.get $fn_ptr) (i32.const 8))))
          (local.set $slot (i32.load (i32.add (local.get $fn_ptr) (i32.const 20))))

          (local.set $c_add
            (struct.new $closure
              (ref.as_non_null (table.get $fn_table (i32.const 0)))
              (struct.new $env_1 (i32.const 1) (i32.add (local.get $n_free) (i32.mul (local.get $i) (i32.const 7))))
            )
          )
          (local.set $c_aff
            (struct.new $closure
              (ref.as_non_null (table.get $fn_table (i32.const 1)))
              (struct.new $env_2 (i32.const 2) (i32.add (local.get $slot) (i32.const 3)) (i32.const 19))
            )
          )
          (local.set $c_poly
            (struct.new $closure
              (ref.as_non_null (table.get $fn_table (i32.const 3)))
              (struct.new $env_3 (i32.const 3) (i32.const 2) (i32.add (local.get $i) (i32.const 5)) (i32.const 11))
            )
          )
          (local.set $c_tail
            (struct.new $closure
              (ref.as_non_null (table.get $fn_table (i32.const 2)))
              (struct.new $env_2 (i32.const 2) (i32.const 0) (i32.add (local.get $i) (i32.const 1)))
            )
          )

          (local.set $v (call $compose_invoke (local.get $c_aff) (local.get $c_add) (i32.add (local.get $i) (i32.const 4))))
          (local.set $v (i32.xor (local.get $v) (call $compose_invoke (local.get $c_poly) (local.get $c_tail) (i32.const 8))))
          (local.set $acc
            (i64.mul
              (i64.xor (local.get $acc) (i64.extend_i32_u (local.get $v)))
              (i64.const 1099511628211)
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
