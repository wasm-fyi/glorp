(module
  ;; ==========================================================================
  ;; Wasm 3.0 Type Hierarchy (GC rec group, sub/sub final, i31ref, arrays,
  ;; and typed function references)
  ;; ==========================================================================
  (rec
    ;; Open base AST node
    (type $node (sub (struct (field $loc i32))))

    ;; Integer literal storing compact i31ref payload
    (type $lit_node (sub final $node (struct
      (field $loc i32)
      (field $val (ref i31))
    )))

    ;; Variable reference (symbol id 0..25 for a..z)
    (type $var_node (sub final $node (struct
      (field $loc i32)
      (field $sym i32)
    )))

    ;; Unary operator node (op: 1 = negate)
    (type $un_node (sub final $node (struct
      (field $loc i32)
      (field $op i32)
      (field $arg (ref $node))
    )))

    ;; Binary operator node with mutable evaluation counter
    (type $bin_node (sub final $node (struct
      (field $loc i32)
      (field $op i32)
      (field $lhs (ref $node))
      (field $rhs (ref $node))
      (field $hits (mut i32))
    )))

    ;; Let binding: let sym = rhs in body
    (type $let_node (sub final $node (struct
      (field $loc i32)
      (field $sym i32)
      (field $rhs (ref $node))
      (field $body (ref $node))
    )))

    ;; Builtin call: fn_id(arg)
    (type $call_node (sub final $node (struct
      (field $loc i32)
      (field $fn_id i32)
      (field $arg (ref $node))
    )))

    ;; Mutable GC arrays
    (type $i32_arr (array (mut i32)))
    (type $node_arr (array (mut (ref null $node))))

    ;; Typed function references
    (type $builtin_fn (func (param i32) (result i32)))
    (type $eval_fn (func (param (ref $node)) (param (ref $i32_arr)) (param i32) (result i32)))
    (type $fold_fn (func (param i32) (param i32) (param i32) (param (ref $i32_arr)) (result i32)))
  )

  ;; ==========================================================================
  ;; Exception Tags (Wasm 3.0 exnref / try_table)
  ;; ==========================================================================
  (tag $syntax_err (param i32 i32))  ;; (code, byte_pos)
  (tag $eval_err (param i32))        ;; (code)
  (tag $lex_err)                     ;; zero-payload tag for catch_all

  ;; ==========================================================================
  ;; Multi-Memory:
  ;;   $src_mem   (memory 0): immutable program input stream
  ;;   $arena_mem (memory 1): multi-memory symbol table, copied lexemes & log
  ;; ==========================================================================
  (memory $src_mem 1)
  (memory $arena_mem 1)

  ;; Embedded mini-language test suite (valid + error-recovery statements)
  (data (memory $src_mem) (i32.const 0)
    "let x = 12 + 3 * (4 + 5) in sq(x) + tri(7);"
    "let a = 19 in let b = a * 3 - 7 in (b ^ 42) + abs(-b) + fib(10);"
    "let n = 100 / 4 + 17 % 5 in sq(n - 3) + let n = n + 2 in tri(n);"
    "-(5 + 3) * (2 - 9) + fib(12) + sq(11);"
    "let k = 8 in fib(k) + fib(k + 1) + fib(k + 2) + sq(tri(k));"
    "10 + (20 * ;"
    "let z = 42 / (6 - 6) in z + 1;"
    "99 + @ + 1;"
    "let m = 25 in (m * m - sq(m)) + tri(20) + fib(14);"
    "\00"
  )

  ;; ==========================================================================
  ;; Extended Constant Expressions (Wasm 3.0)
  ;; ==========================================================================
  (global $FNV_OFFSET i32
    (i32.add (i32.mul (i32.const 1083068130) (i32.const 2)) (i32.const 1)))
  (global $FNV_PRIME i32
    (i32.add (i32.mul (i32.const 4096) (i32.const 4096)) (i32.const 403)))
  (global $ARENA_SYM_OFF i32
    (i32.mul (i32.const 64) (i32.const 16))) ;; 1024
  (global $ARENA_LOG_OFF i32
    (i32.add (i32.mul (i32.const 64) (i32.const 32)) (i32.const 512))) ;; 2560

  ;; Parser cursor & error log count (reset on every benchmark call)
  (global $pos (mut i32) (i32.const 0))
  (global $log_len (mut i32) (i32.const 0))
  (global $copy_cursor (mut i32) (i32.const 0))

  ;; ==========================================================================
  ;; Typed Function Reference Tables
  ;; ==========================================================================
  (table $builtins 4 (ref null $builtin_fn))
  (elem (table $builtins) (i32.const 0) (ref null $builtin_fn)
    (ref.func $fn_sq)
    (ref.func $fn_tri)
    (ref.func $fn_abs)
    (ref.func $fn_fib_iter)
  )

  (table $fold_tbl 1 funcref)
  (elem (table $fold_tbl) (i32.const 0) func $fold_results)

  (elem declare func $eval_bin_tail)

  ;; ==========================================================================
  ;; Builtin Math Functions (invoked via typed call_ref)
  ;; ==========================================================================
  (func $fn_sq (type $builtin_fn) (param $x i32) (result i32)
    (i32.mul (local.get $x) (local.get $x))
  )

  (func $fn_tri (type $builtin_fn) (param $x i32) (result i32)
    (if (result i32) (i32.le_s (local.get $x) (i32.const 0))
      (then (i32.const 0))
      (else
        (i32.div_s
          (i32.mul (local.get $x) (i32.add (local.get $x) (i32.const 1)))
          (i32.const 2)
        )
      )
    )
  )

  (func $fn_abs (type $builtin_fn) (param $x i32) (result i32)
    (if (result i32) (i32.lt_s (local.get $x) (i32.const 0))
      (then (i32.sub (i32.const 0) (local.get $x)))
      (else (local.get $x))
    )
  )

  (func $fn_fib_iter (type $builtin_fn) (param $n i32) (result i32)
    (local $a i32)
    (local $b i32)
    (local $t i32)
    (local $i i32)
    (local.set $a (i32.const 0))
    (local.set $b (i32.const 1))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $i) (local.get $n)))
        (local.set $t (i32.add (local.get $a) (local.get $b)))
        (local.set $a (local.get $b))
        (local.set $b (local.get $t))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $a)
  )

  ;; ==========================================================================
  ;; Multi-Memory Helpers (memory 0 -> memory 1 cross-memory copy & symbol log)
  ;; ==========================================================================
  (func $record_lexeme (param $src_off i32) (param $len i32) (result i32)
    (local $dst i32)
    (local $i i32)
    (local $h i32)
    (local.set $dst (i32.add (global.get $ARENA_SYM_OFF) (global.get $copy_cursor)))
    ;; Cross-memory copy from $src_mem (0) into $arena_mem (1)
    (memory.copy $arena_mem $src_mem (local.get $dst) (local.get $src_off) (local.get $len))
    (global.set $copy_cursor
      (i32.and (i32.add (global.get $copy_cursor) (local.get $len)) (i32.const 1023)))
    ;; Hash copied bytes directly out of $arena_mem (memory 1)
    (local.set $h (global.get $FNV_OFFSET))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $h
          (i32.mul
            (i32.xor (local.get $h) (i32.load8_u $arena_mem (i32.add (local.get $dst) (local.get $i))))
            (global.get $FNV_PRIME)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )

  (func $log_event (param $tag i32) (param $val i32)
    (local $slot i32)
    (local.set $slot (global.get $log_len))
    (if (i32.lt_u (local.get $slot) (i32.const 256))
      (then
        (i32.store $arena_mem
          (i32.add (global.get $ARENA_LOG_OFF) (i32.shl (local.get $slot) (i32.const 3)))
          (local.get $tag)
        )
        (i32.store $arena_mem
          (i32.add (global.get $ARENA_LOG_OFF) (i32.add (i32.shl (local.get $slot) (i32.const 3)) (i32.const 4)))
          (local.get $val)
        )
        (global.set $log_len (i32.add (local.get $slot) (i32.const 1)))
      )
    )
  )

  ;; ==========================================================================
  ;; Lexer Helpers (reading $src_mem with Wasm 3.0 branch hinting)
  ;; ==========================================================================
  (func $skip_ws
    (local $c i32)
    (block $done
      (loop $lp
        (local.set $c (i32.load8_u $src_mem (global.get $pos)))
        ;; Likely not whitespace after 0-1 spaces
        (@metadata.code.branch_hint "\01")
        (if (i32.and
              (i32.ne (local.get $c) (i32.const 32))
              (i32.ne (local.get $c) (i32.const 10)))
          (then (br $done))
        )
        (global.set $pos (i32.add (global.get $pos) (i32.const 1)))
        (br $lp)
      )
    )
  )

  (func $peek (result i32)
    (call $skip_ws)
    (i32.load8_u $src_mem (global.get $pos))
  )

  (func $is_alpha (param $c i32) (result i32)
    (i32.and (i32.ge_u (local.get $c) (i32.const 97)) (i32.le_u (local.get $c) (i32.const 122)))
  )

  (func $is_digit (param $c i32) (result i32)
    (i32.and (i32.ge_u (local.get $c) (i32.const 48)) (i32.le_u (local.get $c) (i32.const 57)))
  )

  ;; ==========================================================================
  ;; Recursive-Descent Parser producing GC AST Structs
  ;; ==========================================================================
  ;; Grammar:
  ;;   expr    := 'let' ident '=' expr 'in' expr | bitxor
  ;;   bitxor  := addsub ( '^' addsub )*
  ;;   addsub  := muldiv ( ('+' | '-') muldiv )*
  ;;   muldiv  := unary ( ('*' | '/' | '%') unary )*
  ;;   unary   := '-' unary | primary
  ;;   primary := int | '(' expr ')' | ident '(' expr ')' | ident
  ;; ==========================================================================

  (func $parse_expr (result (ref $node))
    (local $start i32)
    (local $c0 i32)
    (local $c1 i32)
    (local $c2 i32)
    (local $c3 i32)
    (local $sym i32)
    (local $rhs (ref $node))
    (local $body (ref $node))

    (call $skip_ws)
    (local.set $start (global.get $pos))
    (local.set $c0 (i32.load8_u $src_mem (local.get $start)))
    (local.set $c1 (i32.load8_u $src_mem (i32.add (local.get $start) (i32.const 1))))
    (local.set $c2 (i32.load8_u $src_mem (i32.add (local.get $start) (i32.const 2))))
    (local.set $c3 (i32.load8_u $src_mem (i32.add (local.get $start) (i32.const 3))))

    ;; Check keyword "let "
    (if (i32.and
          (i32.and (i32.eq (local.get $c0) (i32.const 108)) (i32.eq (local.get $c1) (i32.const 101)))
          (i32.and (i32.eq (local.get $c2) (i32.const 116)) (i32.eq (local.get $c3) (i32.const 32))))
      (then
        (global.set $pos (i32.add (local.get $start) (i32.const 4)))
        (call $skip_ws)
        (local.set $c0 (i32.load8_u $src_mem (global.get $pos)))
        (@metadata.code.branch_hint "\00")
        (if (i32.eqz (call $is_alpha (local.get $c0)))
          (then (throw $syntax_err (i32.const 101) (global.get $pos)))
        )
        (local.set $sym (i32.sub (local.get $c0) (i32.const 97)))
        (drop (call $record_lexeme (global.get $pos) (i32.const 1)))
        (global.set $pos (i32.add (global.get $pos) (i32.const 1)))

        ;; Expect '='
        (@metadata.code.branch_hint "\00")
        (if (i32.ne (call $peek) (i32.const 61))
          (then (throw $syntax_err (i32.const 102) (global.get $pos)))
        )
        (global.set $pos (i32.add (global.get $pos) (i32.const 1)))

        (local.set $rhs (call $parse_expr))

        ;; Expect "in"
        (call $skip_ws)
        (local.set $c0 (i32.load8_u $src_mem (global.get $pos)))
        (local.set $c1 (i32.load8_u $src_mem (i32.add (global.get $pos) (i32.const 1))))
        (@metadata.code.branch_hint "\00")
        (if (i32.or (i32.ne (local.get $c0) (i32.const 105)) (i32.ne (local.get $c1) (i32.const 110)))
          (then (throw $syntax_err (i32.const 103) (global.get $pos)))
        )
        (global.set $pos (i32.add (global.get $pos) (i32.const 2)))

        (local.set $body (call $parse_expr))
        (return (struct.new $let_node (local.get $start) (local.get $sym) (local.get $rhs) (local.get $body)))
      )
    )
    (call $parse_bitxor)
  )

  (func $parse_bitxor (result (ref $node))
    (local $lhs (ref $node))
    (local $rhs (ref $node))
    (local $loc i32)
    (local.set $lhs (call $parse_addsub))
    (block $done
      (loop $lp
        (br_if $done (i32.ne (call $peek) (i32.const 94))) ;; '^'
        (local.set $loc (global.get $pos))
        (global.set $pos (i32.add (local.get $loc) (i32.const 1)))
        (local.set $rhs (call $parse_addsub))
        (local.set $lhs (struct.new $bin_node (local.get $loc) (i32.const 94) (local.get $lhs) (local.get $rhs) (i32.const 0)))
        (br $lp)
      )
    )
    (local.get $lhs)
  )

  (func $parse_addsub (result (ref $node))
    (local $lhs (ref $node))
    (local $rhs (ref $node))
    (local $op i32)
    (local $loc i32)
    (local.set $lhs (call $parse_muldiv))
    (block $done
      (loop $lp
        (local.set $op (call $peek))
        (br_if $done
          (i32.and (i32.ne (local.get $op) (i32.const 43)) (i32.ne (local.get $op) (i32.const 45))))
        (local.set $loc (global.get $pos))
        (global.set $pos (i32.add (local.get $loc) (i32.const 1)))
        (local.set $rhs (call $parse_muldiv))
        (local.set $lhs (struct.new $bin_node (local.get $loc) (local.get $op) (local.get $lhs) (local.get $rhs) (i32.const 0)))
        (br $lp)
      )
    )
    (local.get $lhs)
  )

  (func $parse_muldiv (result (ref $node))
    (local $lhs (ref $node))
    (local $rhs (ref $node))
    (local $op i32)
    (local $loc i32)
    (local.set $lhs (call $parse_unary))
    (block $done
      (loop $lp
        (local.set $op (call $peek))
        (br_if $done
          (i32.and
            (i32.and (i32.ne (local.get $op) (i32.const 42)) (i32.ne (local.get $op) (i32.const 47)))
            (i32.ne (local.get $op) (i32.const 37))))
        (local.set $loc (global.get $pos))
        (global.set $pos (i32.add (local.get $loc) (i32.const 1)))
        (local.set $rhs (call $parse_unary))
        (local.set $lhs (struct.new $bin_node (local.get $loc) (local.get $op) (local.get $lhs) (local.get $rhs) (i32.const 0)))
        (br $lp)
      )
    )
    (local.get $lhs)
  )

  (func $parse_unary (result (ref $node))
    (local $loc i32)
    (if (i32.eq (call $peek) (i32.const 45)) ;; '-'
      (then
        (local.set $loc (global.get $pos))
        (global.set $pos (i32.add (local.get $loc) (i32.const 1)))
        (return (struct.new $un_node (local.get $loc) (i32.const 1) (call $parse_unary)))
      )
    )
    (call $parse_primary)
  )

  (func $parse_primary (result (ref $node))
    (local $c i32)
    (local $loc i32)
    (local $val i32)
    (local $len i32)
    (local $inner (ref $node))
    (local $fn_id i32)

    (local.set $c (call $peek))
    (local.set $loc (global.get $pos))

    ;; Invalid token '@' -> zero-payload exception caught by catch_all
    (@metadata.code.branch_hint "\00")
    (if (i32.eq (local.get $c) (i32.const 64))
      (then (throw $lex_err))
    )

    ;; Parenthesized expression
    (if (i32.eq (local.get $c) (i32.const 40)) ;; '('
      (then
        (global.set $pos (i32.add (local.get $loc) (i32.const 1)))
        (local.set $inner (call $parse_expr))
        (@metadata.code.branch_hint "\00")
        (if (i32.ne (call $peek) (i32.const 41)) ;; ')'
          (then (throw $syntax_err (i32.const 104) (global.get $pos)))
        )
        (global.set $pos (i32.add (global.get $pos) (i32.const 1)))
        (return (local.get $inner))
      )
    )

    ;; Integer literal -> stored as ref.i31 inside $lit_node
    (if (call $is_digit (local.get $c))
      (then
        (local.set $val (i32.const 0))
        (block $num_done
          (loop $num_lp
            (local.set $c (i32.load8_u $src_mem (global.get $pos)))
            (br_if $num_done (i32.eqz (call $is_digit (local.get $c))))
            (local.set $val
              (i32.add (i32.mul (local.get $val) (i32.const 10)) (i32.sub (local.get $c) (i32.const 48))))
            (global.set $pos (i32.add (global.get $pos) (i32.const 1)))
            (br $num_lp)
          )
        )
        (return (struct.new $lit_node (local.get $loc) (ref.i31 (local.get $val))))
      )
    )

    ;; Identifier: either builtin call (sq/tri/abs/fib) or variable ref
    (@metadata.code.branch_hint "\01")
    (if (call $is_alpha (local.get $c))
      (then
        (local.set $len (i32.const 0))
        (block $id_done
          (loop $id_lp
            (local.set $c (i32.load8_u $src_mem (i32.add (local.get $loc) (local.get $len))))
            (br_if $id_done (i32.eqz (call $is_alpha (local.get $c))))
            (local.set $len (i32.add (local.get $len) (i32.const 1)))
            (br $id_lp)
          )
        )
        (drop (call $record_lexeme (local.get $loc) (local.get $len)))
        (global.set $pos (i32.add (local.get $loc) (local.get $len)))

        ;; Check for function call '('
        (if (i32.eq (call $peek) (i32.const 40))
          (then
            (global.set $pos (i32.add (global.get $pos) (i32.const 1)))
            (local.set $inner (call $parse_expr))
            (@metadata.code.branch_hint "\00")
            (if (i32.ne (call $peek) (i32.const 41))
              (then (throw $syntax_err (i32.const 105) (global.get $pos)))
            )
            (global.set $pos (i32.add (global.get $pos) (i32.const 1)))
            ;; Map first char: 's'->0 (sq), 't'->1 (tri), 'a'->2 (abs), 'f'->3 (fib)
            (local.set $c (i32.load8_u $src_mem (local.get $loc)))
            (local.set $fn_id (i32.const 99))
            (if (i32.eq (local.get $c) (i32.const 115)) (then (local.set $fn_id (i32.const 0))))
            (if (i32.eq (local.get $c) (i32.const 116)) (then (local.set $fn_id (i32.const 1))))
            (if (i32.eq (local.get $c) (i32.const 97))  (then (local.set $fn_id (i32.const 2))))
            (if (i32.eq (local.get $c) (i32.const 102)) (then (local.set $fn_id (i32.const 3))))
            (return (struct.new $call_node (local.get $loc) (local.get $fn_id) (local.get $inner)))
          )
        )
        (local.set $c (i32.load8_u $src_mem (local.get $loc)))
        (return (struct.new $var_node (local.get $loc) (i32.sub (local.get $c) (i32.const 97))))
      )
    )

    ;; Syntax error: unexpected token
    (throw $syntax_err (i32.const 106) (local.get $loc))
  )

  ;; Wrapper demonstrating catch_ref + throw_ref rethrowing of syntax errors
  (func $parse_stmt_logged (result (ref $node))
    (local $ex exnref)
    (local $code i32)
    (local $epos i32)
    (block $on_syntax_ref (result i32 i32 exnref)
      (try_table (result (ref $node)) (catch_ref $syntax_err $on_syntax_ref)
        (call $parse_expr)
      )
      (return)
    )
    ;; Stack has (code, epos, exnref): log to memory 1, then rethrow via throw_ref!
    (local.set $ex)
    (local.set $epos)
    (local.set $code)
    (call $log_event (local.get $code) (local.get $epos))
    (throw_ref (local.get $ex))
  )

  ;; ==========================================================================
  ;; GC AST Evaluator (br_on_cast, br_on_cast_fail, ref.test, ref.cast,
  ;; i31.get_s/u, array.copy, call_ref, return_call, return_call_ref)
  ;; ==========================================================================
  (func $eval_bin_tail (type $eval_fn)
    (param $n (ref $node)) (param $env (ref $i32_arr)) (param $depth i32) (result i32)
    (local $b (ref $bin_node))
    (local $lv i32)
    (local $rv i32)
    (local $op i32)

    ;; Explicit ref.cast to $bin_node and struct.set on mutable $hits field
    (local.set $b (ref.cast (ref $bin_node) (local.get $n)))
    (struct.set $bin_node $hits (local.get $b)
      (i32.add (struct.get $bin_node $hits (local.get $b)) (i32.const 1)))

    (local.set $lv (call $eval_node (struct.get $bin_node $lhs (local.get $b)) (local.get $env) (i32.add (local.get $depth) (i32.const 1))))
    (local.set $rv (call $eval_node (struct.get $bin_node $rhs (local.get $b)) (local.get $env) (i32.add (local.get $depth) (i32.const 1))))
    (local.set $op (struct.get $bin_node $op (local.get $b)))

    (if (i32.eq (local.get $op) (i32.const 43)) (then (return (i32.add (local.get $lv) (local.get $rv)))))
    (if (i32.eq (local.get $op) (i32.const 45)) (then (return (i32.sub (local.get $lv) (local.get $rv)))))
    (if (i32.eq (local.get $op) (i32.const 42)) (then (return (i32.mul (local.get $lv) (local.get $rv)))))
    (if (i32.eq (local.get $op) (i32.const 94)) (then (return (i32.xor (local.get $lv) (local.get $rv)))))
    (if (i32.eq (local.get $op) (i32.const 47))
      (then
        (@metadata.code.branch_hint "\00")
        (if (i32.eqz (local.get $rv))
          (then (throw $eval_err (i32.const 201)))
        )
        (return (i32.div_s (local.get $lv) (local.get $rv)))
      )
    )
    (if (i32.eq (local.get $op) (i32.const 37))
      (then
        (@metadata.code.branch_hint "\00")
        (if (i32.eqz (local.get $rv))
          (then (throw $eval_err (i32.const 202)))
        )
        (return (i32.rem_s (local.get $lv) (local.get $rv)))
      )
    )
    (throw $eval_err (i32.const 203))
  )

  (func $eval_node (type $eval_fn)
    (param $n (ref $node)) (param $env (ref $i32_arr)) (param $depth i32) (result i32)
    (local $lit (ref $lit_node))
    (local $v (ref $var_node))
    (local $u (ref $un_node))
    (local $lt (ref $let_node))
    (local $cl (ref $call_node))
    (local $new_env (ref $i32_arr))
    (local $fn_ref (ref null $builtin_fn))
    (local $rhs_val i32)
    (local $i31v (ref i31))

    ;; Fast check with ref.test + br_on_cast for $lit_node
    (if (ref.test (ref $lit_node) (local.get $n))
      (then
        (block $is_lit (result (ref $lit_node))
          (drop (br_on_cast $is_lit (ref $node) (ref $lit_node) (local.get $n)))
          (unreachable)
        )
        (local.set $lit)
        (local.set $i31v (struct.get $lit_node $val (local.get $lit)))
        ;; Exercise both i31.get_s and i31.get_u (for non-negative literals they match; keep signed)
        (if (i32.eq (i31.get_u (local.get $i31v)) (i32.const 0))
          (then (return (i32.const 0)))
        )
        (return (i31.get_s (local.get $i31v)))
      )
    )

    ;; br_on_cast_fail for $var_node
    (block $not_var (result (ref $node))
      (local.set $v (br_on_cast_fail $not_var (ref $node) (ref $var_node) (local.get $n)))
      (return (array.get $i32_arr (local.get $env) (struct.get $var_node $sym (local.get $v))))
    )
    (drop)

    ;; br_on_cast for $un_node
    (block $after_un
      (block $is_un (result (ref $un_node))
        (drop (br_on_cast $is_un (ref $node) (ref $un_node) (local.get $n)))
        (br $after_un)
      )
      (local.set $u)
      (return
        (i32.sub (i32.const 0)
          (call $eval_node (struct.get $un_node $arg (local.get $u)) (local.get $env) (i32.add (local.get $depth) (i32.const 1)))))
    )

    ;; $bin_node -> tail-dispatch via typed return_call_ref!
    (if (ref.test (ref $bin_node) (local.get $n))
      (then
        (return_call_ref $eval_fn
          (local.get $n)
          (local.get $env)
          (local.get $depth)
          (ref.func $eval_bin_tail)
        )
      )
    )

    ;; $let_node -> clone lexical env with array.copy and tail-call body via return_call!
    (block $after_let
      (block $is_let (result (ref $let_node))
        (drop (br_on_cast $is_let (ref $node) (ref $let_node) (local.get $n)))
        (br $after_let)
      )
      (local.set $lt)
      (local.set $rhs_val
        (call $eval_node (struct.get $let_node $rhs (local.get $lt)) (local.get $env) (i32.add (local.get $depth) (i32.const 1))))
      (local.set $new_env (array.new $i32_arr (i32.const 0) (array.len (local.get $env))))
      (array.copy $i32_arr $i32_arr
        (local.get $new_env) (i32.const 0)
        (local.get $env) (i32.const 0)
        (array.len (local.get $env))
      )
      (array.set $i32_arr (local.get $new_env) (struct.get $let_node $sym (local.get $lt)) (local.get $rhs_val))
      (return_call $eval_node
        (struct.get $let_node $body (local.get $lt))
        (local.get $new_env)
        (i32.add (local.get $depth) (i32.const 1))
      )
    )

    ;; $call_node -> lookup typed funcref from $builtins table, br_on_null, ref.as_non_null, call_ref!
    (local.set $cl (ref.cast (ref $call_node) (local.get $n)))
    (local.set $rhs_val
      (call $eval_node (struct.get $call_node $arg (local.get $cl)) (local.get $env) (i32.add (local.get $depth) (i32.const 1))))
    (if (i32.ge_u (struct.get $call_node $fn_id (local.get $cl)) (i32.const 4))
      (then (throw $eval_err (i32.const 204)))
    )
    (local.set $fn_ref (table.get $builtins (struct.get $call_node $fn_id (local.get $cl))))
    (block $null_fn
      (return
        (call_ref $builtin_fn
          (local.get $rhs_val)
          (ref.as_non_null (br_on_null $null_fn (local.get $fn_ref)))
        )
      )
    )
    (throw $eval_err (i32.const 205))
  )

  ;; Tail-recursive array folder invoked via return_call_indirect!
  (func $fold_results (type $fold_fn)
    (param $idx i32) (param $len i32) (param $acc i32) (param $arr (ref $i32_arr)) (result i32)
    (local $next_acc i32)
    (if (i32.ge_u (local.get $idx) (local.get $len))
      (then (return (local.get $acc)))
    )
    (local.set $next_acc
      (i32.mul
        (i32.xor (local.get $acc) (array.get $i32_arr (local.get $arr) (local.get $idx)))
        (global.get $FNV_PRIME)
      )
    )
    (return_call_indirect $fold_tbl (type $fold_fn)
      (i32.add (local.get $idx) (i32.const 1))
      (local.get $len)
      (local.get $next_acc)
      (local.get $arr)
      (i32.const 0)
    )
  )

  ;; Recover parser cursor to the character after the next ';' (or '\0')
  (func $recover_to_semi
    (local $c i32)
    (block $done
      (loop $lp
        (local.set $c (i32.load8_u $src_mem (global.get $pos)))
        (br_if $done (i32.eqz (local.get $c)))
        (global.set $pos (i32.add (global.get $pos) (i32.const 1)))
        (br_if $done (i32.eq (local.get $c) (i32.const 59))) ;; ';'
        (br $lp)
      )
    )
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure & Idempotent)
  ;; ==========================================================================
  (func (export "benchmark") (result i32)
    (local $round i32)
    (local $acc i32)
    (local $stmt_idx i32)
    (local $env (ref $i32_arr))
    (local $results (ref $i32_arr))
    (local $weights (ref $i32_arr))
    (local $ast_cache (ref $node_arr))
    (local $sentinel (ref $node))
    (local $ast (ref $node))
    (local $cached (ref null $node))
    (local $val i32)
    (local $err_code i32)
    (local $err_pos i32)
    (local $i i32)

    ;; Fixed GC array via array.new_fixed
    (local.set $weights (array.new_fixed $i32_arr 4 (i32.const 17) (i32.const 31) (i32.const 73) (i32.const 127)))
    (local.set $env (array.new $i32_arr (i32.const 0) (i32.const 26)))
    (local.set $results (array.new $i32_arr (i32.const 0) (i32.const 16)))
    (local.set $ast_cache (array.new $node_arr (ref.null $node) (i32.const 16)))
    (local.set $sentinel (struct.new $node (i32.const -1)))

    (local.set $acc (global.get $FNV_OFFSET))
    (local.set $round (i32.const 0))

    (block $rounds_done
      (loop $round_lp
        (br_if $rounds_done (i32.ge_u (local.get $round) (i32.const 40)))

        ;; Reset parser, multi-memory arena, and GC arrays for clean round
        (global.set $pos (i32.const 0))
        (global.set $log_len (i32.const 0))
        (global.set $copy_cursor (i32.const 0))
        (array.fill $i32_arr (local.get $env) (i32.const 0) (i32.const 0) (i32.const 26))
        (array.fill $i32_arr (local.get $results) (i32.const 0) (i32.const 0) (i32.const 16))
        (local.set $stmt_idx (i32.const 0))

        (block $stmts_done
          (loop $stmt_lp
            (br_if $stmts_done (i32.eqz (call $peek)))

            ;; Run statement under try_table catching $syntax_err, $eval_err, and catch_all!
            (block $after_stmt
              (block $on_any
                (block $on_eval (result i32)
                  (block $on_syntax (result i32 i32)
                    (try_table
                      (catch $syntax_err $on_syntax)
                      (catch $eval_err $on_eval)
                      (catch_all $on_any)
                      (local.set $ast (call $parse_stmt_logged))
                      ;; Expect ';'
                      (@metadata.code.branch_hint "\00")
                      (if (i32.ne (call $peek) (i32.const 59))
                        (then (throw $syntax_err (i32.const 107) (global.get $pos)))
                      )
                      (global.set $pos (i32.add (global.get $pos) (i32.const 1)))

                      ;; Store in AST cache and exercise ref.eq + br_on_non_null
                      (array.set $node_arr (local.get $ast_cache) (local.get $stmt_idx) (local.get $ast))
                      (local.set $cached (array.get $node_arr (local.get $ast_cache) (local.get $stmt_idx)))
                      (block $has_cached (result (ref $node))
                        (br_on_non_null $has_cached (local.get $cached))
                        (local.get $sentinel)
                      )
                      (local.set $ast)
                      (if (ref.eq (local.get $ast) (local.get $sentinel))
                        (then (throw $eval_err (i32.const 209)))
                      )

                      ;; Evaluate AST and store weighted result
                      (local.set $val (call $eval_node (local.get $ast) (local.get $env) (i32.const 0)))
                      (array.set $i32_arr (local.get $results) (local.get $stmt_idx)
                        (i32.add (local.get $val)
                          (array.get $i32_arr (local.get $weights) (i32.and (local.get $stmt_idx) (i32.const 3)))))
                      (br $after_stmt)
                    )
                    (unreachable)
                  )
                  ;; Caught $syntax_err (code, pos)
                  (local.set $err_pos)
                  (local.set $err_code)
                  (array.set $i32_arr (local.get $results) (local.get $stmt_idx)
                    (i32.xor (i32.mul (local.get $err_code) (i32.const 1009)) (local.get $err_pos)))
                  (call $recover_to_semi)
                  (br $after_stmt)
                )
                ;; Caught $eval_err (code)
                (local.set $err_code)
                (array.set $i32_arr (local.get $results) (local.get $stmt_idx)
                  (i32.add (local.get $err_code) (i32.const 70000)))
                (br $after_stmt)
              )
              ;; Caught via catch_all ($lex_err)
              (array.set $i32_arr (local.get $results) (local.get $stmt_idx) (i32.const 99991))
              (call $recover_to_semi)
            )

            (local.set $stmt_idx (i32.add (local.get $stmt_idx) (i32.const 1)))
            (br $stmt_lp)
          )
        )

        ;; Fold GC results array via tail-recursive call
        (local.set $acc (call $fold_results (i32.const 0) (local.get $stmt_idx) (local.get $acc) (local.get $results)))

        ;; Mix logged exception events from $arena_mem (memory 1)
        (local.set $i (i32.const 0))
        (block $log_done
          (loop $log_lp
            (br_if $log_done (i32.ge_u (local.get $i) (global.get $log_len)))
            (local.set $acc
              (i32.mul
                (i32.xor (local.get $acc)
                  (i32.load $arena_mem (i32.add (global.get $ARENA_LOG_OFF) (i32.shl (local.get $i) (i32.const 3)))))
                (global.get $FNV_PRIME)
              )
            )
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $log_lp)
          )
        )

        (local.set $round (i32.add (local.get $round) (i32.const 1)))
        (br $round_lp)
      )
    )

    (local.get $acc)
  )
)
