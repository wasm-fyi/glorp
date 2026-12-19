(module
  (import "main" "memory" (memory $m0 1))

  ;; Typed function reference for 7th-order polynomial value/derivative evaluation
  (type $poly_eval_fn (func (param i32) (param f64) (result f64)))
  (table $eval_tbl 3 (ref null $poly_eval_fn))

  ;; Wasm 3.0 exception tag when a trajectory sample violates a narrow flight corridor
  ;; Carries (sample_val, clamped_val)
  (tag $tag_corridor_breach (param f64 f64))

  ;; Evaluator 0: p(t) = sum_{k=0..7} c_k t^k via Horner's method
  (func $eval_p0 (type $poly_eval_fn) (param $c_ptr i32) (param $t f64) (result f64)
    (local $k i32)
    (local $acc f64)
    (local.set $acc (f64.const 0.0))
    (local.set $k (i32.const 7))
    (loop $L
      (local.set $acc
        (f64.add
          (f64.mul (local.get $acc) (local.get $t))
          (f64.load $m0 (i32.add (local.get $c_ptr) (i32.shl (local.get $k) (i32.const 3))))))
      (local.set $k (i32.sub (local.get $k) (i32.const 1)))
      (br_if $L (i32.ge_s (local.get $k) (i32.const 0)))
    )
    (local.get $acc)
  )

  ;; Evaluator 1: p'(t) velocity
  (func $eval_p1 (type $poly_eval_fn) (param $c_ptr i32) (param $t f64) (result f64)
    (local $k i32)
    (local $acc f64)
    (local $ck f64)
    (local.set $acc (f64.const 0.0))
    (local.set $k (i32.const 7))
    (loop $L
      (local.set $ck (f64.load $m0 (i32.add (local.get $c_ptr) (i32.shl (local.get $k) (i32.const 3)))))
      (local.set $acc
        (f64.add
          (f64.mul (local.get $acc) (local.get $t))
          (f64.mul (f64.convert_i32_s (local.get $k)) (local.get $ck))))
      (local.set $k (i32.sub (local.get $k) (i32.const 1)))
      (br_if $L (i32.ge_s (local.get $k) (i32.const 1)))
    )
    (local.get $acc)
  )

  ;; Evaluator 2: p''(t) acceleration
  (func $eval_p2 (type $poly_eval_fn) (param $c_ptr i32) (param $t f64) (result f64)
    (local $k i32)
    (local $acc f64)
    (local $ck f64)
    (local $fac f64)
    (local.set $acc (f64.const 0.0))
    (local.set $k (i32.const 7))
    (loop $L
      (local.set $ck (f64.load $m0 (i32.add (local.get $c_ptr) (i32.shl (local.get $k) (i32.const 3)))))
      (local.set $fac
        (f64.convert_i32_s (i32.mul (local.get $k) (i32.sub (local.get $k) (i32.const 1)))))
      (local.set $acc
        (f64.add
          (f64.mul (local.get $acc) (local.get $t))
          (f64.mul (local.get $fac) (local.get $ck))))
      (local.set $k (i32.sub (local.get $k) (i32.const 1)))
      (br_if $L (i32.ge_s (local.get $k) (i32.const 2)))
    )
    (local.get $acc)
  )

  (elem $init_eval (table $eval_tbl) (i32.const 0) (ref $poly_eval_fn)
    (ref.func $eval_p0) (ref.func $eval_p1) (ref.func $eval_p2))

  (func (export "minsnap_eval_poly_ref")
    (param $c_ptr i32) (param $t f64) (param $order i32) (result f64)
    (local $fn (ref $poly_eval_fn))
    (if (i32.lt_s (local.get $order) (i32.const 0)) (then (local.set $order (i32.const 0))))
    (if (i32.gt_s (local.get $order) (i32.const 2)) (then (local.set $order (i32.const 2))))
    (local.set $fn (ref.as_non_null (table.get $eval_tbl (local.get $order))))
    (call_ref $poly_eval_fn (local.get $c_ptr) (local.get $t) (local.get $fn))
  )

  (func $check_corridor_inner (param $c_ptr i32) (param $t f64) (param $lo f64) (param $hi f64) (result f64)
    (local $val f64)
    (local $fn (ref $poly_eval_fn))
    (local.set $fn (ref.as_non_null (table.get $eval_tbl (i32.const 0))))
    (local.set $val (call_ref $poly_eval_fn (local.get $c_ptr) (local.get $t) (local.get $fn)))
    (if (f64.lt (local.get $val) (local.get $lo))
      (then (throw $tag_corridor_breach (local.get $val) (local.get $lo)))
    )
    (if (f64.gt (local.get $val) (local.get $hi))
      (then (throw $tag_corridor_breach (local.get $val) (local.get $hi)))
    )
    (local.get $val)
  )

  ;; Evaluates polynomial via typed call_ref and catches corridor violations with try_table.
  ;; Returns 0 if inside corridor, 1 if breached (storing clamped target in *out_val).
  (func (export "minsnap_check_corridor_exn")
    (param $c_ptr i32) (param $t f64) (param $lo f64) (param $hi f64) (param $out_ptr i32)
    (result i32)
    (local $val f64)
    (local $clamped f64)
    (block $on_breach (result f64 f64)
      (try_table (catch $tag_corridor_breach $on_breach)
        (local.set $val
          (call $check_corridor_inner (local.get $c_ptr) (local.get $t) (local.get $lo) (local.get $hi)))
        (f64.store $m0 (local.get $out_ptr) (local.get $val))
        (return (i32.const 0))
      )
    )
    (local.set $clamped)
    (local.set $val)
    (f64.store $m0 (local.get $out_ptr) (local.get $clamped))
    (i32.const 1)
  )
)
