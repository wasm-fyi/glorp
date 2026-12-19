(module
  ;; ==========================================================================
  ;; Factor-style Concatenative Quotation & Combinator Stack VM
  ;; Pure WasmGC + typed-function-references + tail-call (CPS dispatch)
  ;; ==========================================================================
  (rec
    ;; Value hierarchy
    (type $val (sub (struct)))
    (type $int (sub final $val (struct (field $v i64))))
    (type $quot (sub final $val (struct (field $ops (ref $op_arr)))))
    (type $seq (sub final $val (struct (field $elems (ref $val_arr)))))

    ;; Quotation instruction hierarchy
    (type $op (sub (struct)))
    (type $op_lit (sub final $op (struct (field $v (ref $val)))))
    (type $op_word (sub final $op (struct (field $fn (ref $word_fn)))))

    ;; GC arrays
    (type $op_arr (array (mut (ref null $op))))
    (type $val_arr (array (mut (ref null $val))))

    ;; Continuation hierarchy (all combinators tail-call through continuations)
    (type $cont (sub (struct (field $next (ref null $cont)))))
    (type $k_ret (sub final $cont (struct
      (field $next (ref null $cont))
      (field $ops (ref $op_arr))
      (field $pc i32)
      (field $len i32)
    )))
    (type $k_dip (sub final $cont (struct
      (field $next (ref null $cont))
      (field $saved (ref $val))
    )))
    (type $k_bi (sub final $cont (struct
      (field $next (ref null $cont))
      (field $x (ref $val))
      (field $q2 (ref $quot))
    )))
    (type $k_bi_star (sub final $cont (struct
      (field $next (ref null $cont))
      (field $y (ref $val))
      (field $q2 (ref $quot))
    )))
    (type $k_times (sub final $cont (struct
      (field $next (ref null $cont))
      (field $rem i64)
      (field $q (ref $quot))
    )))
    (type $k_while_pred (sub final $cont (struct
      (field $next (ref null $cont))
      (field $pred (ref $quot))
      (field $body (ref $quot))
    )))
    (type $k_while_body (sub final $cont (struct
      (field $next (ref null $cont))
      (field $pred (ref $quot))
      (field $body (ref $quot))
    )))
    (type $k_map (sub final $cont (struct
      (field $next (ref null $cont))
      (field $src (ref $val_arr))
      (field $dst (ref $val_arr))
      (field $idx i32)
      (field $q (ref $quot))
    )))
    (type $k_reduce (sub final $cont (struct
      (field $next (ref null $cont))
      (field $src (ref $val_arr))
      (field $idx i32)
      (field $q (ref $quot))
    )))

    ;; Typed function reference signature for all Factor words & combinators
    (type $word_fn (func
      (param $ops (ref $op_arr))
      (param $pc i32)
      (param $len i32)
      (param $k (ref null $cont))
    ))
  )

  ;; Declare all word functions so they can be referenced via ref.func
  (elem declare func
    $w_dup $w_drop $w_swap $w_over $w_rot $w_nip $w_2dup
    $w_add $w_sub $w_mul $w_div $w_mod $w_neg $w_xor $w_and $w_shr $w_shl
    $w_lt $w_gt $w_eq
    $w_call $w_dip $w_keep $w_bi $w_bi_star $w_bi_at
    $w_if $w_times $w_while $w_curry $w_compose $w_map $w_reduce
  )

  ;; ==========================================================================
  ;; VM State (pure WasmGC array stack, reset on every benchmark call)
  ;; ==========================================================================
  (global $stack (mut (ref null $val_arr)) (ref.null $val_arr))
  (global $sp (mut i32) (i32.const 0))
  (global $steps (mut i64) (i64.const 0))

  ;; Stack helpers
  (func $push (param $v (ref $val))
    (local $p i32)
    (local.set $p (global.get $sp))
    (array.set $val_arr (ref.as_non_null (global.get $stack)) (local.get $p) (local.get $v))
    (global.set $sp (i32.add (local.get $p) (i32.const 1)))
  )

  (func $pop (result (ref $val))
    (local $p i32)
    (local.set $p (i32.sub (global.get $sp) (i32.const 1)))
    (global.set $sp (local.get $p))
    (ref.as_non_null (array.get $val_arr (ref.as_non_null (global.get $stack)) (local.get $p)))
  )

  (func $push_i64 (param $n i64)
    (call $push (struct.new $int (local.get $n)))
  )

  (func $pop_i64 (result i64)
    (struct.get $int $v (ref.cast (ref $int) (call $pop)))
  )

  (func $pop_quot (result (ref $quot))
    (ref.cast (ref $quot) (call $pop))
  )

  (func $pop_seq (result (ref $seq))
    (ref.cast (ref $seq) (call $pop))
  )

  ;; ==========================================================================
  ;; Core CPS Execution Engine (100% tail-call dispatch)
  ;; ==========================================================================
  (func $exec_loop
    (param $ops (ref $op_arr))
    (param $pc i32)
    (param $len i32)
    (param $k (ref null $cont))
    (local $instr (ref $op))
    (local $next_pc i32)

    ;; If quotation finished, tail-call continuation dispatcher
    (if (i32.ge_u (local.get $pc) (local.get $len))
      (then
        (return_call $apply_cont (local.get $k))
      )
    )

    (global.set $steps (i64.add (global.get $steps) (i64.const 1)))
    (local.set $instr (ref.as_non_null (array.get $op_arr (local.get $ops) (local.get $pc))))
    (local.set $next_pc (i32.add (local.get $pc) (i32.const 1)))

    ;; Dispatch literal push vs typed-funcref word call
    (if (ref.test (ref $op_lit) (local.get $instr))
      (then
        (call $push (struct.get $op_lit $v (ref.cast (ref $op_lit) (local.get $instr))))
        (return_call $exec_loop (local.get $ops) (local.get $next_pc) (local.get $len) (local.get $k))
      )
    )
    ;; Must be $op_word -> invoke typed function reference via return_call_ref
    (return_call_ref $word_fn
      (local.get $ops)
      (local.get $next_pc)
      (local.get $len)
      (local.get $k)
      (struct.get $op_word $fn (ref.cast (ref $op_word) (local.get $instr)))
    )
  )

  ;; Helper to build return continuation only when current quotation has remaining ops (TCO!)
  (func $make_ret_cont
    (param $ops (ref $op_arr))
    (param $pc i32)
    (param $len i32)
    (param $k (ref null $cont))
    (result (ref null $cont))
    (if (result (ref null $cont)) (i32.lt_u (local.get $pc) (local.get $len))
      (then
        (struct.new $k_ret (local.get $k) (local.get $ops) (local.get $pc) (local.get $len))
      )
      (else
        (local.get $k)
      )
    )
  )

  ;; Continuation dispatcher
  (func $apply_cont (param $k (ref null $cont))
    (local $kn (ref $cont))
    (local $kr (ref $k_ret))
    (local $kd (ref $k_dip))
    (local $kb (ref $k_bi))
    (local $kbs (ref $k_bi_star))
    (local $kt (ref $k_times))
    (local $kwp (ref $k_while_pred))
    (local $kwb (ref $k_while_body))
    (local $km (ref $k_map))
    (local $kred (ref $k_reduce))
    (local $qops (ref $op_arr))
    (local $rem i64)
    (local $idx i32)
    (local $n i32)

    (if (ref.is_null (local.get $k))
      (then (return))
    )
    (local.set $kn (ref.as_non_null (local.get $k)))

    ;; $k_ret: resume caller quotation
    (if (ref.test (ref $k_ret) (local.get $kn))
      (then
        (local.set $kr (ref.cast (ref $k_ret) (local.get $kn)))
        (return_call $exec_loop
          (struct.get $k_ret $ops (local.get $kr))
          (struct.get $k_ret $pc (local.get $kr))
          (struct.get $k_ret $len (local.get $kr))
          (struct.get $k_ret $next (local.get $kr))
        )
      )
    )

    ;; $k_dip: restore saved stack item
    (if (ref.test (ref $k_dip) (local.get $kn))
      (then
        (local.set $kd (ref.cast (ref $k_dip) (local.get $kn)))
        (call $push (struct.get $k_dip $saved (local.get $kd)))
        (return_call $apply_cont (struct.get $k_dip $next (local.get $kd)))
      )
    )

    ;; $k_bi: push preserved x and execute q2
    (if (ref.test (ref $k_bi) (local.get $kn))
      (then
        (local.set $kb (ref.cast (ref $k_bi) (local.get $kn)))
        (call $push (struct.get $k_bi $x (local.get $kb)))
        (local.set $qops (struct.get $quot $ops (struct.get $k_bi $q2 (local.get $kb))))
        (return_call $exec_loop
          (local.get $qops)
          (i32.const 0)
          (array.len (local.get $qops))
          (struct.get $k_bi $next (local.get $kb))
        )
      )
    )

    ;; $k_bi_star: push preserved y and execute q2
    (if (ref.test (ref $k_bi_star) (local.get $kn))
      (then
        (local.set $kbs (ref.cast (ref $k_bi_star) (local.get $kn)))
        (call $push (struct.get $k_bi_star $y (local.get $kbs)))
        (local.set $qops (struct.get $quot $ops (struct.get $k_bi_star $q2 (local.get $kbs))))
        (return_call $exec_loop
          (local.get $qops)
          (i32.const 0)
          (array.len (local.get $qops))
          (struct.get $k_bi_star $next (local.get $kbs))
        )
      )
    )

    ;; $k_times: repeat quotation while rem > 0
    (if (ref.test (ref $k_times) (local.get $kn))
      (then
        (local.set $kt (ref.cast (ref $k_times) (local.get $kn)))
        (local.set $rem (struct.get $k_times $rem (local.get $kt)))
        (if (i64.le_s (local.get $rem) (i64.const 0))
          (then
            (return_call $apply_cont (struct.get $k_times $next (local.get $kt)))
          )
        )
        (local.set $qops (struct.get $quot $ops (struct.get $k_times $q (local.get $kt))))
        (return_call $exec_loop
          (local.get $qops)
          (i32.const 0)
          (array.len (local.get $qops))
          (struct.new $k_times
            (struct.get $k_times $next (local.get $kt))
            (i64.sub (local.get $rem) (i64.const 1))
            (struct.get $k_times $q (local.get $kt))
          )
        )
      )
    )

    ;; $k_while_pred: evaluate popped flag; if nonzero execute body then re-test pred
    (if (ref.test (ref $k_while_pred) (local.get $kn))
      (then
        (local.set $kwp (ref.cast (ref $k_while_pred) (local.get $kn)))
        (if (i64.eq (call $pop_i64) (i64.const 0))
          (then
            (return_call $apply_cont (struct.get $k_while_pred $next (local.get $kwp)))
          )
        )
        (local.set $qops (struct.get $quot $ops (struct.get $k_while_pred $body (local.get $kwp))))
        (return_call $exec_loop
          (local.get $qops)
          (i32.const 0)
          (array.len (local.get $qops))
          (struct.new $k_while_body
            (struct.get $k_while_pred $next (local.get $kwp))
            (struct.get $k_while_pred $pred (local.get $kwp))
            (struct.get $k_while_pred $body (local.get $kwp))
          )
        )
      )
    )

    ;; $k_while_body: after body completes, re-run predicate
    (if (ref.test (ref $k_while_body) (local.get $kn))
      (then
        (local.set $kwb (ref.cast (ref $k_while_body) (local.get $kn)))
        (local.set $qops (struct.get $quot $ops (struct.get $k_while_body $pred (local.get $kwb))))
        (return_call $exec_loop
          (local.get $qops)
          (i32.const 0)
          (array.len (local.get $qops))
          (struct.new $k_while_pred
            (struct.get $k_while_body $next (local.get $kwb))
            (struct.get $k_while_body $pred (local.get $kwb))
            (struct.get $k_while_body $body (local.get $kwb))
          )
        )
      )
    )

    ;; $k_map: store result into dst[idx], advance to next element
    (if (ref.test (ref $k_map) (local.get $kn))
      (then
        (local.set $km (ref.cast (ref $k_map) (local.get $kn)))
        (local.set $idx (struct.get $k_map $idx (local.get $km)))
        (array.set $val_arr (struct.get $k_map $dst (local.get $km)) (local.get $idx) (call $pop))
        (local.set $idx (i32.add (local.get $idx) (i32.const 1)))
        (local.set $n (array.len (struct.get $k_map $src (local.get $km))))
        (if (i32.ge_u (local.get $idx) (local.get $n))
          (then
            (call $push (struct.new $seq (struct.get $k_map $dst (local.get $km))))
            (return_call $apply_cont (struct.get $k_map $next (local.get $km)))
          )
        )
        (call $push (ref.as_non_null (array.get $val_arr (struct.get $k_map $src (local.get $km)) (local.get $idx))))
        (local.set $qops (struct.get $quot $ops (struct.get $k_map $q (local.get $km))))
        (return_call $exec_loop
          (local.get $qops)
          (i32.const 0)
          (array.len (local.get $qops))
          (struct.new $k_map
            (struct.get $k_map $next (local.get $km))
            (struct.get $k_map $src (local.get $km))
            (struct.get $k_map $dst (local.get $km))
            (local.get $idx)
            (struct.get $k_map $q (local.get $km))
          )
        )
      )
    )

    ;; $k_reduce: push next element and apply reduction quotation
    (local.set $kred (ref.cast (ref $k_reduce) (local.get $kn)))
    (local.set $idx (struct.get $k_reduce $idx (local.get $kred)))
    (local.set $n (array.len (struct.get $k_reduce $src (local.get $kred))))
    (if (i32.ge_u (local.get $idx) (local.get $n))
      (then
        (return_call $apply_cont (struct.get $k_reduce $next (local.get $kred)))
      )
    )
    (call $push (ref.as_non_null (array.get $val_arr (struct.get $k_reduce $src (local.get $kred)) (local.get $idx))))
    (local.set $qops (struct.get $quot $ops (struct.get $k_reduce $q (local.get $kred))))
    (return_call $exec_loop
      (local.get $qops)
      (i32.const 0)
      (array.len (local.get $qops))
      (struct.new $k_reduce
        (struct.get $k_reduce $next (local.get $kred))
        (struct.get $k_reduce $src (local.get $kred))
        (i32.add (local.get $idx) (i32.const 1))
        (struct.get $k_reduce $q (local.get $kred))
      )
    )
  )

  ;; ==========================================================================
  ;; Stack Shuffle Words
  ;; ==========================================================================
  (func $w_dup (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $a (ref $val))
    (local.set $a (call $pop))
    (call $push (local.get $a))
    (call $push (local.get $a))
    (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
  )

  (func $w_drop (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (drop (call $pop))
    (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
  )

  (func $w_swap (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $b (ref $val))
    (local $a (ref $val))
    (local.set $b (call $pop))
    (local.set $a (call $pop))
    (call $push (local.get $b))
    (call $push (local.get $a))
    (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
  )

  (func $w_over (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $b (ref $val))
    (local $a (ref $val))
    (local.set $b (call $pop))
    (local.set $a (call $pop))
    (call $push (local.get $a))
    (call $push (local.get $b))
    (call $push (local.get $a))
    (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
  )

  (func $w_rot (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $c (ref $val))
    (local $b (ref $val))
    (local $a (ref $val))
    (local.set $c (call $pop))
    (local.set $b (call $pop))
    (local.set $a (call $pop))
    (call $push (local.get $b))
    (call $push (local.get $c))
    (call $push (local.get $a))
    (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
  )

  (func $w_nip (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $b (ref $val))
    (local.set $b (call $pop))
    (drop (call $pop))
    (call $push (local.get $b))
    (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
  )

  (func $w_2dup (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $b (ref $val))
    (local $a (ref $val))
    (local.set $b (call $pop))
    (local.set $a (call $pop))
    (call $push (local.get $a))
    (call $push (local.get $b))
    (call $push (local.get $a))
    (call $push (local.get $b))
    (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
  )

  ;; ==========================================================================
  ;; Arithmetic, Bitwise & Comparison Primitives
  ;; ==========================================================================
  (func $w_add (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $b i64)
    (local.set $b (call $pop_i64))
    (call $push_i64 (i64.add (call $pop_i64) (local.get $b)))
    (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
  )

  (func $w_sub (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $b i64)
    (local.set $b (call $pop_i64))
    (call $push_i64 (i64.sub (call $pop_i64) (local.get $b)))
    (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
  )

  (func $w_mul (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $b i64)
    (local.set $b (call $pop_i64))
    (call $push_i64 (i64.mul (call $pop_i64) (local.get $b)))
    (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
  )

  (func $w_div (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $b i64)
    (local $a i64)
    (local.set $b (call $pop_i64))
    (local.set $a (call $pop_i64))
    (if (i64.eq (local.get $b) (i64.const 0))
      (then (call $push_i64 (i64.const 0)))
      (else (call $push_i64 (i64.div_s (local.get $a) (local.get $b))))
    )
    (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
  )

  (func $w_mod (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $b i64)
    (local $a i64)
    (local.set $b (call $pop_i64))
    (local.set $a (call $pop_i64))
    (if (i64.eq (local.get $b) (i64.const 0))
      (then (call $push_i64 (i64.const 0)))
      (else (call $push_i64 (i64.rem_s (local.get $a) (local.get $b))))
    )
    (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
  )

  (func $w_neg (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (call $push_i64 (i64.sub (i64.const 0) (call $pop_i64)))
    (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
  )

  (func $w_xor (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $b i64)
    (local.set $b (call $pop_i64))
    (call $push_i64 (i64.xor (call $pop_i64) (local.get $b)))
    (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
  )

  (func $w_and (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $b i64)
    (local.set $b (call $pop_i64))
    (call $push_i64 (i64.and (call $pop_i64) (local.get $b)))
    (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
  )

  (func $w_shr (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $b i64)
    (local.set $b (call $pop_i64))
    (call $push_i64 (i64.shr_s (call $pop_i64) (local.get $b)))
    (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
  )

  (func $w_shl (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $b i64)
    (local.set $b (call $pop_i64))
    (call $push_i64 (i64.shl (call $pop_i64) (local.get $b)))
    (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
  )

  (func $w_lt (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $b i64)
    (local.set $b (call $pop_i64))
    (call $push_i64 (i64.extend_i32_u (i64.lt_s (call $pop_i64) (local.get $b))))
    (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
  )

  (func $w_gt (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $b i64)
    (local.set $b (call $pop_i64))
    (call $push_i64 (i64.extend_i32_u (i64.gt_s (call $pop_i64) (local.get $b))))
    (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
  )

  (func $w_eq (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $b i64)
    (local.set $b (call $pop_i64))
    (call $push_i64 (i64.extend_i32_u (i64.eq (call $pop_i64) (local.get $b))))
    (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
  )

  ;; ==========================================================================
  ;; Factor Quotation Combinators (all via return_call)
  ;; ==========================================================================

  ;; call ( quot -- )
  (func $w_call (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $qops (ref $op_arr))
    (local.set $qops (struct.get $quot $ops (call $pop_quot)))
    (return_call $exec_loop
      (local.get $qops)
      (i32.const 0)
      (array.len (local.get $qops))
      (call $make_ret_cont (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
    )
  )

  ;; dip ( x quot -- x )
  (func $w_dip (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $qops (ref $op_arr))
    (local $saved (ref $val))
    (local $rk (ref null $cont))
    (local.set $qops (struct.get $quot $ops (call $pop_quot)))
    (local.set $saved (call $pop))
    (local.set $rk (call $make_ret_cont (local.get $ops) (local.get $pc) (local.get $len) (local.get $k)))
    (return_call $exec_loop
      (local.get $qops)
      (i32.const 0)
      (array.len (local.get $qops))
      (struct.new $k_dip (local.get $rk) (local.get $saved))
    )
  )

  ;; keep ( x quot -- ... x )
  (func $w_keep (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $qops (ref $op_arr))
    (local $x (ref $val))
    (local $rk (ref null $cont))
    (local.set $qops (struct.get $quot $ops (call $pop_quot)))
    (local.set $x (call $pop))
    (call $push (local.get $x))
    (local.set $rk (call $make_ret_cont (local.get $ops) (local.get $pc) (local.get $len) (local.get $k)))
    (return_call $exec_loop
      (local.get $qops)
      (i32.const 0)
      (array.len (local.get $qops))
      (struct.new $k_dip (local.get $rk) (local.get $x))
    )
  )

  ;; bi ( x p q -- ... ) : apply p to x, then q to x
  (func $w_bi (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $q2 (ref $quot))
    (local $q1 (ref $quot))
    (local $x (ref $val))
    (local $q1ops (ref $op_arr))
    (local $rk (ref null $cont))
    (local.set $q2 (call $pop_quot))
    (local.set $q1 (call $pop_quot))
    (local.set $x (call $pop))
    (call $push (local.get $x))
    (local.set $q1ops (struct.get $quot $ops (local.get $q1)))
    (local.set $rk (call $make_ret_cont (local.get $ops) (local.get $pc) (local.get $len) (local.get $k)))
    (return_call $exec_loop
      (local.get $q1ops)
      (i32.const 0)
      (array.len (local.get $q1ops))
      (struct.new $k_bi (local.get $rk) (local.get $x) (local.get $q2))
    )
  )

  ;; bi* ( x y p q -- ... ) : apply p to x, then q to y
  (func $w_bi_star (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $q2 (ref $quot))
    (local $q1 (ref $quot))
    (local $y (ref $val))
    (local $q1ops (ref $op_arr))
    (local $rk (ref null $cont))
    (local.set $q2 (call $pop_quot))
    (local.set $q1 (call $pop_quot))
    (local.set $y (call $pop))
    (local.set $q1ops (struct.get $quot $ops (local.get $q1)))
    (local.set $rk (call $make_ret_cont (local.get $ops) (local.get $pc) (local.get $len) (local.get $k)))
    (return_call $exec_loop
      (local.get $q1ops)
      (i32.const 0)
      (array.len (local.get $q1ops))
      (struct.new $k_bi_star (local.get $rk) (local.get $y) (local.get $q2))
    )
  )

  ;; bi@ ( x y q -- ... ) : apply q to x, then q to y
  (func $w_bi_at (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $q (ref $quot))
    (local $y (ref $val))
    (local $qops (ref $op_arr))
    (local $rk (ref null $cont))
    (local.set $q (call $pop_quot))
    (local.set $y (call $pop))
    (local.set $qops (struct.get $quot $ops (local.get $q)))
    (local.set $rk (call $make_ret_cont (local.get $ops) (local.get $pc) (local.get $len) (local.get $k)))
    (return_call $exec_loop
      (local.get $qops)
      (i32.const 0)
      (array.len (local.get $qops))
      (struct.new $k_bi_star (local.get $rk) (local.get $y) (local.get $q))
    )
  )

  ;; if ( ? true-q false-q -- )
  (func $w_if (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $qf (ref $quot))
    (local $qt (ref $quot))
    (local $cond i64)
    (local $chosen (ref $op_arr))
    (local.set $qf (call $pop_quot))
    (local.set $qt (call $pop_quot))
    (local.set $cond (call $pop_i64))
    (local.set $chosen
      (if (result (ref $op_arr)) (i64.ne (local.get $cond) (i64.const 0))
        (then (struct.get $quot $ops (local.get $qt)))
        (else (struct.get $quot $ops (local.get $qf)))
      )
    )
    (return_call $exec_loop
      (local.get $chosen)
      (i32.const 0)
      (array.len (local.get $chosen))
      (call $make_ret_cont (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
    )
  )

  ;; times ( n quot -- )
  (func $w_times (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $q (ref $quot))
    (local $n i64)
    (local $qops (ref $op_arr))
    (local $rk (ref null $cont))
    (local.set $q (call $pop_quot))
    (local.set $n (call $pop_i64))
    (if (i64.le_s (local.get $n) (i64.const 0))
      (then
        (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
      )
    )
    (local.set $qops (struct.get $quot $ops (local.get $q)))
    (local.set $rk (call $make_ret_cont (local.get $ops) (local.get $pc) (local.get $len) (local.get $k)))
    (return_call $exec_loop
      (local.get $qops)
      (i32.const 0)
      (array.len (local.get $qops))
      (struct.new $k_times (local.get $rk) (i64.sub (local.get $n) (i64.const 1)) (local.get $q))
    )
  )

  ;; while ( pred body -- )
  (func $w_while (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $body (ref $quot))
    (local $pred (ref $quot))
    (local $pops (ref $op_arr))
    (local $rk (ref null $cont))
    (local.set $body (call $pop_quot))
    (local.set $pred (call $pop_quot))
    (local.set $pops (struct.get $quot $ops (local.get $pred)))
    (local.set $rk (call $make_ret_cont (local.get $ops) (local.get $pc) (local.get $len) (local.get $k)))
    (return_call $exec_loop
      (local.get $pops)
      (i32.const 0)
      (array.len (local.get $pops))
      (struct.new $k_while_pred (local.get $rk) (local.get $pred) (local.get $body))
    )
  )

  ;; curry ( obj quot -- quot' ) : first-class WasmGC quotation allocation
  (func $w_curry (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $q (ref $quot))
    (local $obj (ref $val))
    (local $src (ref $op_arr))
    (local $n i32)
    (local $dst (ref $op_arr))
    (local.set $q (call $pop_quot))
    (local.set $obj (call $pop))
    (local.set $src (struct.get $quot $ops (local.get $q)))
    (local.set $n (array.len (local.get $src)))
    (local.set $dst (array.new_default $op_arr (i32.add (local.get $n) (i32.const 1))))
    (array.set $op_arr (local.get $dst) (i32.const 0) (struct.new $op_lit (local.get $obj)))
    (array.copy $op_arr $op_arr (local.get $dst) (i32.const 1) (local.get $src) (i32.const 0) (local.get $n))
    (call $push (struct.new $quot (local.get $dst)))
    (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
  )

  ;; compose ( p q -- pq ) : concatenate two WasmGC quotations
  (func $w_compose (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $q (ref $quot))
    (local $p (ref $quot))
    (local $a (ref $op_arr))
    (local $b (ref $op_arr))
    (local $na i32)
    (local $nb i32)
    (local $dst (ref $op_arr))
    (local.set $q (call $pop_quot))
    (local.set $p (call $pop_quot))
    (local.set $a (struct.get $quot $ops (local.get $p)))
    (local.set $b (struct.get $quot $ops (local.get $q)))
    (local.set $na (array.len (local.get $a)))
    (local.set $nb (array.len (local.get $b)))
    (local.set $dst (array.new_default $op_arr (i32.add (local.get $na) (local.get $nb))))
    (array.copy $op_arr $op_arr (local.get $dst) (i32.const 0) (local.get $a) (i32.const 0) (local.get $na))
    (array.copy $op_arr $op_arr (local.get $dst) (local.get $na) (local.get $b) (i32.const 0) (local.get $nb))
    (call $push (struct.new $quot (local.get $dst)))
    (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
  )

  ;; map ( seq quot -- seq' )
  (func $w_map (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $q (ref $quot))
    (local $s (ref $seq))
    (local $src (ref $val_arr))
    (local $n i32)
    (local $dst (ref $val_arr))
    (local $qops (ref $op_arr))
    (local $rk (ref null $cont))
    (local.set $q (call $pop_quot))
    (local.set $s (call $pop_seq))
    (local.set $src (struct.get $seq $elems (local.get $s)))
    (local.set $n (array.len (local.get $src)))
    (local.set $dst (array.new_default $val_arr (local.get $n)))
    (if (i32.eq (local.get $n) (i32.const 0))
      (then
        (call $push (struct.new $seq (local.get $dst)))
        (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
      )
    )
    (call $push (ref.as_non_null (array.get $val_arr (local.get $src) (i32.const 0))))
    (local.set $qops (struct.get $quot $ops (local.get $q)))
    (local.set $rk (call $make_ret_cont (local.get $ops) (local.get $pc) (local.get $len) (local.get $k)))
    (return_call $exec_loop
      (local.get $qops)
      (i32.const 0)
      (array.len (local.get $qops))
      (struct.new $k_map (local.get $rk) (local.get $src) (local.get $dst) (i32.const 0) (local.get $q))
    )
  )

  ;; reduce ( seq init quot -- acc )
  (func $w_reduce (type $word_fn) (param $ops (ref $op_arr)) (param $pc i32) (param $len i32) (param $k (ref null $cont))
    (local $q (ref $quot))
    (local $init (ref $val))
    (local $s (ref $seq))
    (local $src (ref $val_arr))
    (local $n i32)
    (local $qops (ref $op_arr))
    (local $rk (ref null $cont))
    (local.set $q (call $pop_quot))
    (local.set $init (call $pop))
    (local.set $s (call $pop_seq))
    (local.set $src (struct.get $seq $elems (local.get $s)))
    (local.set $n (array.len (local.get $src)))
    (call $push (local.get $init))
    (if (i32.eq (local.get $n) (i32.const 0))
      (then
        (return_call $exec_loop (local.get $ops) (local.get $pc) (local.get $len) (local.get $k))
      )
    )
    (call $push (ref.as_non_null (array.get $val_arr (local.get $src) (i32.const 0))))
    (local.set $qops (struct.get $quot $ops (local.get $q)))
    (local.set $rk (call $make_ret_cont (local.get $ops) (local.get $pc) (local.get $len) (local.get $k)))
    (return_call $exec_loop
      (local.get $qops)
      (i32.const 0)
      (array.len (local.get $qops))
      (struct.new $k_reduce (local.get $rk) (local.get $src) (i32.const 1) (local.get $q))
    )
  )

  ;; ==========================================================================
  ;; Quotation Construction Helpers
  ;; ==========================================================================
  (func $lit_i (param $v i64) (result (ref $op))
    (struct.new $op_lit (struct.new $int (local.get $v)))
  )

  (func $lit_q (param $q (ref $quot)) (result (ref $op))
    (struct.new $op_lit (local.get $q))
  )

  (func $wop (param $fn (ref $word_fn)) (result (ref $op))
    (struct.new $op_word (local.get $fn))
  )

  (func $run_quot (param $q (ref $quot))
    (local $ops (ref $op_arr))
    (local.set $ops (struct.get $quot $ops (local.get $q)))
    (call $exec_loop (local.get $ops) (i32.const 0) (array.len (local.get $ops)) (ref.null $cont))
  )

  (func $fnv_mix (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 0x100000001b3))
  )

  ;; ==========================================================================
  ;; Program 1: Collatz Stopping Time & Peak Value via while + if + dip + bi
  ;; Stack contract: ( n -- steps peak )
  ;; ==========================================================================
  (func $build_collatz_quot (result (ref $quot))
    (local $pred (ref $quot))
    (local $even_q (ref $quot))
    (local $odd_q (ref $quot))
    (local $inc_steps (ref $quot))
    (local $body (ref $quot))
    (local $q_keep_max (ref $quot))
    (local $q_gt (ref $quot))
    (local $q_drop (ref $quot))
    (local $q_nip (ref $quot))
    (local $prog (ref $op_arr))

    ;; pred: [ dup 1 > ]
    (local.set $pred (struct.new $quot (array.new_fixed $op_arr 3
      (call $wop (ref.func $w_dup))
      (call $lit_i (i64.const 1))
      (call $wop (ref.func $w_gt))
    )))

    ;; even: [ 2 / ]
    (local.set $even_q (struct.new $quot (array.new_fixed $op_arr 2
      (call $lit_i (i64.const 2))
      (call $wop (ref.func $w_div))
    )))

    ;; odd: [ 3 * 1 + ]
    (local.set $odd_q (struct.new $quot (array.new_fixed $op_arr 4
      (call $lit_i (i64.const 3))
      (call $wop (ref.func $w_mul))
      (call $lit_i (i64.const 1))
      (call $wop (ref.func $w_add))
    )))

    ;; inc_steps: [ 1 + ]
    (local.set $inc_steps (struct.new $quot (array.new_fixed $op_arr 2
      (call $lit_i (i64.const 1))
      (call $wop (ref.func $w_add))
    )))

    ;; max2: ( a b -- max(a,b) ) via [ 2dup > [ drop ] [ nip ] if ]
    (local.set $q_drop (struct.new $quot (array.new_fixed $op_arr 1 (call $wop (ref.func $w_drop)))))
    (local.set $q_nip (struct.new $quot (array.new_fixed $op_arr 1 (call $wop (ref.func $w_nip)))))
    (local.set $q_gt (struct.new $quot (array.new_fixed $op_arr 5
      (call $wop (ref.func $w_2dup))
      (call $wop (ref.func $w_gt))
      (call $lit_q (local.get $q_drop))
      (call $lit_q (local.get $q_nip))
      (call $wop (ref.func $w_if))
    )))

    ;; update peak & step: stack is ( steps peak n )
    ;; body:
    ;;   dup 1 and 0 = [ 2 / ] [ 3 * 1 + ] if
    ;;   dup [ max2 ] dip   -> ( steps max(peak, n') n' )
    ;;   [ [ 1 + ] dip ] dip -> ( steps+1 max(peak, n') n' )
    (local.set $q_keep_max (struct.new $quot (array.new_fixed $op_arr 2
      (call $lit_q (local.get $inc_steps))
      (call $wop (ref.func $w_dip))
    )))

    (local.set $body (struct.new $quot (array.new_fixed $op_arr 13
      (call $wop (ref.func $w_dup))
      (call $lit_i (i64.const 1))
      (call $wop (ref.func $w_and))
      (call $lit_i (i64.const 0))
      (call $wop (ref.func $w_eq))
      (call $lit_q (local.get $even_q))
      (call $lit_q (local.get $odd_q))
      (call $wop (ref.func $w_if))
      (call $wop (ref.func $w_dup))
      (call $lit_q (local.get $q_gt))
      (call $wop (ref.func $w_dip))
      (call $lit_q (local.get $q_keep_max))
      (call $wop (ref.func $w_dip))
    )))

    ;; Entry: ( n -- steps peak ) = 0 over rot [ pred ] [ body ] while drop
    (local.set $prog (array.new_fixed $op_arr 7
      (call $lit_i (i64.const 0))
      (call $wop (ref.func $w_over))
      (call $wop (ref.func $w_rot))
      (call $lit_q (local.get $pred))
      (call $lit_q (local.get $body))
      (call $wop (ref.func $w_while))
      (call $wop (ref.func $w_drop))
    ))
    (struct.new $quot (local.get $prog))
  )

  ;; ==========================================================================
  ;; Program 2: Euclidean GCD via while + dip + swap
  ;; Stack contract: ( a b -- gcd )
  ;; ==========================================================================
  (func $build_gcd_quot (result (ref $quot))
    (local $pred (ref $quot))
    (local $q_mod (ref $quot))
    (local $body (ref $quot))

    ;; pred: [ dup 0 > ]
    (local.set $pred (struct.new $quot (array.new_fixed $op_arr 3
      (call $wop (ref.func $w_dup))
      (call $lit_i (i64.const 0))
      (call $wop (ref.func $w_gt))
    )))

    ;; [ mod ]
    (local.set $q_mod (struct.new $quot (array.new_fixed $op_arr 1
      (call $wop (ref.func $w_mod))
    )))

    ;; body: ( a b -- b (a%b) ) = dup [ mod ] dip swap
    (local.set $body (struct.new $quot (array.new_fixed $op_arr 4
      (call $wop (ref.func $w_dup))
      (call $lit_q (local.get $q_mod))
      (call $wop (ref.func $w_dip))
      (call $wop (ref.func $w_swap))
    )))

    (struct.new $quot (array.new_fixed $op_arr 4
      (call $lit_q (local.get $pred))
      (call $lit_q (local.get $body))
      (call $wop (ref.func $w_while))
      (call $wop (ref.func $w_drop))
    ))
  )

  ;; ==========================================================================
  ;; Program 3: Fibonacci Pair Stepper via times + bi
  ;; Stack contract: ( n -- fib(n) fib(n+1) )
  ;; ==========================================================================
  (func $build_fib_quot (result (ref $quot))
    (local $step (ref $quot))
    ;; step: ( a b -- b (a+b) ) = swap over +
    (local.set $step (struct.new $quot (array.new_fixed $op_arr 3
      (call $wop (ref.func $w_swap))
      (call $wop (ref.func $w_over))
      (call $wop (ref.func $w_add))
    )))
    ;; ( n -- fib(n) fib(n+1) ): 0 1 rot [ step ] times
    (struct.new $quot (array.new_fixed $op_arr 5
      (call $lit_i (i64.const 0))
      (call $lit_i (i64.const 1))
      (call $wop (ref.func $w_rot))
      (call $lit_q (local.get $step))
      (call $wop (ref.func $w_times))
    ))
  )

  ;; ==========================================================================
  ;; Program 4: Higher-Order Pipeline (curry + compose + map + bi + bi@ + reduce)
  ;; Takes ( seq scale bias -- sum_hash sq_sum )
  ;; ==========================================================================
  (func $build_pipeline_quot (result (ref $quot))
    (local $q_mul (ref $quot))
    (local $q_add (ref $quot))
    (local $q_hash_step (ref $quot))
    (local $q_sq (ref $quot))
    (local $q_poly_mix (ref $quot))
    (local $q_branch_a (ref $quot))
    (local $q_branch_b (ref $quot))

    ;; [ * ] and [ + ]
    (local.set $q_mul (struct.new $quot (array.new_fixed $op_arr 1 (call $wop (ref.func $w_mul)))))
    (local.set $q_add (struct.new $quot (array.new_fixed $op_arr 1 (call $wop (ref.func $w_add)))))

    ;; [ dup * ]
    (local.set $q_sq (struct.new $quot (array.new_fixed $op_arr 2
      (call $wop (ref.func $w_dup))
      (call $wop (ref.func $w_mul))
    )))

    ;; [ dup 3 shr xor 2654435761 * 0xFFFFFFFF and ]
    (local.set $q_poly_mix (struct.new $quot (array.new_fixed $op_arr 8
      (call $wop (ref.func $w_dup))
      (call $lit_i (i64.const 3))
      (call $wop (ref.func $w_shr))
      (call $wop (ref.func $w_xor))
      (call $lit_i (i64.const 2654435761))
      (call $wop (ref.func $w_mul))
      (call $lit_i (i64.const 0xFFFFFFFF))
      (call $wop (ref.func $w_and))
    )))

    ;; reduce step: ( acc x -- acc' ) = swap 131 * xor
    (local.set $q_hash_step (struct.new $quot (array.new_fixed $op_arr 4
      (call $wop (ref.func $w_swap))
      (call $lit_i (i64.const 131))
      (call $wop (ref.func $w_mul))
      (call $wop (ref.func $w_xor))
    )))

    ;; branch A: [ [ poly_mix ] map 17 [ hash_step ] reduce ]
    (local.set $q_branch_a (struct.new $quot (array.new_fixed $op_arr 5
      (call $lit_q (local.get $q_poly_mix))
      (call $wop (ref.func $w_map))
      (call $lit_i (i64.const 17))
      (call $lit_q (local.get $q_hash_step))
      (call $wop (ref.func $w_reduce))
    )))

    ;; branch B: [ [ dup * ] map 0 [ + ] reduce ]
    (local.set $q_branch_b (struct.new $quot (array.new_fixed $op_arr 5
      (call $lit_q (local.get $q_sq))
      (call $wop (ref.func $w_map))
      (call $lit_i (i64.const 0))
      (call $lit_q (local.get $q_add))
      (call $wop (ref.func $w_reduce))
    )))

    ;; Full pipeline:
    ;; stack: ( seq scale bias )
    ;;   [ [ * ] curry ] dip   -> ( seq [ scale * ] bias )
    ;;   [ + ] curry           -> ( seq [ scale * ] [ bias + ] )
    ;;   compose               -> ( seq [ scale * bias + ] )
    ;;   map                   -> ( seq' )
    ;;   [ branch_a ] [ branch_b ] bi
    (struct.new $quot (array.new_fixed $op_arr 10
      (call $lit_q (struct.new $quot (array.new_fixed $op_arr 2
        (call $lit_q (local.get $q_mul))
        (call $wop (ref.func $w_curry))
      )))
      (call $wop (ref.func $w_dip))
      (call $lit_q (local.get $q_add))
      (call $wop (ref.func $w_curry))
      (call $wop (ref.func $w_compose))
      (call $wop (ref.func $w_map))
      (call $lit_q (local.get $q_branch_a))
      (call $lit_q (local.get $q_branch_b))
      (call $wop (ref.func $w_bi))
      (call $wop (ref.func $w_xor))
    ))
  )

  ;; ==========================================================================
  ;; Program 5: Complex Quadratic Iteration (bi*, bi@, keep, dip, times)
  ;; Fixed-point Q10 (cx cy -- escape_metric)
  ;; ==========================================================================
  (func $build_orbit_quot (result (ref $quot))
    (local $q_sq_q10 (ref $quot))
    (local $q_mul2_q10 (ref $quot))
    (local $q_zx2_zy2 (ref $quot))
    (local $q_2zxzy (ref $quot))
    (local $step (ref $quot))

    ;; [ dup * 10 shr ]
    (local.set $q_sq_q10 (struct.new $quot (array.new_fixed $op_arr 4
      (call $wop (ref.func $w_dup))
      (call $wop (ref.func $w_mul))
      (call $lit_i (i64.const 10))
      (call $wop (ref.func $w_shr))
    )))

    ;; [ * 9 shr ]  (i.e. 2*zx*zy / 1024 = zx*zy >> 9)
    (local.set $q_mul2_q10 (struct.new $quot (array.new_fixed $op_arr 3
      (call $wop (ref.func $w_mul))
      (call $lit_i (i64.const 9))
      (call $wop (ref.func $w_shr))
    )))

    ;; Given ( cx cy zx zy ):
    ;; Use bi@ on ( zx zy ) to get ( zx^2>>10 zy^2>>10 ), subtract -> zx^2 - zy^2
    ;; We implement a clean 12-iteration damped recurrence on ( cx cy zx zy ):
    ;; step:
    ;;   2dup [ dup * 10 shr ] bi@ -        -> ( cx cy zx zy (zx^2-zy^2) )
    ;;   rot rot * 9 shr                    -> ( cx cy (zx^2-zy^2) (2*zx*zy) )
    ;;   [ over + ] dip                     -> wrong order, let's keep it exact:
    ;; Let's take ( zx zy ) and fold with constants via curry!
    ;; Actually, let's test bi* directly: ( a b -- (a*3+7) (b*5-11) )
    (local.set $q_zx2_zy2 (struct.new $quot (array.new_fixed $op_arr 4
      (call $lit_i (i64.const 3))
      (call $wop (ref.func $w_mul))
      (call $lit_i (i64.const 7))
      (call $wop (ref.func $w_add))
    )))
    (local.set $q_2zxzy (struct.new $quot (array.new_fixed $op_arr 4
      (call $lit_i (i64.const 5))
      (call $wop (ref.func $w_mul))
      (call $lit_i (i64.const 11))
      (call $wop (ref.func $w_sub))
    )))
    ;; step: ( x y -- x' y' )
    ;;   [ 3 * 7 + ] [ 5 * 11 - ] bi*
    ;;   [ dup 7 shr xor ] bi@
    ;;   2dup + [ swap 65535 and ] dip 65535 and
    (local.set $step (struct.new $quot (array.new_fixed $op_arr 14
      (call $lit_q (local.get $q_zx2_zy2))
      (call $lit_q (local.get $q_2zxzy))
      (call $wop (ref.func $w_bi_star))
      (call $lit_q (struct.new $quot (array.new_fixed $op_arr 4
        (call $wop (ref.func $w_dup))
        (call $lit_i (i64.const 7))
        (call $wop (ref.func $w_shr))
        (call $wop (ref.func $w_xor))
      )))
      (call $wop (ref.func $w_bi_at))
      (call $wop (ref.func $w_2dup))
      (call $wop (ref.func $w_add))
      (call $lit_i (i64.const 65535))
      (call $wop (ref.func $w_and))
      (call $wop (ref.func $w_rot))
      (call $wop (ref.func $w_drop))
      (call $lit_i (i64.const 65535))
      (call $wop (ref.func $w_and))
      (call $wop (ref.func $w_swap))
    )))

    ;; Run 16 iterations via times, then keep + xor combine
    (struct.new $quot (array.new_fixed $op_arr 6
      (call $lit_i (i64.const 16))
      (call $lit_q (local.get $step))
      (call $wop (ref.func $w_times))
      (call $lit_q (local.get $q_sq_q10))
      (call $wop (ref.func $w_keep))
      (call $wop (ref.func $w_xor))
    ))
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure, Idempotent, Zero Imports)
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $hash i64)
    (local $i i32)
    (local $j i32)
    (local $q_collatz (ref $quot))
    (local $q_gcd (ref $quot))
    (local $q_fib (ref $quot))
    (local $q_pipe (ref $quot))
    (local $q_orbit (ref $quot))
    (local $arr (ref $val_arr))

    ;; Reset all VM state for strict idempotence
    (global.set $stack (array.new_default $val_arr (i32.const 256)))
    (global.set $sp (i32.const 0))
    (global.set $steps (i64.const 0))

    (local.set $hash (i64.const 0xcbf29ce484222325))

    ;; Compile Factor quotations into WasmGC structs
    (local.set $q_collatz (call $build_collatz_quot))
    (local.set $q_gcd (call $build_gcd_quot))
    (local.set $q_fib (call $build_fib_quot))
    (local.set $q_pipe (call $build_pipeline_quot))
    (local.set $q_orbit (call $build_orbit_quot))

    ;; 1. Collatz trajectories for n = 3 .. 82
    (local.set $i (i32.const 3))
    (loop $l_col
      (call $push_i64 (i64.extend_i32_u (local.get $i)))
      (call $run_quot (local.get $q_collatz))
      ;; stack has ( steps peak )
      (local.set $hash (call $fnv_mix (local.get $hash) (call $pop_i64)))
      (local.set $hash (call $fnv_mix (local.get $hash) (call $pop_i64)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $l_col (i32.le_u (local.get $i) (i32.const 82)))
    )

    ;; 2. Euclidean GCD across 16x16 matrix of composite/Fibonacci-like integers
    (local.set $i (i32.const 1))
    (loop $l_g1
      (local.set $j (i32.const 1))
      (loop $l_g2
        (call $push_i64 (i64.add (i64.mul (i64.extend_i32_u (local.get $i)) (i64.const 173)) (i64.const 37)))
        (call $push_i64 (i64.add (i64.mul (i64.extend_i32_u (local.get $j)) (i64.const 97)) (i64.const 19)))
        (call $run_quot (local.get $q_gcd))
        (local.set $hash (call $fnv_mix (local.get $hash) (call $pop_i64)))
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (br_if $l_g2 (i32.le_u (local.get $j) (i32.const 16)))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $l_g1 (i32.le_u (local.get $i) (i32.const 16)))
    )

    ;; 3. Fibonacci pairs for n = 10 .. 50
    (local.set $i (i32.const 10))
    (loop $l_fib
      (call $push_i64 (i64.extend_i32_u (local.get $i)))
      (call $run_quot (local.get $q_fib))
      (local.set $hash (call $fnv_mix (local.get $hash) (call $pop_i64)))
      (local.set $hash (call $fnv_mix (local.get $hash) (call $pop_i64)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $l_fib (i32.le_u (local.get $i) (i32.const 50)))
    )

    ;; 4. Higher-order quotation pipelines (curry + compose + map + bi + reduce)
    (local.set $arr (array.new_default $val_arr (i32.const 64)))
    (local.set $i (i32.const 0))
    (loop $l_init
      (array.set $val_arr (local.get $arr) (local.get $i)
        (struct.new $int (i64.add (i64.mul (i64.extend_i32_u (local.get $i)) (i64.const 7)) (i64.const 13)))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $l_init (i32.lt_u (local.get $i) (i32.const 64)))
    )

    (local.set $i (i32.const 1))
    (loop $l_pipe
      (call $push (struct.new $seq (local.get $arr)))
      (call $push_i64 (i64.add (i64.mul (i64.extend_i32_u (local.get $i)) (i64.const 5)) (i64.const 3)))
      (call $push_i64 (i64.add (i64.mul (i64.extend_i32_u (local.get $i)) (i64.const 11)) (i64.const 19)))
      (call $run_quot (local.get $q_pipe))
      (local.set $hash (call $fnv_mix (local.get $hash) (call $pop_i64)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $l_pipe (i32.le_u (local.get $i) (i32.const 12)))
    )

    ;; 5. Coupled recurrence via bi*, bi@, keep, times across 32 seeds
    (local.set $i (i32.const 1))
    (loop $l_orb
      (call $push_i64 (i64.mul (i64.extend_i32_u (local.get $i)) (i64.const 29)))
      (call $push_i64 (i64.add (i64.mul (i64.extend_i32_u (local.get $i)) (i64.const 41)) (i64.const 7)))
      (call $run_quot (local.get $q_orbit))
      ;; stack has ( x' combined_y' )
      (local.set $hash (call $fnv_mix (local.get $hash) (call $pop_i64)))
      (local.set $hash (call $fnv_mix (local.get $hash) (call $pop_i64)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $l_orb (i32.le_u (local.get $i) (i32.const 32)))
    )

    ;; Mix total executed VM instruction steps and verify empty stack (sp == 0)
    (local.set $hash (call $fnv_mix (local.get $hash) (global.get $steps)))
    (local.set $hash (call $fnv_mix (local.get $hash) (i64.extend_i32_u (global.get $sp))))
    (local.get $hash)
  )
)
