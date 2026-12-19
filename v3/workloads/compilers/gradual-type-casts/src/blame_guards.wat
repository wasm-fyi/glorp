(module
  (import "env" "memory" (memory $mem0 1))

  ;; Extended-const globals (Wasm 3.0)
  (global $BLAME_POS_BASE i32 (i32.add (i32.mul (i32.const 100) (i32.const 10)) (i32.const 1)))
  (global $BLAME_NEG_BASE i32 (i32.add (i32.mul (i32.const 200) (i32.const 10)) (i32.const 2)))
  (global $RULE_STRIDE i32 (i32.add (i32.const 16) (i32.const 8))) ;; 24 bytes per CastRule

  (rec
    (type $gval (sub (struct (field $id i32))))
    (type $g_int (sub final $gval (struct (field $id i32) (field $val i32))))
    (type $g_bool (sub final $gval (struct (field $id i32) (field $val i32))))
    (type $g_pair (sub final $gval (struct (field $id i32) (field $fst (ref $gval)) (field $snd (ref $gval)))))

    ;; Typed function reference for gradual closures
    (type $fn_impl (func (param (ref $gval)) (result (ref $gval))))

    (type $g_fn (sub $gval (struct
      (field $id i32)
      (field $code (ref $fn_impl))
    )))

    ;; Higher-order blame wrapper around a $g_fn
    (type $g_wrapped_fn (sub final $g_fn (struct
      (field $id i32)
      (field $code (ref $fn_impl))
      (field $inner (ref $g_fn))
      (field $dom_rule i32)
      (field $cod_rule i32)
      (field $pos_lbl i32)
      (field $neg_lbl i32)
      (field $rules_ptr i32)
    )))

    (type $gval_arr (array (mut (ref null $gval))))
  )

  (global $CAP i32 (i32.const 2048))
  (global $vals (mut (ref null $gval_arr)) (ref.null $gval_arr))
  (global $count (mut i32) (i32.const 0))
  (global $last_blame (mut i32) (i32.const 0))
  (global $check_cnt (mut i32) (i32.const 0))

  (elem declare func $fn_add10 $fn_neg_bool $fn_bad_dyn_ret $fn_dispatch_wrapped)

  (func (export "gc_blame_reset")
    (global.set $vals (array.new $gval_arr (ref.null $gval) (global.get $CAP)))
    (global.set $count (i32.const 0))
    (global.set $last_blame (i32.const 0))
    (global.set $check_cnt (i32.const 0))
  )

  (func $reg (param $v (ref $gval)) (result i32)
    (local $idx i32)
    (local.set $idx (global.get $count))
    (if (i32.ge_u (local.get $idx) (global.get $CAP)) (then (return (i32.const -1))))
    (array.set $gval_arr (ref.as_non_null (global.get $vals)) (local.get $idx) (local.get $v))
    (global.set $count (i32.add (local.get $idx) (i32.const 1)))
    (local.get $idx)
  )

  (func $get (param $id i32) (result (ref $gval))
    (ref.as_non_null (array.get $gval_arr (ref.as_non_null (global.get $vals)) (local.get $id)))
  )

  (func (export "gc_make_int") (param $v i32) (result i32)
    (call $reg (struct.new $g_int (global.get $count) (local.get $v)))
  )

  (func (export "gc_make_bool") (param $b i32) (result i32)
    (call $reg (struct.new $g_bool (global.get $count) (local.get $b)))
  )

  (func (export "gc_make_pair") (param $fst i32) (param $snd i32) (result i32)
    (call $reg (struct.new $g_pair (global.get $count) (call $get (local.get $fst)) (call $get (local.get $snd))))
  )

  (func $fn_add10 (type $fn_impl) (param $x (ref $gval)) (result (ref $gval))
    (local $gi (ref $g_int))
    (block $not_int (result (ref $gval))
      (local.set $gi (br_on_cast_fail $not_int (ref $gval) (ref $g_int) (local.get $x)))
      (return (struct.new $g_int (i32.const -1) (i32.add (struct.get $g_int $val (local.get $gi)) (i32.const 10))))
    )
    (drop)
    (struct.new $g_int (i32.const -1) (i32.const -999))
  )

  (func $fn_neg_bool (type $fn_impl) (param $x (ref $gval)) (result (ref $gval))
    (local $gb (ref $g_bool))
    (block $not_bool (result (ref $gval))
      (local.set $gb (br_on_cast_fail $not_bool (ref $gval) (ref $g_bool) (local.get $x)))
      (return (struct.new $g_bool (i32.const -1) (i32.eqz (struct.get $g_bool $val (local.get $gb)))))
    )
    (drop)
    (struct.new $g_bool (i32.const -1) (i32.const 0))
  )

  ;; Dynamic function that erroneously returns Bool instead of Int
  (func $fn_bad_dyn_ret (type $fn_impl) (param $x (ref $gval)) (result (ref $gval))
    (drop (local.get $x))
    (struct.new $g_bool (i32.const -1) (i32.const 1))
  )

  (func $fn_dispatch_wrapped (type $fn_impl) (param $arg (ref $gval)) (result (ref $gval))
    (local.get $arg)
  )

  (func (export "gc_make_fn") (param $op i32) (result i32)
    (if (i32.eq (local.get $op) (i32.const 0))
      (then (return (call $reg (struct.new $g_fn (global.get $count) (ref.func $fn_add10)))))
    )
    (if (i32.eq (local.get $op) (i32.const 1))
      (then (return (call $reg (struct.new $g_fn (global.get $count) (ref.func $fn_neg_bool)))))
    )
    (call $reg (struct.new $g_fn (global.get $count) (ref.func $fn_bad_dyn_ret)))
  )

  ;; CastRule layout (24 bytes):
  ;;   +0: u8 src_kind, +1: u8 dst_kind, +2: u8 flip_polarity, +3: u8 pad
  ;;   +4: i32 pos_label, +8: i32 neg_label, +12: i32 dom_rule, +16: i32 cod_rule
  (func $apply_cast_val (param $v (ref $gval)) (param $rules i32) (param $ridx i32) (result (ref $gval))
    (local $rptr i32)
    (local $dst i32)
    (local $pos i32)
    (local $neg i32)
    (local $dom i32)
    (local $cod i32)
    (local $gf (ref $g_fn))
    (local $gp (ref $g_pair))

    (global.set $check_cnt (i32.add (global.get $check_cnt) (i32.const 1)))
    (if (i32.lt_s (local.get $ridx) (i32.const 0)) (then (return (local.get $v))))
    (local.set $rptr (i32.add (local.get $rules) (i32.mul (local.get $ridx) (global.get $RULE_STRIDE))))
    (local.set $dst (i32.load8_u $mem0 (i32.add (local.get $rptr) (i32.const 1))))
    (local.set $pos (i32.load $mem0 (i32.add (local.get $rptr) (i32.const 4))))
    (local.set $neg (i32.load $mem0 (i32.add (local.get $rptr) (i32.const 8))))
    (local.set $dom (i32.load $mem0 (i32.add (local.get $rptr) (i32.const 12))))
    (local.set $cod (i32.load $mem0 (i32.add (local.get $rptr) (i32.const 16))))

    ;; GT_DYN (0): injection into Dyn always succeeds
    (if (i32.eq (local.get $dst) (i32.const 0)) (then (return (local.get $v))))

    ;; GT_INT (1): ref.test / br_on_cast guard
    (if (i32.eq (local.get $dst) (i32.const 1))
      (then
        (if (ref.test (ref $g_int) (local.get $v))
          (then (return (local.get $v)))
        )
        (global.set $last_blame (i32.add (global.get $BLAME_POS_BASE) (local.get $pos)))
        (return (local.get $v))
      )
    )

    ;; GT_BOOL (2): ref.test guard
    (if (i32.eq (local.get $dst) (i32.const 2))
      (then
        (if (ref.test (ref $g_bool) (local.get $v))
          (then (return (local.get $v)))
        )
        (global.set $last_blame (i32.add (global.get $BLAME_POS_BASE) (local.get $pos)))
        (return (local.get $v))
      )
    )

    ;; GT_PAIR (3): recursively cast pair elements
    (if (i32.eq (local.get $dst) (i32.const 3))
      (then
        (block $not_pair
          (block $is_pair (result (ref $g_pair))
            (drop (br_on_cast $is_pair (ref $gval) (ref $g_pair) (local.get $v)))
            (br $not_pair)
          )
          (local.set $gp)
          (return (struct.new $g_pair
            (struct.get $gval $id (local.get $gp))
            (call $apply_cast_val (struct.get $g_pair $fst (local.get $gp)) (local.get $rules) (local.get $dom))
            (call $apply_cast_val (struct.get $g_pair $snd (local.get $gp)) (local.get $rules) (local.get $cod))))
        )
        (global.set $last_blame (i32.add (global.get $BLAME_POS_BASE) (local.get $pos)))
        (return (local.get $v))
      )
    )

    ;; GT_FN (4): wrap function in blame-tracking $g_wrapped_fn guard!
    (block $not_fn
      (block $is_fn (result (ref $g_fn))
        (drop (br_on_cast $is_fn (ref $gval) (ref $g_fn) (local.get $v)))
        (br $not_fn)
      )
      (local.set $gf)
      (return (struct.new $g_wrapped_fn
        (global.get $count)
        (ref.func $fn_dispatch_wrapped)
        (local.get $gf)
        (local.get $dom)
        (local.get $cod)
        (local.get $pos)
        (local.get $neg)
        (local.get $rules)))
    )
    (global.set $last_blame (i32.add (global.get $BLAME_NEG_BASE) (local.get $neg)))
    (local.get $v)
  )

  (func $call_fn_val (param $f (ref $g_fn)) (param $arg (ref $gval)) (result (ref $gval))
    (local $wf (ref $g_wrapped_fn))
    (local $cast_arg (ref $gval))
    (local $raw_res (ref $gval))
    (block $not_wrapped
      (block $is_wrapped (result (ref $g_wrapped_fn))
        (drop (br_on_cast $is_wrapped (ref $g_fn) (ref $g_wrapped_fn) (local.get $f)))
        (br $not_wrapped)
      )
      (local.set $wf)
      ;; Contravariant domain cast before invoking inner typed funcref, covariant codomain cast after!
      (local.set $cast_arg
        (call $apply_cast_val
          (local.get $arg)
          (struct.get $g_wrapped_fn $rules_ptr (local.get $wf))
          (struct.get $g_wrapped_fn $dom_rule (local.get $wf))))
      (local.set $raw_res
        (call $call_fn_val
          (struct.get $g_wrapped_fn $inner (local.get $wf))
          (local.get $cast_arg)))
      (return
        (call $apply_cast_val
          (local.get $raw_res)
          (struct.get $g_wrapped_fn $rules_ptr (local.get $wf))
          (struct.get $g_wrapped_fn $cod_rule (local.get $wf))))
    )
    ;; Unwrapped $g_fn -> direct typed call_ref!
    (call_ref $fn_impl (local.get $arg) (struct.get $g_fn $code (local.get $f)))
  )

  (func (export "gc_apply_cast") (param $val_id i32) (param $rules i32) (param $rule_idx i32) (result i32)
    (call $reg (call $apply_cast_val (call $get (local.get $val_id)) (local.get $rules) (local.get $rule_idx)))
  )

  (func (export "gc_call_wrapped") (param $fn_id i32) (param $arg_id i32) (param $rules i32) (result i32)
    (local $v (ref $gval))
    (local $fn (ref $g_fn))
    (local $gi (ref $g_int))
    (local $gb (ref $g_bool))
    (drop (local.get $rules))
    (local.set $v (call $get (local.get $fn_id)))
    (block $not_fn
      (block $is_fn (result (ref $g_fn))
        (drop (br_on_cast $is_fn (ref $gval) (ref $g_fn) (local.get $v)))
        (br $not_fn)
      )
      (local.set $fn)
      (local.set $v (call $call_fn_val (local.get $fn) (call $get (local.get $arg_id))))
      (block $not_i
        (block $is_i (result (ref $g_int))
          (drop (br_on_cast $is_i (ref $gval) (ref $g_int) (local.get $v)))
          (br $not_i)
        )
        (local.set $gi)
        (return (struct.get $g_int $val (local.get $gi)))
      )
      (block $not_b
        (block $is_b (result (ref $g_bool))
          (drop (br_on_cast $is_b (ref $gval) (ref $g_bool) (local.get $v)))
          (br $not_b)
        )
        (local.set $gb)
        (return (struct.get $g_bool $val (local.get $gb)))
      )
      (return (i32.const 1))
    )
    (i32.const -1)
  )

  (func (export "gc_last_blame_label") (result i32)
    (global.get $last_blame)
  )

  (func (export "gc_cast_checks_count") (result i32)
    (global.get $check_cnt)
  )
)
