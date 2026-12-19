(module
  ;; ==========================================================================
  ;; gc-i31-cast-branch-suite (Wasm 3.0)
  ;;
  ;; Handcrafted Wasm 3.0 tagged-value dynamic runtime exercising:
  ;;   ref.i31, i31.get_s, i31.get_u,
  ;;   ref.test (nullable & non-null), ref.cast (nullable & non-null),
  ;;   br_on_cast, br_on_cast_fail,
  ;;   ref.as_non_null, br_on_null, br_on_non_null,
  ;;   and typed funcref dispatch via call_ref.
  ;; ==========================================================================

  (rec
    ;; GC array of tagged dynamic values (anyref: i31ref | struct | null)
    (type $any_arr (array (mut anyref)))

    ;; Typed closure function signature: (arg, captured) -> result
    (type $unary_fn (func (param anyref) (param anyref) (result anyref)))

    ;; Open base heap value object
    (type $val_obj (sub (struct
      (field $tag i32)
      (field $meta (mut i32))
    )))

    ;; Open numeric base subtype
    (type $num_box (sub $val_obj (struct
      (field $tag i32)
      (field $meta (mut i32))
      (field $lo i32)
    )))

    ;; 64-bit boxed integer (promoted when i31 overflows 31-bit signed range)
    (type $big_int (sub final $num_box (struct
      (field $tag i32)
      (field $meta (mut i32))
      (field $lo i32)
      (field $hi i32)
    )))

    ;; Exact rational number: lo / den
    (type $rational (sub final $num_box (struct
      (field $tag i32)
      (field $meta (mut i32))
      (field $lo i32)
      (field $den i32)
    )))

    ;; Open sequence base subtype
    (type $seq_obj (sub $val_obj (struct
      (field $tag i32)
      (field $meta (mut i32))
      (field $len i32)
    )))

    ;; Linked-list Cons cell
    (type $cons_cell (sub final $seq_obj (struct
      (field $tag i32)
      (field $meta (mut i32))
      (field $len i32)
      (field $head (mut anyref))
      (field $tail (mut anyref))
    )))

    ;; Sparse/dense vector of tagged dynamic values
    (type $vec_obj (sub final $seq_obj (struct
      (field $tag i32)
      (field $meta (mut i32))
      (field $len i32)
      (field $items (ref $any_arr))
    )))

    ;; Closure struct holding a nullable typed funcref and optional captured value
    (type $closure (sub final $val_obj (struct
      (field $tag i32)
      (field $meta (mut i32))
      (field $fn (ref null $unary_fn))
      (field $captured (mut anyref))
    )))
  )

  ;; Typed function reference table for closure dispatch (slot 3 left null intentionally)
  (table $op_tbl 4 (ref null $unary_fn))
  (elem (table $op_tbl) (i32.const 0) (ref null $unary_fn)
    (ref.func $fn_affine)
    (ref.func $fn_collatz_step)
    (ref.func $fn_to_rational)
    (ref.null $unary_fn)
  )

  ;; Deterministic PRNG (reset at start of benchmark())
  (global $rng (mut i32) (i32.const 0))

  ;; ==========================================================================
  ;; Helpers: PRNG, FNV Mix, i31 Range Boxing, GCD
  ;; ==========================================================================
  (func $next_rand (result i32)
    (local $x i32)
    (local.set $x (global.get $rng))
    (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 13))))
    (local.set $x (i32.xor (local.get $x) (i32.shr_u (local.get $x) (i32.const 17))))
    (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 5))))
    (global.set $rng (local.get $x))
    (local.get $x)
  )

  (func $fnv_mix (param $h i32) (param $v i32) (result i32)
    (i32.mul (i32.xor (local.get $h) (local.get $v)) (i32.const 16777619))
  )

  ;; Box an i64 as unboxed (ref i31) if in [-2^30, 2^30 - 1], else $big_int struct
  (func $make_int64 (param $v i64) (result anyref)
    (if (i32.and
          (i64.ge_s (local.get $v) (i64.const -1073741824))
          (i64.le_s (local.get $v) (i64.const 1073741823)))
      (then
        (return (ref.i31 (i32.wrap_i64 (local.get $v))))
      )
    )
    (struct.new $big_int
      (i32.const 1)
      (i32.const 0)
      (i32.wrap_i64 (local.get $v))
      (i32.wrap_i64 (i64.shr_u (local.get $v) (i64.const 32)))
    )
  )

  (func $gcd (param $a i32) (param $b i32) (result i32)
    (local $t i32)
    (if (i32.lt_s (local.get $a) (i32.const 0))
      (then (local.set $a (i32.sub (i32.const 0) (local.get $a))))
    )
    (if (i32.lt_s (local.get $b) (i32.const 0))
      (then (local.set $b (i32.sub (i32.const 0) (local.get $b))))
    )
    (block $done
      (loop $lp
        (br_if $done (i32.eqz (local.get $b)))
        (local.set $t (i32.rem_u (local.get $a) (local.get $b)))
        (local.set $a (local.get $b))
        (local.set $b (local.get $t))
        (br $lp)
      )
    )
    (if (result i32) (i32.eqz (local.get $a))
      (then (i32.const 1))
      (else (local.get $a))
    )
  )

  (func $make_rational (param $num i32) (param $den i32) (result anyref)
    (local $g i32)
    (if (i32.eqz (local.get $den))
      (then (local.set $den (i32.const 1)))
    )
    (if (i32.lt_s (local.get $den) (i32.const 0))
      (then
        (local.set $num (i32.sub (i32.const 0) (local.get $num)))
        (local.set $den (i32.sub (i32.const 0) (local.get $den)))
      )
    )
    (local.set $g (call $gcd (local.get $num) (local.get $den)))
    (local.set $num (i32.div_s (local.get $num) (local.get $g)))
    (local.set $den (i32.div_s (local.get $den) (local.get $g)))
    ;; If exact integer within i31 range, return unboxed i31ref!
    (if (i32.eq (local.get $den) (i32.const 1))
      (then
        (return (call $make_int64 (i64.extend_i32_s (local.get $num))))
      )
    )
    (struct.new $rational (i32.const 2) (i32.const 0) (local.get $num) (local.get $den))
  )

  ;; Coalesce optional anyref using br_on_non_null
  (func $coalesce (param $opt anyref) (param $fallback anyref) (result (ref any))
    (block $present (result (ref any))
      (br_on_non_null $present (local.get $opt))
      (ref.as_non_null (local.get $fallback))
    )
  )

  ;; Extract i64 approximation of any dynamic value using br_on_null, br_on_cast,
  ;; br_on_cast_fail, ref.test, and both nullable & non-null ref.cast.
  (func $to_i64 (param $v anyref) (result i64)
    (local $i31v (ref i31))
    (local $bi (ref $big_int))
    (local $rat (ref $rational))
    (local $seq (ref $seq_obj))
    (local $nonnull (ref any))
    (local $maybe_i31 (ref null i31))

    ;; Fast null check via br_on_null
    (block $is_null
      (local.set $nonnull (br_on_null $is_null (local.get $v)))

      ;; Fast i31 path via br_on_cast_fail
      (block $not_i31 (result (ref any))
        (local.set $i31v (br_on_cast_fail $not_i31 (ref any) (ref i31) (local.get $nonnull)))
        (return (i64.extend_i32_s (i31.get_s (local.get $i31v))))
      )
      (drop)

      ;; $big_int via br_on_cast
      (block $after_bi
        (block $is_bi (result (ref $big_int))
          (drop (br_on_cast $is_bi (ref any) (ref $big_int) (local.get $nonnull)))
          (br $after_bi)
        )
        (local.set $bi)
        (return
          (i64.or
            (i64.extend_i32_u (struct.get $big_int $lo (local.get $bi)))
            (i64.shl (i64.extend_i32_u (struct.get $big_int $hi (local.get $bi))) (i64.const 32))
          )
        )
      )

      ;; $rational via ref.test + non-null ref.cast
      (if (ref.test (ref $rational) (local.get $nonnull))
        (then
          (local.set $rat (ref.cast (ref $rational) (local.get $nonnull)))
          (return
            (i64.extend_i32_s
              (i32.div_s
                (struct.get $rational $lo (local.get $rat))
                (struct.get $rational $den (local.get $rat))
              )
            )
          )
        )
      )

      ;; Any $seq_obj subtype ($cons_cell or $vec_obj) -> length
      (if (ref.test (ref $seq_obj) (local.get $nonnull))
        (then
          (local.set $seq (ref.cast (ref $seq_obj) (local.get $nonnull)))
          (return (i64.extend_i32_s (struct.get $seq_obj $len (local.get $seq))))
        )
      )

      ;; Closure -> tag + meta
      (if (ref.test (ref $closure) (local.get $nonnull))
        (then
          (return
            (i64.extend_i32_s
              (struct.get $val_obj $meta (ref.cast (ref $val_obj) (local.get $nonnull)))
            )
          )
        )
      )
      (return (i64.const 0))
    )

    ;; Null branch: exercise nullable ref.cast (ref null i31) succeeding on null!
    (local.set $maybe_i31 (ref.cast (ref null i31) (local.get $v)))
    (if (result i64) (ref.is_null (local.get $maybe_i31))
      (then (i64.const 0))
      (else (i64.const -1))
    )
  )

  ;; ==========================================================================
  ;; Dynamic Tagged Addition (fast unboxed i31 path via br_on_cast_fail,
  ;; automatic promotion to $big_int, and exact $rational arithmetic)
  ;; ==========================================================================
  (func $val_add (param $a anyref) (param $b anyref) (result anyref)
    (local $ia (ref i31))
    (local $ib (ref i31))
    (local $ra (ref $rational))
    (local $rb (ref $rational))
    (local $sum i64)
    (local $n i32)
    (local $d i32)

    ;; Fast path: both are non-null i31ref (using br_on_cast_fail)
    (block $slow
      (block $a_fail (result anyref)
        (local.set $ia (br_on_cast_fail $a_fail anyref (ref i31) (local.get $a)))
        (block $b_fail (result anyref)
          (local.set $ib (br_on_cast_fail $b_fail anyref (ref i31) (local.get $b)))
          (local.set $sum
            (i64.add
              (i64.extend_i32_s (i31.get_s (local.get $ia)))
              (i64.extend_i32_s (i31.get_s (local.get $ib)))
            )
          )
          (return (call $make_int64 (local.get $sum)))
        )
        (drop)
        (br $slow)
      )
      (drop)
    )

    ;; Rational + Rational -> exact fraction addition
    (if (i32.and (ref.test (ref $rational) (local.get $a)) (ref.test (ref $rational) (local.get $b)))
      (then
        (local.set $ra (ref.cast (ref $rational) (local.get $a)))
        (local.set $rb (ref.cast (ref $rational) (local.get $b)))
        ;; Clamp denominators lightly to keep 32-bit products overflow-free
        (local.set $n
          (i32.add
            (i32.mul (struct.get $rational $lo (local.get $ra)) (struct.get $rational $den (local.get $rb)))
            (i32.mul (struct.get $rational $lo (local.get $rb)) (struct.get $rational $den (local.get $ra)))
          )
        )
        (local.set $d
          (i32.mul (struct.get $rational $den (local.get $ra)) (struct.get $rational $den (local.get $rb)))
        )
        (return (call $make_rational (local.get $n) (local.get $d)))
      )
    )

    ;; General numeric coercion via $to_i64
    (call $make_int64 (i64.add (call $to_i64 (local.get $a)) (call $to_i64 (local.get $b))))
  )

  ;; ==========================================================================
  ;; Typed Closure Functions (invoked via ref.as_non_null + call_ref)
  ;; ==========================================================================
  ;; Affine transform: 3 * x + captured (promotes to $big_int on 31-bit overflow)
  (func $fn_affine (type $unary_fn) (param $arg anyref) (param $cap anyref) (result anyref)
    (local $x i64)
    (local $c i64)
    (local.set $x (call $to_i64 (local.get $arg)))
    (local.set $c (call $to_i64 (call $coalesce (local.get $cap) (ref.i31 (i32.const 7)))))
    (call $make_int64 (i64.add (i64.mul (local.get $x) (i64.const 3)) (local.get $c)))
  )

  ;; Collatz-like signed step preserving negative/positive i31 diversity
  (func $fn_collatz_step (type $unary_fn) (param $arg anyref) (param $cap anyref) (result anyref)
    (local $i31v (ref i31))
    (local $sv i32)
    (local $uv i32)
    (local $delta i32)
    (local.set $delta (i32.wrap_i64 (call $to_i64 (local.get $cap))))

    (block $not_i31 (result anyref)
      (local.set $i31v (br_on_cast_fail $not_i31 anyref (ref i31) (local.get $arg)))
      (local.set $sv (i31.get_s (local.get $i31v)))
      (local.set $uv (i31.get_u (local.get $i31v)))
      (if (i32.eqz (i32.and (local.get $uv) (i32.const 1)))
        (then
          (return (ref.i31 (i32.add (i32.shr_s (local.get $sv) (i32.const 1)) (local.get $delta))))
        )
        (else
          (return
            (call $make_int64
              (i64.add
                (i64.mul (i64.extend_i32_s (local.get $sv)) (i64.const 3))
                (i64.extend_i32_s (i32.or (local.get $delta) (i32.const 1)))
              )
            )
          )
        )
      )
      (unreachable)
    )
    (drop)
    (call $val_add (local.get $arg) (local.get $cap))
  )

  ;; Wrap integer/value into a reduced $rational with denominator derived from $cap
  (func $fn_to_rational (type $unary_fn) (param $arg anyref) (param $cap anyref) (result anyref)
    (local $num i32)
    (local $den i32)
    (local.set $num (i32.wrap_i64 (call $to_i64 (local.get $arg))))
    (local.set $den
      (i32.add
        (i32.and (i32.wrap_i64 (call $to_i64 (local.get $cap))) (i32.const 15))
        (i32.const 2)
      )
    )
    (call $make_rational (local.get $num) (local.get $den))
  )

  ;; Apply a closure safely: uses br_on_null on the typed funcref, ref.as_non_null,
  ;; and call_ref $unary_fn. If funcref is null, falls back to returning $arg.
  (func $apply_closure (param $cl (ref $closure)) (param $arg anyref) (result anyref)
    (local $fn_opt (ref null $unary_fn))
    (local $fn_nn (ref $unary_fn))
    (local.set $fn_opt (struct.get $closure $fn (local.get $cl)))
    (block $no_fn
      ;; br_on_null strips nullability and jumps if null; ref.as_non_null also exercised
      (local.set $fn_nn (ref.as_non_null (br_on_null $no_fn (local.get $fn_opt))))
      (struct.set $closure $meta (local.get $cl)
        (i32.add (struct.get $closure $meta (local.get $cl)) (i32.const 1)))
      (return
        (call_ref $unary_fn
          (local.get $arg)
          (struct.get $closure $captured (local.get $cl))
          (local.get $fn_nn)
        )
      )
    )
    (local.get $arg)
  )

  ;; ==========================================================================
  ;; Exhaustive Cast/Test/Branch Classification & Hashing of a Tagged Value
  ;; Exercises:
  ;;   - ref.test (non-null & nullable)
  ;;   - ref.cast (non-null & nullable)
  ;;   - br_on_cast (non-null & nullable targets)
  ;;   - br_on_cast_fail (non-null & nullable targets)
  ;;   - br_on_null & br_on_non_null & ref.as_non_null
  ;;   - i31.get_s vs i31.get_u distinction
  ;; ==========================================================================
  (func $classify_and_hash (param $v anyref) (result i32)
    (local $h i32)
    (local $flags i32)
    (local $i31v (ref i31))
    (local $sv i32)
    (local $uv i32)
    (local $num_opt (ref null $num_box))
    (local $seq (ref $seq_obj))
    (local $cons_opt (ref null $cons_cell))
    (local $vec_opt (ref null $vec_obj))
    (local $cl (ref $closure))
    (local $obj_nn (ref $val_obj))
    (local $items (ref $any_arr))
    (local $i i32)
    (local $len i32)

    ;; Build a 10-bit subtype/nullability classification mask via ref.test (non-null & nullable)
    (local.set $flags (i32.const 0))
    (if (ref.test (ref i31) (local.get $v))           (then (local.set $flags (i32.or (local.get $flags) (i32.const 1)))))
    (if (ref.test (ref null i31) (local.get $v))      (then (local.set $flags (i32.or (local.get $flags) (i32.const 2)))))
    (if (ref.test (ref $val_obj) (local.get $v))      (then (local.set $flags (i32.or (local.get $flags) (i32.const 4)))))
    (if (ref.test (ref null $val_obj) (local.get $v)) (then (local.set $flags (i32.or (local.get $flags) (i32.const 8)))))
    (if (ref.test (ref $num_box) (local.get $v))      (then (local.set $flags (i32.or (local.get $flags) (i32.const 16)))))
    (if (ref.test (ref $big_int) (local.get $v))      (then (local.set $flags (i32.or (local.get $flags) (i32.const 32)))))
    (if (ref.test (ref $rational) (local.get $v))     (then (local.set $flags (i32.or (local.get $flags) (i32.const 64)))))
    (if (ref.test (ref $seq_obj) (local.get $v))      (then (local.set $flags (i32.or (local.get $flags) (i32.const 128)))))
    (if (ref.test (ref null $seq_obj) (local.get $v)) (then (local.set $flags (i32.or (local.get $flags) (i32.const 256)))))
    (if (ref.test (ref $closure) (local.get $v))      (then (local.set $flags (i32.or (local.get $flags) (i32.const 512)))))

    (local.set $h (call $fnv_mix (i32.const -2128831035) (local.get $flags)))

    ;; Test br_on_non_null: if null, exercise nullable ref.cast to (ref null $cons_cell) & (ref null $val_obj)
    (block $non_null_path (result (ref any))
      (br_on_non_null $non_null_path (local.get $v))
      ;; Null value: nullable casts MUST succeed and yield null
      (local.set $cons_opt (ref.cast (ref null $cons_cell) (local.get $v)))
      (local.set $num_opt (ref.cast (ref null $num_box) (local.get $v)))
      (if (i32.and (ref.is_null (local.get $cons_opt)) (ref.is_null (local.get $num_opt)))
        (then (local.set $h (call $fnv_mix (local.get $h) (i32.const 0x77771111))))
      )
      (return (local.get $h))
    )
    (drop)

    ;; Branch 1: unboxed i31 via br_on_cast (testing BOTH i31.get_s and i31.get_u!)
    (block $after_i31
      (block $is_i31 (result (ref i31))
        (drop (br_on_cast $is_i31 anyref (ref i31) (local.get $v)))
        (br $after_i31)
      )
      (local.set $i31v)
      (local.set $sv (i31.get_s (local.get $i31v)))
      (local.set $uv (i31.get_u (local.get $i31v)))
      ;; Mix signed value, unsigned value, and sign-extension delta (0 for >=0, 0x80000000 for <0)
      (local.set $h (call $fnv_mix (local.get $h) (local.get $sv)))
      (local.set $h (call $fnv_mix (local.get $h) (local.get $uv)))
      (local.set $h (call $fnv_mix (local.get $h) (i32.xor (local.get $sv) (local.get $uv))))
      (return (local.get $h))
    )

    ;; Branch 2: nullable br_on_cast into (ref null $num_box)
    (block $after_num
      (block $is_num (result (ref null $num_box))
        (drop (br_on_cast $is_num anyref (ref null $num_box) (local.get $v)))
        (br $after_num)
      )
      (local.set $num_opt)
      ;; Convert to non-null via ref.as_non_null (we already know $v is non-null here)
      (local.set $obj_nn (ref.as_non_null (local.get $num_opt)))
      (local.set $h (call $fnv_mix (local.get $h) (struct.get $val_obj $tag (local.get $obj_nn))))
      ;; Subtype dispatch: $big_int vs $rational via br_on_cast_fail
      (block $not_bi (result (ref $val_obj))
        (local.set $h
          (call $fnv_mix (local.get $h)
            (i32.xor
              (struct.get $big_int $lo (br_on_cast_fail $not_bi (ref $val_obj) (ref $big_int) (local.get $obj_nn)))
              (struct.get $big_int $hi (ref.cast (ref $big_int) (local.get $obj_nn)))
            )
          )
        )
        (return (local.get $h))
      )
      (drop)
      (local.set $h
        (call $fnv_mix (local.get $h)
          (i32.add
            (i32.mul (struct.get $rational $lo (ref.cast (ref $rational) (local.get $obj_nn))) (i32.const 31))
            (struct.get $rational $den (ref.cast (ref $rational) (local.get $obj_nn)))
          )
        )
      )
      (return (local.get $h))
    )

    ;; Branch 3: $seq_obj via non-null ref.cast, then subtype dispatch ($cons_cell vs $vec_obj)
    (if (ref.test (ref $seq_obj) (local.get $v))
      (then
        (local.set $seq (ref.cast (ref $seq_obj) (local.get $v)))
        (local.set $h (call $fnv_mix (local.get $h) (struct.get $seq_obj $len (local.get $seq))))

        ;; Nullable br_on_cast_fail to (ref null $vec_obj)
        (block $not_vec (result (ref null $seq_obj))
          (local.set $vec_opt
            (br_on_cast_fail $not_vec (ref null $seq_obj) (ref null $vec_obj) (local.get $seq)))
          (local.set $items (struct.get $vec_obj $items (ref.as_non_null (local.get $vec_opt))))
          (local.set $len (array.len (local.get $items)))
          (local.set $i (i32.const 0))
          (block $vec_done
            (loop $vec_lp
              (br_if $vec_done (i32.ge_u (local.get $i) (local.get $len)))
              (local.set $h
                (call $fnv_mix (local.get $h)
                  (call $classify_and_hash (array.get $any_arr (local.get $items) (local.get $i)))))
              (local.set $i (i32.add (local.get $i) (i32.const 1)))
              (br $vec_lp)
            )
          )
          (return (local.get $h))
        )
        (drop)

        ;; Must be $cons_cell: walk linked list using br_on_null + nullable ref.cast
        (local.set $cons_opt (ref.cast (ref null $cons_cell) (local.get $seq)))
        (block $list_done
          (loop $list_lp
            (local.set $cons_opt (br_on_null $list_done (local.get $cons_opt)))
            (local.set $h
              (call $fnv_mix (local.get $h)
                (call $classify_and_hash (struct.get $cons_cell $head (ref.as_non_null (local.get $cons_opt))))))
            ;; Next tail may be null or another $cons_cell (or dotted pair atom)
            (block $tail_is_atom
              (block $tail_is_cons (result (ref null $cons_cell))
                (drop (br_on_cast $tail_is_cons anyref (ref null $cons_cell)
                  (struct.get $cons_cell $tail (ref.as_non_null (local.get $cons_opt)))))
                (br $tail_is_atom)
              )
              (local.set $cons_opt)
              (br $list_lp)
            )
            ;; Dotted-pair tail (non-cons atom)
            (local.set $h
              (call $fnv_mix (local.get $h)
                (call $classify_and_hash (struct.get $cons_cell $tail (ref.as_non_null (local.get $cons_opt))))))
            (br $list_done)
          )
        )
        (return (local.get $h))
      )
    )

    ;; Branch 4: $closure via br_on_cast
    (block $after_cl
      (block $is_cl (result (ref $closure))
        (drop (br_on_cast $is_cl anyref (ref $closure) (local.get $v)))
        (br $after_cl)
      )
      (local.set $cl)
      (local.set $h (call $fnv_mix (local.get $h) (struct.get $closure $meta (local.get $cl))))
      (local.set $h
        (call $fnv_mix (local.get $h)
          (if (result i32) (ref.is_null (struct.get $closure $fn (local.get $cl)))
            (then (i32.const 0))
            (else (i32.const 1))
          )
        )
      )
      (return (local.get $h))
    )

    (local.get $h)
  )

  ;; ==========================================================================
  ;; Polymorphic Sequence Map & Fold (operates on both $vec_obj and $cons_cell)
  ;; ==========================================================================
  (func $map_and_fold_seq (param $seq (ref $seq_obj)) (param $cl (ref $closure)) (result anyref)
    (local $acc anyref)
    (local $vec (ref $vec_obj))
    (local $items (ref $any_arr))
    (local $elem anyref)
    (local $mapped anyref)
    (local $i i32)
    (local $len i32)
    (local $cur anyref)
    (local $cell (ref $cons_cell))

    (local.set $acc (ref.i31 (i32.const 0)))

    ;; Dispatch $vec_obj vs $cons_cell via br_on_cast
    (block $is_cons_branch
      (block $is_vec (result (ref $vec_obj))
        (drop (br_on_cast $is_vec (ref $seq_obj) (ref $vec_obj) (local.get $seq)))
        (br $is_cons_branch)
      )
      (local.set $vec)
      (local.set $items (struct.get $vec_obj $items (local.get $vec)))
      (local.set $len (array.len (local.get $items)))
      (local.set $i (i32.const 0))
      (block $done
        (loop $lp
          (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
          (local.set $elem (array.get $any_arr (local.get $items) (local.get $i)))
          ;; Skip null holes using br_on_null
          (block $skip_null
            (local.set $mapped
              (call $apply_closure (local.get $cl) (br_on_null $skip_null (local.get $elem))))
            (array.set $any_arr (local.get $items) (local.get $i) (local.get $mapped))
            (local.set $acc (call $val_add (local.get $acc) (local.get $mapped)))
          )
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $lp)
        )
      )
      (return (local.get $acc))
    )

    ;; $cons_cell path
    (local.set $cur (local.get $seq))
    (block $cdone
      (loop $clp
        (block $not_cell (result anyref)
          (local.set $cell (br_on_cast_fail $not_cell anyref (ref $cons_cell) (local.get $cur)))
          (local.set $elem (struct.get $cons_cell $head (local.get $cell)))
          (block $cskip
            (local.set $mapped
              (call $apply_closure (local.get $cl) (br_on_null $cskip (local.get $elem))))
            (struct.set $cons_cell $head (local.get $cell) (local.get $mapped))
            (local.set $acc (call $val_add (local.get $acc) (local.get $mapped)))
          )
          (local.set $cur (struct.get $cons_cell $tail (local.get $cell)))
          (br $clp)
        )
        (drop)
        (br $cdone)
      )
    )
    (local.get $acc)
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entrypoint (Pure & Idempotent)
  ;; ==========================================================================
  (func (export "benchmark") (result i32)
    (local $round i32)
    (local $i i32)
    (local $r i32)
    (local $h i32)
    (local $items (ref $any_arr))
    (local $vec (ref $vec_obj))
    (local $list anyref)
    (local $v anyref)
    (local $cl (ref $closure))
    (local $folded anyref)
    (local $edge_vals (ref $any_arr))

    ;; Reset PRNG for strict double-invocation idempotency
    (global.set $rng (i32.const 0x243f6a88))
    (local.set $h (i32.const -2128831035))

    ;; Explicit i31 signed/unsigned boundary suite:
    ;;   -2^30 (-1073741824), -1, 0, 1, 2^30-1 (1073741823), null, promoted big_int, rational
    (local.set $edge_vals
      (array.new_fixed $any_arr 8
        (ref.i31 (i32.const -1073741824))
        (ref.i31 (i32.const -1))
        (ref.i31 (i32.const 0))
        (ref.i31 (i32.const 1))
        (ref.i31 (i32.const 1073741823))
        (ref.null any)
        (call $make_int64 (i64.const 1073741824))
        (call $make_rational (i32.const -355) (i32.const 113))
      )
    )
    (local.set $i (i32.const 0))
    (block $edge_done
      (loop $edge_lp
        (br_if $edge_done (i32.ge_u (local.get $i) (i32.const 8)))
        (local.set $h
          (call $fnv_mix (local.get $h)
            (call $classify_and_hash (array.get $any_arr (local.get $edge_vals) (local.get $i)))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $edge_lp)
      )
    )

    ;; Main 64-round dynamic tagged-value workload
    (local.set $round (i32.const 0))
    (block $rounds_done
      (loop $round_lp
        (br_if $rounds_done (i32.ge_u (local.get $round) (i32.const 64)))

        ;; Build a 32-element sparse/heterogeneous vector AND a 24-element Cons list
        (local.set $items (array.new $any_arr (ref.null any) (i32.const 32)))
        (local.set $list (ref.null any))
        (local.set $i (i32.const 0))

        (block $build_done
          (loop $build_lp
            (br_if $build_done (i32.ge_u (local.get $i) (i32.const 32)))
            (local.set $r (call $next_rand))

            (block $val_ready
              ;; 0..2: unboxed signed/negative/positive i31ref (including large near-overflow values)
              (if (i32.lt_u (i32.and (local.get $r) (i32.const 7)) (i32.const 3))
                (then
                  (local.set $v (ref.i31 (i32.shr_s (local.get $r) (i32.const 2))))
                  (br $val_ready)
                )
              )
              ;; 3: boxed $big_int (exceeding 31-bit signed range)
              (if (i32.eq (i32.and (local.get $r) (i32.const 7)) (i32.const 3))
                (then
                  (local.set $v
                    (call $make_int64
                      (i64.add
                        (i64.shl (i64.extend_i32_s (local.get $r)) (i64.const 4))
                        (i64.const 2000000000)
                      )
                    )
                  )
                  (br $val_ready)
                )
              )
              ;; 4: $rational
              (if (i32.eq (i32.and (local.get $r) (i32.const 7)) (i32.const 4))
                (then
                  (local.set $v
                    (call $make_rational
                      (i32.shr_s (local.get $r) (i32.const 16))
                      (i32.add (i32.and (local.get $r) (i32.const 31)) (i32.const 2))
                    )
                  )
                  (br $val_ready)
                )
              )
              ;; 5: $closure value (cycling through table slots 0..3, including null funcref slot 3!)
              (if (i32.eq (i32.and (local.get $r) (i32.const 7)) (i32.const 5))
                (then
                  (local.set $v
                    (struct.new $closure
                      (i32.const 5)
                      (local.get $i)
                      (table.get $op_tbl (i32.and (i32.add (local.get $round) (local.get $i)) (i32.const 3)))
                      (if (result anyref) (i32.and (local.get $i) (i32.const 1))
                        (then (ref.i31 (i32.and (local.get $r) (i32.const 255))))
                        (else (ref.null any))
                      )
                    )
                  )
                  (br $val_ready)
                )
              )
              ;; 6..7: intentional null sentinel (tests br_on_null / br_on_non_null / nullable casts)
              (local.set $v (ref.null any))
            )

            (array.set $any_arr (local.get $items) (local.get $i) (local.get $v))
            (if (i32.lt_u (local.get $i) (i32.const 24))
              (then
                (local.set $list
                  (struct.new $cons_cell
                    (i32.const 3)
                    (local.get $round)
                    (i32.add (local.get $i) (i32.const 1))
                    (local.get $v)
                    (local.get $list)
                  )
                )
              )
            )

            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $build_lp)
          )
        )

        (local.set $vec (struct.new $vec_obj (i32.const 4) (local.get $round) (i32.const 32) (local.get $items)))

        ;; Build closure for this round (slot cycles 0, 1, 2, 3 including null funcref)
        (local.set $cl
          (struct.new $closure
            (i32.const 5)
            (local.get $round)
            (table.get $op_tbl (i32.and (local.get $round) (i32.const 3)))
            (if (result anyref) (i32.and (local.get $round) (i32.const 1))
              (then (ref.i31 (i32.sub (local.get $round) (i32.const 32))))
              (else (ref.null any))
            )
          )
        )

        ;; Map & fold over both the vector and the cons list, then hash structures & results
        (local.set $folded (call $map_and_fold_seq (local.get $vec) (local.get $cl)))
        (local.set $h (call $fnv_mix (local.get $h) (call $classify_and_hash (local.get $folded))))
        (local.set $h (call $fnv_mix (local.get $h) (call $classify_and_hash (local.get $vec))))

        (local.set $folded
          (call $map_and_fold_seq
            (ref.cast (ref $seq_obj) (local.get $list))
            (local.get $cl)
          )
        )
        (local.set $h (call $fnv_mix (local.get $h) (call $classify_and_hash (local.get $folded))))
        (local.set $h (call $fnv_mix (local.get $h) (call $classify_and_hash (local.get $list))))
        (local.set $h (call $fnv_mix (local.get $h) (call $classify_and_hash (local.get $cl))))

        (local.set $round (i32.add (local.get $round) (i32.const 1)))
        (br $round_lp)
      )
    )

    (local.get $h)
  )
)
