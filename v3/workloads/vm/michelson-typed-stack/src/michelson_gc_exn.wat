(module
  ;; ==========================================================================
  ;; Tezos Michelson WasmGC Typed-Stack & Exceptions VM Engine
  ;; Features: gc, typed-function-references, exceptions, reference-types
  ;; ==========================================================================
  (rec
    (type $mval (sub (struct (field $kind i32))))
    ;; kind: 1=Int, 2=Mutez, 3=Pair, 4=MapNode, 5=Lambda, 6=OptionNone

    (type $mval_int (sub final $mval (struct
      (field $kind i32)
      (field $val i64)
    )))

    (type $mval_mutez (sub final $mval (struct
      (field $kind i32)
      (field $amt i64)
    )))

    (type $mval_pair (sub final $mval (struct
      (field $kind i32)
      (field $car (ref $mval))
      (field $cdr (ref $mval))
    )))

    (type $mval_map_node (sub final $mval (struct
      (field $kind i32)
      (field $key i64)
      (field $val (ref $mval))
      (field $next (mut (ref null $mval_map_node)))
    )))

    (type $lambda_fn (func (param (ref $mval)) (param (ref null $mval)) (result (ref $mval))))

    (type $mval_lambda (sub final $mval (struct
      (field $kind i32)
      (field $fn (ref $lambda_fn))
      (field $cap (ref null $mval))
    )))

    (type $stack_cell (struct
      (field $head (ref $mval))
      (field $tail (ref null $stack_cell))
    ))

    (type $op_fn (func (param (ref null $stack_cell)) (param i32) (result (ref null $stack_cell))))
  )

  ;; Wasm 3.0 Exception Tags
  (tag $exn_mutez_overflow (param i64 i64))
  (tag $exn_mutez_underflow (param i64 i64))
  (tag $exn_failwith (param i32))

  ;; Max Tezos Mutez = 2^63 - 1
  (global $MAX_MUTEZ i64 (i64.const 0x7fffffffffffffff))

  (global $stack_top (mut (ref null $stack_cell)) (ref.null $stack_cell))
  (global $stat_ops (mut i32) (i32.const 0))
  (global $stat_call_refs (mut i32) (i32.const 0))
  (global $stat_exns (mut i32) (i32.const 0))
  (global $stat_gc_cells (mut i32) (i32.const 0))
  (global $trace_hash (mut i64) (i64.const 0xcbf29ce484222325))

  (elem declare func
    $op_dup $op_swap $op_drop $op_pair $op_unpair $op_car $op_cdr
    $op_add_mutez $op_sub_mutez $op_mul_mutez $op_dip $op_map_update
    $op_map_get $op_exec_lambda $op_failwith
    $lam_fee_calc $lam_bonus_mul $lam_clamp_mutez
  )

  (func $mix64 (param $x i64)
    (local $h i64)
    (local.set $h (i64.mul (i64.xor (global.get $trace_hash) (local.get $x)) (i64.const 0x100000001b3)))
    (global.set $trace_hash (i64.xor (local.get $h) (i64.shr_u (local.get $h) (i64.const 29))))
  )

  (func $push_cell (param $s (ref null $stack_cell)) (param $v (ref $mval)) (result (ref $stack_cell))
    (global.set $stat_gc_cells (i32.add (global.get $stat_gc_cells) (i32.const 1)))
    (struct.new $stack_cell (local.get $v) (local.get $s))
  )

  (func $val_digest (param $v (ref $mval)) (result i64)
    (local $k i32)
    (local $p (ref $mval_pair))
    (local $m (ref null $mval_map_node))
    (local $mn (ref $mval_map_node))
    (local $acc i64)
    (local.set $k (struct.get $mval $kind (local.get $v)))
    (if (i32.eq (local.get $k) (i32.const 1))
      (then (return (struct.get $mval_int $val (ref.cast (ref $mval_int) (local.get $v)))))
    )
    (if (i32.eq (local.get $k) (i32.const 2))
      (then (return (struct.get $mval_mutez $amt (ref.cast (ref $mval_mutez) (local.get $v)))))
    )
    (if (i32.eq (local.get $k) (i32.const 3))
      (then
        (local.set $p (ref.cast (ref $mval_pair) (local.get $v)))
        (return
          (i64.xor
            (i64.mul (call $val_digest (struct.get $mval_pair $car (local.get $p))) (i64.const 0x9e3779b97f4a7c15))
            (call $val_digest (struct.get $mval_pair $cdr (local.get $p)))
          )
        )
      )
    )
    (if (i32.eq (local.get $k) (i32.const 4))
      (then
        (local.set $m (ref.cast (ref $mval_map_node) (local.get $v)))
        (local.set $acc (i64.const 0x517cc1b727220a95))
        (block $done
          (loop $lp
            (local.set $mn (br_on_null $done (local.get $m)))
            (local.set $acc
              (i64.xor
                (i64.mul (local.get $acc) (i64.const 0x100000001b3))
                (i64.add (struct.get $mval_map_node $key (local.get $mn))
                  (call $val_digest (struct.get $mval_map_node $val (local.get $mn))))
              )
            )
            (local.set $m (struct.get $mval_map_node $next (local.get $mn)))
            (br $lp)
          )
        )
        (return (local.get $acc))
      )
    )
    (i64.extend_i32_s (local.get $k))
  )

  ;; Lambdas for $mval_lambda
  (func $lam_fee_calc (type $lambda_fn) (param $arg (ref $mval)) (param $cap (ref null $mval)) (result (ref $mval))
    (local $amt i64)
    (local $bps i64)
    (local.set $amt (struct.get $mval_mutez $amt (ref.cast (ref $mval_mutez) (local.get $arg))))
    (local.set $bps
      (if (result i64) (ref.is_null (local.get $cap))
        (then (i64.const 30))
        (else (struct.get $mval_int $val (ref.cast (ref $mval_int) (ref.as_non_null (local.get $cap)))))
      )
    )
    (struct.new $mval_mutez (i32.const 2) (i64.div_u (i64.mul (local.get $amt) (local.get $bps)) (i64.const 10000)))
  )

  (func $lam_bonus_mul (type $lambda_fn) (param $arg (ref $mval)) (param $cap (ref null $mval)) (result (ref $mval))
    (local $amt i64)
    (local $factor i64)
    (local.set $amt (struct.get $mval_mutez $amt (ref.cast (ref $mval_mutez) (local.get $arg))))
    (local.set $factor
      (if (result i64) (ref.is_null (local.get $cap))
        (then (i64.const 2))
        (else (struct.get $mval_int $val (ref.cast (ref $mval_int) (ref.as_non_null (local.get $cap)))))
      )
    )
    (if (i64.gt_u (local.get $amt) (i64.div_u (global.get $MAX_MUTEZ) (local.get $factor)))
      (then (throw $exn_mutez_overflow (local.get $amt) (local.get $factor)))
    )
    (struct.new $mval_mutez (i32.const 2) (i64.mul (local.get $amt) (local.get $factor)))
  )

  (func $lam_clamp_mutez (type $lambda_fn) (param $arg (ref $mval)) (param $cap (ref null $mval)) (result (ref $mval))
    (local $amt i64)
    (local $lim i64)
    (local.set $amt (struct.get $mval_mutez $amt (ref.cast (ref $mval_mutez) (local.get $arg))))
    (local.set $lim (i64.const 5000000))
    (if (i64.gt_u (local.get $amt) (local.get $lim))
      (then (local.set $amt (local.get $lim)))
    )
    (struct.new $mval_mutez (i32.const 2) (local.get $amt))
  )

  ;; Stack op implementations
  (func $op_dup (type $op_fn) (param $s (ref null $stack_cell)) (param $arg i32) (result (ref null $stack_cell))
    (local $c (ref $stack_cell))
    (local.set $c (ref.as_non_null (local.get $s)))
    (call $push_cell (local.get $c) (struct.get $stack_cell $head (local.get $c)))
  )

  (func $op_swap (type $op_fn) (param $s (ref null $stack_cell)) (param $arg i32) (result (ref null $stack_cell))
    (local $c0 (ref $stack_cell))
    (local $c1 (ref $stack_cell))
    (local.set $c0 (ref.as_non_null (local.get $s)))
    (local.set $c1 (ref.as_non_null (struct.get $stack_cell $tail (local.get $c0))))
    (call $push_cell
      (call $push_cell (struct.get $stack_cell $tail (local.get $c1)) (struct.get $stack_cell $head (local.get $c0)))
      (struct.get $stack_cell $head (local.get $c1))
    )
  )

  (func $op_drop (type $op_fn) (param $s (ref null $stack_cell)) (param $arg i32) (result (ref null $stack_cell))
    (struct.get $stack_cell $tail (ref.as_non_null (local.get $s)))
  )

  (func $op_pair (type $op_fn) (param $s (ref null $stack_cell)) (param $arg i32) (result (ref null $stack_cell))
    (local $c0 (ref $stack_cell))
    (local $c1 (ref $stack_cell))
    (local.set $c0 (ref.as_non_null (local.get $s)))
    (local.set $c1 (ref.as_non_null (struct.get $stack_cell $tail (local.get $c0))))
    (call $push_cell
      (struct.get $stack_cell $tail (local.get $c1))
      (struct.new $mval_pair (i32.const 3) (struct.get $stack_cell $head (local.get $c0)) (struct.get $stack_cell $head (local.get $c1)))
    )
  )

  (func $op_unpair (type $op_fn) (param $s (ref null $stack_cell)) (param $arg i32) (result (ref null $stack_cell))
    (local $c0 (ref $stack_cell))
    (local $p (ref $mval_pair))
    (local.set $c0 (ref.as_non_null (local.get $s)))
    (local.set $p (ref.cast (ref $mval_pair) (struct.get $stack_cell $head (local.get $c0))))
    (call $push_cell
      (call $push_cell (struct.get $stack_cell $tail (local.get $c0)) (struct.get $mval_pair $cdr (local.get $p)))
      (struct.get $mval_pair $car (local.get $p))
    )
  )

  (func $op_car (type $op_fn) (param $s (ref null $stack_cell)) (param $arg i32) (result (ref null $stack_cell))
    (local $c0 (ref $stack_cell))
    (local $p (ref $mval_pair))
    (local.set $c0 (ref.as_non_null (local.get $s)))
    (local.set $p (ref.cast (ref $mval_pair) (struct.get $stack_cell $head (local.get $c0))))
    (call $push_cell (struct.get $stack_cell $tail (local.get $c0)) (struct.get $mval_pair $car (local.get $p)))
  )

  (func $op_cdr (type $op_fn) (param $s (ref null $stack_cell)) (param $arg i32) (result (ref null $stack_cell))
    (local $c0 (ref $stack_cell))
    (local $p (ref $mval_pair))
    (local.set $c0 (ref.as_non_null (local.get $s)))
    (local.set $p (ref.cast (ref $mval_pair) (struct.get $stack_cell $head (local.get $c0))))
    (call $push_cell (struct.get $stack_cell $tail (local.get $c0)) (struct.get $mval_pair $cdr (local.get $p)))
  )

  (func $op_add_mutez (type $op_fn) (param $s (ref null $stack_cell)) (param $arg i32) (result (ref null $stack_cell))
    (local $c0 (ref $stack_cell))
    (local $c1 (ref $stack_cell))
    (local $a i64)
    (local $b i64)
    (local.set $c0 (ref.as_non_null (local.get $s)))
    (local.set $c1 (ref.as_non_null (struct.get $stack_cell $tail (local.get $c0))))
    (local.set $a (struct.get $mval_mutez $amt (ref.cast (ref $mval_mutez) (struct.get $stack_cell $head (local.get $c0)))))
    (local.set $b (struct.get $mval_mutez $amt (ref.cast (ref $mval_mutez) (struct.get $stack_cell $head (local.get $c1)))))
    (if (i64.gt_u (local.get $a) (i64.sub (global.get $MAX_MUTEZ) (local.get $b)))
      (then (throw $exn_mutez_overflow (local.get $a) (local.get $b)))
    )
    (call $push_cell
      (struct.get $stack_cell $tail (local.get $c1))
      (struct.new $mval_mutez (i32.const 2) (i64.add (local.get $a) (local.get $b)))
    )
  )

  (func $op_sub_mutez (type $op_fn) (param $s (ref null $stack_cell)) (param $arg i32) (result (ref null $stack_cell))
    (local $c0 (ref $stack_cell))
    (local $c1 (ref $stack_cell))
    (local $a i64)
    (local $b i64)
    (local.set $c0 (ref.as_non_null (local.get $s)))
    (local.set $c1 (ref.as_non_null (struct.get $stack_cell $tail (local.get $c0))))
    (local.set $a (struct.get $mval_mutez $amt (ref.cast (ref $mval_mutez) (struct.get $stack_cell $head (local.get $c0)))))
    (local.set $b (struct.get $mval_mutez $amt (ref.cast (ref $mval_mutez) (struct.get $stack_cell $head (local.get $c1)))))
    (if (i64.lt_u (local.get $a) (local.get $b))
      (then (throw $exn_mutez_underflow (local.get $a) (local.get $b)))
    )
    (call $push_cell
      (struct.get $stack_cell $tail (local.get $c1))
      (struct.new $mval_mutez (i32.const 2) (i64.sub (local.get $a) (local.get $b)))
    )
  )

  (func $op_mul_mutez (type $op_fn) (param $s (ref null $stack_cell)) (param $arg i32) (result (ref null $stack_cell))
    (local $c0 (ref $stack_cell))
    (local $c1 (ref $stack_cell))
    (local $amt i64)
    (local $nat i64)
    (local.set $c0 (ref.as_non_null (local.get $s)))
    (local.set $c1 (ref.as_non_null (struct.get $stack_cell $tail (local.get $c0))))
    (local.set $amt (struct.get $mval_mutez $amt (ref.cast (ref $mval_mutez) (struct.get $stack_cell $head (local.get $c0)))))
    (local.set $nat (struct.get $mval_int $val (ref.cast (ref $mval_int) (struct.get $stack_cell $head (local.get $c1)))))
    (if (i64.lt_s (local.get $nat) (i64.const 0))
      (then (throw $exn_failwith (i32.const -11)))
    )
    (if (i32.and (i64.ne (local.get $nat) (i64.const 0))
          (i64.gt_u (local.get $amt) (i64.div_u (global.get $MAX_MUTEZ) (local.get $nat))))
      (then (throw $exn_mutez_overflow (local.get $amt) (local.get $nat)))
    )
    (call $push_cell
      (struct.get $stack_cell $tail (local.get $c1))
      (struct.new $mval_mutez (i32.const 2) (i64.mul (local.get $amt) (local.get $nat)))
    )
  )

  ;; DIP: arg encodes inner opcode to execute under top element via call_ref!
  (func $op_dip (type $op_fn) (param $s (ref null $stack_cell)) (param $arg i32) (result (ref null $stack_cell))
    (local $c0 (ref $stack_cell))
    (local $rest (ref null $stack_cell))
    (local.set $c0 (ref.as_non_null (local.get $s)))
    (local.set $rest (struct.get $stack_cell $tail (local.get $c0)))
    (global.set $stat_call_refs (i32.add (global.get $stat_call_refs) (i32.const 1)))
    (local.set $rest (call_ref $op_fn (local.get $rest) (i32.const 0) (call $pick_op (local.get $arg))))
    (call $push_cell (local.get $rest) (struct.get $stack_cell $head (local.get $c0)))
  )

  ;; MAP_UPDATE: stack top = key(int), val(mval), map(map_node) -> new map
  (func $op_map_update (type $op_fn) (param $s (ref null $stack_cell)) (param $arg i32) (result (ref null $stack_cell))
    (local $ck (ref $stack_cell))
    (local $cv (ref $stack_cell))
    (local $cm (ref $stack_cell))
    (local $k i64)
    (local $head_m (ref $mval_map_node))
    (local $cur (ref null $mval_map_node))
    (local $cn (ref $mval_map_node))
    (local.set $ck (ref.as_non_null (local.get $s)))
    (local.set $cv (ref.as_non_null (struct.get $stack_cell $tail (local.get $ck))))
    (local.set $cm (ref.as_non_null (struct.get $stack_cell $tail (local.get $cv))))
    (local.set $k (struct.get $mval_int $val (ref.cast (ref $mval_int) (struct.get $stack_cell $head (local.get $ck)))))
    (local.set $head_m (ref.cast (ref $mval_map_node) (struct.get $stack_cell $head (local.get $cm))))
    ;; Walk and update if key present, else prepend node
    (local.set $cur (local.get $head_m))
    (block $not_found
      (loop $lp
        (local.set $cn (br_on_null $not_found (local.get $cur)))
        (if (i64.eq (struct.get $mval_map_node $key (local.get $cn)) (local.get $k))
          (then
            ;; Immutable prepend copy with updated value
            (return
              (call $push_cell
                (struct.get $stack_cell $tail (local.get $cm))
                (struct.new $mval_map_node (i32.const 4) (local.get $k) (struct.get $stack_cell $head (local.get $cv)) (struct.get $mval_map_node $next (local.get $cn)))
              )
            )
          )
        )
        (local.set $cur (struct.get $mval_map_node $next (local.get $cn)))
        (br $lp)
      )
    )
    (call $push_cell
      (struct.get $stack_cell $tail (local.get $cm))
      (struct.new $mval_map_node (i32.const 4) (local.get $k) (struct.get $stack_cell $head (local.get $cv)) (local.get $head_m))
    )
  )

  ;; MAP_GET: stack top = key(int), map(map_node) -> found value or mutez(0)
  (func $op_map_get (type $op_fn) (param $s (ref null $stack_cell)) (param $arg i32) (result (ref null $stack_cell))
    (local $ck (ref $stack_cell))
    (local $cm (ref $stack_cell))
    (local $k i64)
    (local $cur (ref null $mval_map_node))
    (local $cn (ref $mval_map_node))
    (local.set $ck (ref.as_non_null (local.get $s)))
    (local.set $cm (ref.as_non_null (struct.get $stack_cell $tail (local.get $ck))))
    (local.set $k (struct.get $mval_int $val (ref.cast (ref $mval_int) (struct.get $stack_cell $head (local.get $ck)))))
    (local.set $cur (ref.cast (ref $mval_map_node) (struct.get $stack_cell $head (local.get $cm))))
    (block $not_found
      (loop $lp
        (local.set $cn (br_on_null $not_found (local.get $cur)))
        (if (i64.eq (struct.get $mval_map_node $key (local.get $cn)) (local.get $k))
          (then
            (return (call $push_cell (struct.get $stack_cell $tail (local.get $cm)) (struct.get $mval_map_node $val (local.get $cn))))
          )
        )
        (local.set $cur (struct.get $mval_map_node $next (local.get $cn)))
        (br $lp)
      )
    )
    (call $push_cell (struct.get $stack_cell $tail (local.get $cm)) (struct.new $mval_mutez (i32.const 2) (i64.const 0)))
  )

  ;; EXEC_LAMBDA: stack top = arg, lambda -> call_ref $lambda_fn(arg, cap)
  (func $op_exec_lambda (type $op_fn) (param $s (ref null $stack_cell)) (param $arg i32) (result (ref null $stack_cell))
    (local $ca (ref $stack_cell))
    (local $cl (ref $stack_cell))
    (local $lam (ref $mval_lambda))
    (local $out (ref $mval))
    (local.set $ca (ref.as_non_null (local.get $s)))
    (local.set $cl (ref.as_non_null (struct.get $stack_cell $tail (local.get $ca))))
    (local.set $lam (ref.cast (ref $mval_lambda) (struct.get $stack_cell $head (local.get $cl))))
    (global.set $stat_call_refs (i32.add (global.get $stat_call_refs) (i32.const 1)))
    (local.set $out
      (call_ref $lambda_fn
        (struct.get $stack_cell $head (local.get $ca))
        (struct.get $mval_lambda $cap (local.get $lam))
        (struct.get $mval_lambda $fn (local.get $lam))
      )
    )
    (call $push_cell (struct.get $stack_cell $tail (local.get $cl)) (local.get $out))
  )

  (func $op_failwith (type $op_fn) (param $s (ref null $stack_cell)) (param $arg i32) (result (ref null $stack_cell))
    (throw $exn_failwith (local.get $arg))
  )

  (func $pick_op (param $code i32) (result (ref $op_fn))
    (if (i32.eq (local.get $code) (i32.const 0)) (then (return (ref.func $op_dup))))
    (if (i32.eq (local.get $code) (i32.const 1)) (then (return (ref.func $op_swap))))
    (if (i32.eq (local.get $code) (i32.const 2)) (then (return (ref.func $op_drop))))
    (if (i32.eq (local.get $code) (i32.const 3)) (then (return (ref.func $op_pair))))
    (if (i32.eq (local.get $code) (i32.const 4)) (then (return (ref.func $op_unpair))))
    (if (i32.eq (local.get $code) (i32.const 5)) (then (return (ref.func $op_car))))
    (if (i32.eq (local.get $code) (i32.const 6)) (then (return (ref.func $op_cdr))))
    (if (i32.eq (local.get $code) (i32.const 7)) (then (return (ref.func $op_add_mutez))))
    (if (i32.eq (local.get $code) (i32.const 8)) (then (return (ref.func $op_sub_mutez))))
    (if (i32.eq (local.get $code) (i32.const 9)) (then (return (ref.func $op_mul_mutez))))
    (if (i32.eq (local.get $code) (i32.const 10)) (then (return (ref.func $op_dip))))
    (if (i32.eq (local.get $code) (i32.const 11)) (then (return (ref.func $op_map_update))))
    (if (i32.eq (local.get $code) (i32.const 12)) (then (return (ref.func $op_map_get))))
    (if (i32.eq (local.get $code) (i32.const 13)) (then (return (ref.func $op_exec_lambda))))
    (ref.func $op_failwith)
  )

  (func (export "mich_gc_reset")
    (global.set $stack_top (ref.null $stack_cell))
    (global.set $stat_ops (i32.const 0))
    (global.set $stat_call_refs (i32.const 0))
    (global.set $stat_exns (i32.const 0))
    (global.set $stat_gc_cells (i32.const 0))
    (global.set $trace_hash (i64.const 0xcbf29ce484222325))
  )

  (func (export "mich_push_int") (param $v i64)
    (global.set $stack_top (call $push_cell (global.get $stack_top) (struct.new $mval_int (i32.const 1) (local.get $v))))
  )

  (func (export "mich_push_mutez") (param $amt i64)
    (global.set $stack_top (call $push_cell (global.get $stack_top) (struct.new $mval_mutez (i32.const 2) (local.get $amt))))
  )

  (func (export "mich_push_empty_map")
    (global.set $stack_top
      (call $push_cell (global.get $stack_top)
        (struct.new $mval_map_node (i32.const 4) (i64.const -1) (struct.new $mval_mutez (i32.const 2) (i64.const 0)) (ref.null $mval_map_node))))
  )

  (func (export "mich_push_lambda") (param $lam_id i32) (param $cap_val i64)
    (local $fn (ref $lambda_fn))
    (local $cap (ref $mval_int))
    (local.set $fn (ref.func $lam_clamp_mutez))
    (if (i32.eq (local.get $lam_id) (i32.const 0)) (then (local.set $fn (ref.func $lam_fee_calc))))
    (if (i32.eq (local.get $lam_id) (i32.const 1)) (then (local.set $fn (ref.func $lam_bonus_mul))))
    (local.set $cap (struct.new $mval_int (i32.const 1) (local.get $cap_val)))
    (global.set $stack_top (call $push_cell (global.get $stack_top) (struct.new $mval_lambda (i32.const 5) (local.get $fn) (local.get $cap))))
  )

  ;; Executes stack op via call_ref inside try_table catching Michelson traps!
  ;; Returns 0 on success, -1 on overflow, -2 on underflow, -3 on failwith
  (func (export "mich_exec_op") (param $op_code i32) (param $arg i32) (result i32)
    (local $fn (ref $op_fn))
    (local $next (ref null $stack_cell))
    (local $e0 i64)
    (local $e1 i64)
    (local $f0 i32)
    (local.set $fn (call $pick_op (local.get $op_code)))
    (global.set $stat_ops (i32.add (global.get $stat_ops) (i32.const 1)))

    (block $on_fail (result i32)
      (block $on_under (result i64 i64)
        (block $on_over (result i64 i64)
          (try_table
            (catch $exn_mutez_overflow $on_over)
            (catch $exn_mutez_underflow $on_under)
            (catch $exn_failwith $on_fail)
            (global.set $stat_call_refs (i32.add (global.get $stat_call_refs) (i32.const 1)))
            (local.set $next (call_ref $op_fn (global.get $stack_top) (local.get $arg) (local.get $fn)))
            (global.set $stack_top (local.get $next))
            (if (i32.eqz (ref.is_null (local.get $next)))
              (then (call $mix64 (call $val_digest (struct.get $stack_cell $head (ref.as_non_null (local.get $next))))))
            )
            (return (i32.const 0))
          )
        )
        ;; Caught $exn_mutez_overflow
        (local.set $e1)
        (local.set $e0)
        (global.set $stat_exns (i32.add (global.get $stat_exns) (i32.const 1)))
        (call $mix64 (i64.xor (local.get $e0) (local.get $e1)))
        (return (i32.const -1))
      )
      ;; Caught $exn_mutez_underflow
      (local.set $e1)
      (local.set $e0)
      (global.set $stat_exns (i32.add (global.get $stat_exns) (i32.const 1)))
      (call $mix64 (i64.sub (local.get $e0) (local.get $e1)))
      (return (i32.const -2))
    )
    ;; Caught $exn_failwith
    (local.set $f0)
    (global.set $stat_exns (i32.add (global.get $stat_exns) (i32.const 1)))
    (call $mix64 (i64.extend_i32_s (local.get $f0)))
    (i32.const -3)
  )

  (func (export "mich_peek_digest") (result i64)
    (local $c (ref $stack_cell))
    (block $empty
      (local.set $c (br_on_null $empty (global.get $stack_top)))
      (return (call $val_digest (struct.get $stack_cell $head (local.get $c))))
    )
    (i64.const 0)
  )

  (func (export "mich_get_stat") (param $which i32) (result i64)
    (if (i32.eq (local.get $which) (i32.const 0)) (then (return (i64.extend_i32_s (global.get $stat_ops)))))
    (if (i32.eq (local.get $which) (i32.const 1)) (then (return (i64.extend_i32_s (global.get $stat_call_refs)))))
    (if (i32.eq (local.get $which) (i32.const 2)) (then (return (i64.extend_i32_s (global.get $stat_exns)))))
    (if (i32.eq (local.get $which) (i32.const 3)) (then (return (i64.extend_i32_s (global.get $stat_gc_cells)))))
    (global.get $trace_hash)
  )
)
