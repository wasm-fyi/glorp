(module
  ;; ==========================================================================
  ;; SKI Combinator Graph-Reduction Machine in WasmGC + Tail Calls
  ;;
  ;; Features exercised:
  ;;   - WasmGC recursive type groups (rec, sub, sub final, struct, i31ref)
  ;;   - Typed function references (table of (ref null $rule_fn), return_call_ref)
  ;;   - Tail calls (return_call, return_call_ref) for zero-stack spine walk
  ;;   - In-place cyclic/shared graph mutation (call-by-need reduction)
  ;;   - Turner S/K/I/B/C bracket-abstraction compiler from Lambda AST -> SKI
  ;; ==========================================================================

  (rec
    ;; ------------------------------------------------------------------------
    ;; Lambda Calculus Source AST (input to bracket-abstraction compiler)
    ;; ------------------------------------------------------------------------
    (type $lam (sub (struct)))
    (type $lvar (sub final $lam (struct
      (field $id i32)
    )))
    (type $labs (sub final $lam (struct
      (field $param i32)
      (field $body (ref $lam))
    )))
    (type $lapp (sub final $lam (struct
      (field $fun (ref $lam))
      (field $arg (ref $lam))
    )))
    (type $lnum (sub final $lam (struct
      (field $val (ref i31))
    )))
    (type $lprim (sub final $lam (struct
      (field $tag i32)
    )))

    ;; ------------------------------------------------------------------------
    ;; SKI Combinator Graph Cells (WasmGC heap for graph reduction)
    ;; ------------------------------------------------------------------------
    (type $node (sub (struct)))

    ;; Combinator / primitive atom:
    ;;   0=I, 1=K, 2=S, 3=B, 4=C, 5=Y, 6=ADD, 7=SUB, 8=MUL, 9=IFZ, 10=SUCC
    (type $comb (sub final $node (struct
      (field $tag i32)
    )))

    ;; Unboxed 31-bit signed integer literal cell
    (type $num (sub final $node (struct
      (field $val (ref i31))
    )))

    ;; Temporary free-variable cell during bracket abstraction
    (type $fvar (sub final $node (struct
      (field $id i32)
    )))

    ;; Mutable Application cell (updated in-place for call-by-need sharing)
    (type $app (sub final $node (struct
      (field $fun (mut (ref $node)))
      (field $arg (mut (ref $node)))
    )))

    ;; Indirection cell (explicit graph redirect for shared reductions)
    (type $ind (sub final $node (struct
      (field $target (mut (ref $node)))
    )))

    ;; Application Spine Stack (linked WasmGC cells, zero linear memory!)
    (type $spine (struct
      (field $cell (ref $app))
      (field $next (ref null $spine))
    ))

    ;; Typed function references for combinator reduction dispatch
    (type $rule_fn (func (param (ref $comb)) (param (ref null $spine)) (result (ref $node))))
  )

  ;; ==========================================================================
  ;; Singleton Combinator Constants (immutable globals)
  ;; ==========================================================================
  (global $C_I    (ref $comb) (struct.new $comb (i32.const 0)))
  (global $C_K    (ref $comb) (struct.new $comb (i32.const 1)))
  (global $C_S    (ref $comb) (struct.new $comb (i32.const 2)))
  (global $C_B    (ref $comb) (struct.new $comb (i32.const 3)))
  (global $C_C    (ref $comb) (struct.new $comb (i32.const 4)))
  (global $C_Y    (ref $comb) (struct.new $comb (i32.const 5)))
  (global $C_ADD  (ref $comb) (struct.new $comb (i32.const 6)))
  (global $C_SUB  (ref $comb) (struct.new $comb (i32.const 7)))
  (global $C_MUL  (ref $comb) (struct.new $comb (i32.const 8)))
  (global $C_IFZ  (ref $comb) (struct.new $comb (i32.const 9)))
  (global $C_SUCC (ref $comb) (struct.new $comb (i32.const 10)))

  ;; Reduction step counter (reset at start of benchmark for idempotence)
  (global $steps (mut i32) (i32.const 0))

  ;; Typed function reference dispatch table for combinator rules
  (table $rules 11 (ref null $rule_fn))
  (elem (table $rules) (i32.const 0) (ref null $rule_fn)
    (ref.func $reduce_I)
    (ref.func $reduce_K)
    (ref.func $reduce_S)
    (ref.func $reduce_B)
    (ref.func $reduce_C)
    (ref.func $reduce_Y)
    (ref.func $reduce_ADD)
    (ref.func $reduce_SUB)
    (ref.func $reduce_MUL)
    (ref.func $reduce_IFZ)
    (ref.func $reduce_SUCC)
  )

  ;; ==========================================================================
  ;; Helper: Return outermost WHNF cell if a combinator is under-applied
  ;; ==========================================================================
  (func $spine_top (param $head (ref $node)) (param $sp (ref null $spine)) (result (ref $node))
    (local $cur (ref null $spine))
    (local $last (ref $node))
    (local.set $last (local.get $head))
    (local.set $cur (local.get $sp))
    (block $done
      (loop $lp
        (block $is_null
          (local.set $cur
            (block $non_null (result (ref $spine))
              (br_on_non_null $non_null (local.get $cur))
              (br $done)
            )
          )
          (local.set $last (struct.get $spine $cell (ref.as_non_null (local.get $cur))))
          (local.set $cur (struct.get $spine $next (ref.as_non_null (local.get $cur))))
          (br $lp)
        )
      )
    )
    (local.get $last)
  )

  ;; ==========================================================================
  ;; Zero-Stack Spine Unwinder (return_call & return_call_ref!)
  ;; ==========================================================================
  (func $unwind (param $n (ref $node)) (param $sp (ref null $spine)) (result (ref $node))
    (local $a (ref $app))
    (local $ind (ref $ind))
    (local $c (ref $comb))
    (local $fn (ref null $rule_fn))

    ;; Case 1: Application cell -> push onto spine & tail-recurse into $fun
    (block $not_app
      (block $is_app (result (ref $app))
        (drop (br_on_cast $is_app (ref $node) (ref $app) (local.get $n)))
        (br $not_app)
      )
      (local.set $a)
      (return_call $unwind
        (struct.get $app $fun (local.get $a))
        (struct.new $spine (local.get $a) (local.get $sp))
      )
    )

    ;; Case 2: Indirection cell -> dereference & tail-recurse
    (block $not_ind
      (block $is_ind (result (ref $ind))
        (drop (br_on_cast $is_ind (ref $node) (ref $ind) (local.get $n)))
        (br $not_ind)
      )
      (local.set $ind)
      (return_call $unwind
        (struct.get $ind $target (local.get $ind))
        (local.get $sp)
      )
    )

    ;; Case 3: Combinator atom -> tail-dispatch rule via typed return_call_ref!
    (block $not_comb
      (block $is_comb (result (ref $comb))
        (drop (br_on_cast $is_comb (ref $node) (ref $comb) (local.get $n)))
        (br $not_comb)
      )
      (local.set $c)
      (local.set $fn (table.get $rules (struct.get $comb $tag (local.get $c))))
      (return_call_ref $rule_fn
        (local.get $c)
        (local.get $sp)
        (ref.as_non_null (local.get $fn))
      )
    )

    ;; Case 4: Number ($num) or other WHNF -> return directly
    (local.get $n)
  )

  ;; Force a graph node to WHNF and extract its i31 integer payload
  (func $eval_int (param $n (ref $node)) (result i32)
    (local $whnf (ref $node))
    (local.set $whnf (call $unwind (local.get $n) (ref.null $spine)))
    (i31.get_s (struct.get $num $val (ref.cast (ref $num) (local.get $whnf))))
  )

  ;; ==========================================================================
  ;; Combinator Reduction Rules (all tail-calling $unwind via return_call!)
  ;; ==========================================================================

  ;; I x -> x
  (func $reduce_I (type $rule_fn) (param $c (ref $comb)) (param $sp (ref null $spine)) (result (ref $node))
    (local $s0 (ref $spine))
    (local $x (ref $node))
    (block $under
      (local.set $s0 (br_on_null $under (local.get $sp)))
      (global.set $steps (i32.add (global.get $steps) (i32.const 1)))
      (local.set $x (struct.get $app $arg (struct.get $spine $cell (local.get $s0))))
      (return_call $unwind (local.get $x) (struct.get $spine $next (local.get $s0)))
    )
    (call $spine_top (local.get $c) (local.get $sp))
  )

  ;; K x y -> x  (updates root App in-place to App(I, x) for graph sharing)
  (func $reduce_K (type $rule_fn) (param $c (ref $comb)) (param $sp (ref null $spine)) (result (ref $node))
    (local $s0 (ref $spine))
    (local $s1 (ref $spine))
    (local $x (ref $node))
    (local $root (ref $app))
    (block $under
      (local.set $s0 (br_on_null $under (local.get $sp)))
      (local.set $s1 (br_on_null $under (struct.get $spine $next (local.get $s0))))
      (global.set $steps (i32.add (global.get $steps) (i32.const 1)))
      (local.set $x (struct.get $app $arg (struct.get $spine $cell (local.get $s0))))
      (local.set $root (struct.get $spine $cell (local.get $s1)))
      (struct.set $app $fun (local.get $root) (global.get $C_I))
      (struct.set $app $arg (local.get $root) (local.get $x))
      (return_call $unwind (local.get $x) (struct.get $spine $next (local.get $s1)))
    )
    (call $spine_top (local.get $c) (local.get $sp))
  )

  ;; S f g x -> (f x) (g x)  (updates root App in-place to App(App(f,x), App(g,x)))
  (func $reduce_S (type $rule_fn) (param $c (ref $comb)) (param $sp (ref null $spine)) (result (ref $node))
    (local $s0 (ref $spine))
    (local $s1 (ref $spine))
    (local $s2 (ref $spine))
    (local $f (ref $node))
    (local $g (ref $node))
    (local $x (ref $node))
    (local $fx (ref $app))
    (local $gx (ref $app))
    (local $root (ref $app))
    (block $under
      (local.set $s0 (br_on_null $under (local.get $sp)))
      (local.set $s1 (br_on_null $under (struct.get $spine $next (local.get $s0))))
      (local.set $s2 (br_on_null $under (struct.get $spine $next (local.get $s1))))
      (global.set $steps (i32.add (global.get $steps) (i32.const 1)))
      (local.set $f (struct.get $app $arg (struct.get $spine $cell (local.get $s0))))
      (local.set $g (struct.get $app $arg (struct.get $spine $cell (local.get $s1))))
      (local.set $x (struct.get $app $arg (struct.get $spine $cell (local.get $s2))))
      (local.set $root (struct.get $spine $cell (local.get $s2)))
      (local.set $fx (struct.new $app (local.get $f) (local.get $x)))
      (local.set $gx (struct.new $app (local.get $g) (local.get $x)))
      (struct.set $app $fun (local.get $root) (local.get $fx))
      (struct.set $app $arg (local.get $root) (local.get $gx))
      (return_call $unwind
        (local.get $fx)
        (struct.new $spine (local.get $root) (struct.get $spine $next (local.get $s2)))
      )
    )
    (call $spine_top (local.get $c) (local.get $sp))
  )

  ;; B f g x -> f (g x)  (composition combinator)
  (func $reduce_B (type $rule_fn) (param $c (ref $comb)) (param $sp (ref null $spine)) (result (ref $node))
    (local $s0 (ref $spine))
    (local $s1 (ref $spine))
    (local $s2 (ref $spine))
    (local $f (ref $node))
    (local $g (ref $node))
    (local $x (ref $node))
    (local $gx (ref $app))
    (local $root (ref $app))
    (block $under
      (local.set $s0 (br_on_null $under (local.get $sp)))
      (local.set $s1 (br_on_null $under (struct.get $spine $next (local.get $s0))))
      (local.set $s2 (br_on_null $under (struct.get $spine $next (local.get $s1))))
      (global.set $steps (i32.add (global.get $steps) (i32.const 1)))
      (local.set $f (struct.get $app $arg (struct.get $spine $cell (local.get $s0))))
      (local.set $g (struct.get $app $arg (struct.get $spine $cell (local.get $s1))))
      (local.set $x (struct.get $app $arg (struct.get $spine $cell (local.get $s2))))
      (local.set $root (struct.get $spine $cell (local.get $s2)))
      (local.set $gx (struct.new $app (local.get $g) (local.get $x)))
      (struct.set $app $fun (local.get $root) (local.get $f))
      (struct.set $app $arg (local.get $root) (local.get $gx))
      (return_call $unwind
        (local.get $f)
        (struct.new $spine (local.get $root) (struct.get $spine $next (local.get $s2)))
      )
    )
    (call $spine_top (local.get $c) (local.get $sp))
  )

  ;; C f g x -> (f x) g  (flip combinator)
  (func $reduce_C (type $rule_fn) (param $c (ref $comb)) (param $sp (ref null $spine)) (result (ref $node))
    (local $s0 (ref $spine))
    (local $s1 (ref $spine))
    (local $s2 (ref $spine))
    (local $f (ref $node))
    (local $g (ref $node))
    (local $x (ref $node))
    (local $fx (ref $app))
    (local $root (ref $app))
    (block $under
      (local.set $s0 (br_on_null $under (local.get $sp)))
      (local.set $s1 (br_on_null $under (struct.get $spine $next (local.get $s0))))
      (local.set $s2 (br_on_null $under (struct.get $spine $next (local.get $s1))))
      (global.set $steps (i32.add (global.get $steps) (i32.const 1)))
      (local.set $f (struct.get $app $arg (struct.get $spine $cell (local.get $s0))))
      (local.set $g (struct.get $app $arg (struct.get $spine $cell (local.get $s1))))
      (local.set $x (struct.get $app $arg (struct.get $spine $cell (local.get $s2))))
      (local.set $root (struct.get $spine $cell (local.get $s2)))
      (local.set $fx (struct.new $app (local.get $f) (local.get $x)))
      (struct.set $app $fun (local.get $root) (local.get $fx))
      (struct.set $app $arg (local.get $root) (local.get $g))
      (return_call $unwind
        (local.get $fx)
        (struct.new $spine (local.get $root) (struct.get $spine $next (local.get $s2)))
      )
    )
    (call $spine_top (local.get $c) (local.get $sp))
  )

  ;; Y f -> cyclic knot (root = App(f, root))
  (func $reduce_Y (type $rule_fn) (param $c (ref $comb)) (param $sp (ref null $spine)) (result (ref $node))
    (local $s0 (ref $spine))
    (local $f (ref $node))
    (local $root (ref $app))
    (block $under
      (local.set $s0 (br_on_null $under (local.get $sp)))
      (global.set $steps (i32.add (global.get $steps) (i32.const 1)))
      (local.set $root (struct.get $spine $cell (local.get $s0)))
      (local.set $f (struct.get $app $arg (local.get $root)))
      (struct.set $app $fun (local.get $root) (local.get $f))
      (struct.set $app $arg (local.get $root) (local.get $root))
      (return_call $unwind
        (local.get $f)
        (struct.new $spine (local.get $root) (struct.get $spine $next (local.get $s0)))
      )
    )
    (call $spine_top (local.get $c) (local.get $sp))
  )

  ;; ADD x y -> num(x + y)
  (func $reduce_ADD (type $rule_fn) (param $c (ref $comb)) (param $sp (ref null $spine)) (result (ref $node))
    (local $s0 (ref $spine))
    (local $s1 (ref $spine))
    (local $vx i32)
    (local $vy i32)
    (local $res (ref $num))
    (local $root (ref $app))
    (block $under
      (local.set $s0 (br_on_null $under (local.get $sp)))
      (local.set $s1 (br_on_null $under (struct.get $spine $next (local.get $s0))))
      (global.set $steps (i32.add (global.get $steps) (i32.const 1)))
      (local.set $vx (call $eval_int (struct.get $app $arg (struct.get $spine $cell (local.get $s0)))))
      (local.set $vy (call $eval_int (struct.get $app $arg (struct.get $spine $cell (local.get $s1)))))
      (local.set $res (struct.new $num (ref.i31 (i32.add (local.get $vx) (local.get $vy)))))
      (local.set $root (struct.get $spine $cell (local.get $s1)))
      (struct.set $app $fun (local.get $root) (global.get $C_I))
      (struct.set $app $arg (local.get $root) (struct.new $ind (local.get $res)))
      (return_call $unwind (local.get $res) (struct.get $spine $next (local.get $s1)))
    )
    (call $spine_top (local.get $c) (local.get $sp))
  )

  ;; SUB x y -> num(x - y)
  (func $reduce_SUB (type $rule_fn) (param $c (ref $comb)) (param $sp (ref null $spine)) (result (ref $node))
    (local $s0 (ref $spine))
    (local $s1 (ref $spine))
    (local $vx i32)
    (local $vy i32)
    (local $res (ref $num))
    (local $root (ref $app))
    (block $under
      (local.set $s0 (br_on_null $under (local.get $sp)))
      (local.set $s1 (br_on_null $under (struct.get $spine $next (local.get $s0))))
      (global.set $steps (i32.add (global.get $steps) (i32.const 1)))
      (local.set $vx (call $eval_int (struct.get $app $arg (struct.get $spine $cell (local.get $s0)))))
      (local.set $vy (call $eval_int (struct.get $app $arg (struct.get $spine $cell (local.get $s1)))))
      (local.set $res (struct.new $num (ref.i31 (i32.sub (local.get $vx) (local.get $vy)))))
      (local.set $root (struct.get $spine $cell (local.get $s1)))
      (struct.set $app $fun (local.get $root) (global.get $C_I))
      (struct.set $app $arg (local.get $root) (struct.new $ind (local.get $res)))
      (return_call $unwind (local.get $res) (struct.get $spine $next (local.get $s1)))
    )
    (call $spine_top (local.get $c) (local.get $sp))
  )

  ;; MUL x y -> num(x * y)
  (func $reduce_MUL (type $rule_fn) (param $c (ref $comb)) (param $sp (ref null $spine)) (result (ref $node))
    (local $s0 (ref $spine))
    (local $s1 (ref $spine))
    (local $vx i32)
    (local $vy i32)
    (local $res (ref $num))
    (local $root (ref $app))
    (block $under
      (local.set $s0 (br_on_null $under (local.get $sp)))
      (local.set $s1 (br_on_null $under (struct.get $spine $next (local.get $s0))))
      (global.set $steps (i32.add (global.get $steps) (i32.const 1)))
      (local.set $vx (call $eval_int (struct.get $app $arg (struct.get $spine $cell (local.get $s0)))))
      (local.set $vy (call $eval_int (struct.get $app $arg (struct.get $spine $cell (local.get $s1)))))
      (local.set $res (struct.new $num (ref.i31 (i32.mul (local.get $vx) (local.get $vy)))))
      (local.set $root (struct.get $spine $cell (local.get $s1)))
      (struct.set $app $fun (local.get $root) (global.get $C_I))
      (struct.set $app $arg (local.get $root) (struct.new $ind (local.get $res)))
      (return_call $unwind (local.get $res) (struct.get $spine $next (local.get $s1)))
    )
    (call $spine_top (local.get $c) (local.get $sp))
  )

  ;; IFZ c t e -> if c == 0 then t else e
  (func $reduce_IFZ (type $rule_fn) (param $c (ref $comb)) (param $sp (ref null $spine)) (result (ref $node))
    (local $s0 (ref $spine))
    (local $s1 (ref $spine))
    (local $s2 (ref $spine))
    (local $cond i32)
    (local $branch (ref $node))
    (local $root (ref $app))
    (block $under
      (local.set $s0 (br_on_null $under (local.get $sp)))
      (local.set $s1 (br_on_null $under (struct.get $spine $next (local.get $s0))))
      (local.set $s2 (br_on_null $under (struct.get $spine $next (local.get $s1))))
      (global.set $steps (i32.add (global.get $steps) (i32.const 1)))
      (local.set $cond (call $eval_int (struct.get $app $arg (struct.get $spine $cell (local.get $s0)))))
      (if (i32.eqz (local.get $cond))
        (then (local.set $branch (struct.get $app $arg (struct.get $spine $cell (local.get $s1)))))
        (else (local.set $branch (struct.get $app $arg (struct.get $spine $cell (local.get $s2)))))
      )
      (local.set $root (struct.get $spine $cell (local.get $s2)))
      (struct.set $app $fun (local.get $root) (global.get $C_I))
      (struct.set $app $arg (local.get $root) (local.get $branch))
      (return_call $unwind (local.get $branch) (struct.get $spine $next (local.get $s2)))
    )
    (call $spine_top (local.get $c) (local.get $sp))
  )

  ;; SUCC x -> num(x + 1)
  (func $reduce_SUCC (type $rule_fn) (param $c (ref $comb)) (param $sp (ref null $spine)) (result (ref $node))
    (local $s0 (ref $spine))
    (local $vx i32)
    (local $res (ref $num))
    (local $root (ref $app))
    (block $under
      (local.set $s0 (br_on_null $under (local.get $sp)))
      (global.set $steps (i32.add (global.get $steps) (i32.const 1)))
      (local.set $vx (call $eval_int (struct.get $app $arg (struct.get $spine $cell (local.get $s0)))))
      (local.set $res (struct.new $num (ref.i31 (i32.add (local.get $vx) (i32.const 1)))))
      (local.set $root (struct.get $spine $cell (local.get $s0)))
      (struct.set $app $fun (local.get $root) (global.get $C_I))
      (struct.set $app $arg (local.get $root) (local.get $res))
      (return_call $unwind (local.get $res) (struct.get $spine $next (local.get $s0)))
    )
    (call $spine_top (local.get $c) (local.get $sp))
  )

  ;; ==========================================================================
  ;; Turner Bracket-Abstraction Compiler (Lambda AST -> SKI/BC Graph)
  ;; ==========================================================================

  (func $occurs_free (param $id i32) (param $g (ref $node)) (result i32)
    (local $v (ref $fvar))
    (local $a (ref $app))
    (block $not_fvar
      (block $is_fvar (result (ref $fvar))
        (drop (br_on_cast $is_fvar (ref $node) (ref $fvar) (local.get $g)))
        (br $not_fvar)
      )
      (local.set $v)
      (return (i32.eq (struct.get $fvar $id (local.get $v)) (local.get $id)))
    )
    (block $not_app
      (block $is_app (result (ref $app))
        (drop (br_on_cast $is_app (ref $node) (ref $app) (local.get $g)))
        (br $not_app)
      )
      (local.set $a)
      (if (call $occurs_free (local.get $id) (struct.get $app $fun (local.get $a)))
        (then (return (i32.const 1)))
      )
      (return_call $occurs_free (local.get $id) (struct.get $app $arg (local.get $a)))
    )
    (i32.const 0)
  )

  (func $abstract (param $id i32) (param $g (ref $node)) (result (ref $node))
    (local $v (ref $fvar))
    (local $a (ref $app))
    (local $f (ref $node))
    (local $arg (ref $node))
    (local $ff i32)
    (local $fa i32)

    ;; Rule 1: [x] x = I
    (block $not_fvar
      (block $is_fvar (result (ref $fvar))
        (drop (br_on_cast $is_fvar (ref $node) (ref $fvar) (local.get $g)))
        (br $not_fvar)
      )
      (local.set $v)
      (if (i32.eq (struct.get $fvar $id (local.get $v)) (local.get $id))
        (then (return (global.get $C_I)))
      )
      (return (struct.new $app (global.get $C_K) (local.get $g)))
    )

    ;; Rule 2: [x] (f a) with eta, S, B, C, K rules
    (block $not_app
      (block $is_app (result (ref $app))
        (drop (br_on_cast $is_app (ref $node) (ref $app) (local.get $g)))
        (br $not_app)
      )
      (local.set $a)
      (local.set $f (struct.get $app $fun (local.get $a)))
      (local.set $arg (struct.get $app $arg (local.get $a)))
      (local.set $ff (call $occurs_free (local.get $id) (local.get $f)))
      (local.set $fa (call $occurs_free (local.get $id) (local.get $arg)))

      ;; Neither contains x -> K (f a)
      (if (i32.eqz (i32.or (local.get $ff) (local.get $fa)))
        (then (return (struct.new $app (global.get $C_K) (local.get $g))))
      )

      ;; Eta-reduction: [x] (f x) = f when x not free in f
      (if (i32.eqz (local.get $ff))
        (then
          (block $not_eta
            (block $is_eta (result (ref $fvar))
              (drop (br_on_cast $is_eta (ref $node) (ref $fvar) (local.get $arg)))
              (br $not_eta)
            )
            (local.set $v)
            (if (i32.eq (struct.get $fvar $id (local.get $v)) (local.get $id))
              (then (return (local.get $f)))
            )
          )
          ;; B rule: x only in arg -> B f ([x] arg)
          (return
            (struct.new $app
              (struct.new $app (global.get $C_B) (local.get $f))
              (call $abstract (local.get $id) (local.get $arg))
            )
          )
        )
      )

      ;; C rule: x only in fun -> C ([x] f) arg
      (if (i32.eqz (local.get $fa))
        (then
          (return
            (struct.new $app
              (struct.new $app (global.get $C_C) (call $abstract (local.get $id) (local.get $f)))
              (local.get $arg)
            )
          )
        )
      )

      ;; S rule: x in both fun and arg -> S ([x] f) ([x] arg)
      (return
        (struct.new $app
          (struct.new $app (global.get $C_S) (call $abstract (local.get $id) (local.get $f)))
          (call $abstract (local.get $id) (local.get $arg))
        )
      )
    )

    ;; Constant atom/number -> K g
    (struct.new $app (global.get $C_K) (local.get $g))
  )

  (func $compile (param $e (ref $lam)) (result (ref $node))
    (local $lv (ref $lvar))
    (local $la (ref $labs))
    (local $lp (ref $lapp))
    (local $ln (ref $lnum))
    (local $pr (ref $lprim))
    (local $tag i32)

    (block $not_var
      (block $is_var (result (ref $lvar))
        (drop (br_on_cast $is_var (ref $lam) (ref $lvar) (local.get $e)))
        (br $not_var)
      )
      (local.set $lv)
      (return (struct.new $fvar (struct.get $lvar $id (local.get $lv))))
    )

    (block $not_abs
      (block $is_abs (result (ref $labs))
        (drop (br_on_cast $is_abs (ref $lam) (ref $labs) (local.get $e)))
        (br $not_abs)
      )
      (local.set $la)
      (return_call $abstract
        (struct.get $labs $param (local.get $la))
        (call $compile (struct.get $labs $body (local.get $la)))
      )
    )

    (block $not_app
      (block $is_app (result (ref $lapp))
        (drop (br_on_cast $is_app (ref $lam) (ref $lapp) (local.get $e)))
        (br $not_app)
      )
      (local.set $lp)
      (return
        (struct.new $app
          (call $compile (struct.get $lapp $fun (local.get $lp)))
          (call $compile (struct.get $lapp $arg (local.get $lp)))
        )
      )
    )

    (block $not_num
      (block $is_num (result (ref $lnum))
        (drop (br_on_cast $is_num (ref $lam) (ref $lnum) (local.get $e)))
        (br $not_num)
      )
      (local.set $ln)
      (return (struct.new $num (struct.get $lnum $val (local.get $ln))))
    )

    (local.set $pr (ref.cast (ref $lprim) (local.get $e)))
    (local.set $tag (struct.get $lprim $tag (local.get $pr)))
    (if (i32.eq (local.get $tag) (i32.const 5))  (then (return (global.get $C_Y))))
    (if (i32.eq (local.get $tag) (i32.const 6))  (then (return (global.get $C_ADD))))
    (if (i32.eq (local.get $tag) (i32.const 7))  (then (return (global.get $C_SUB))))
    (if (i32.eq (local.get $tag) (i32.const 8))  (then (return (global.get $C_MUL))))
    (if (i32.eq (local.get $tag) (i32.const 9))  (then (return (global.get $C_IFZ))))
    (if (i32.eq (local.get $tag) (i32.const 10)) (then (return (global.get $C_SUCC))))
    (global.get $C_I)
  )

  ;; ==========================================================================
  ;; Lambda AST Builders (Church numerals, combinators, recursive functions)
  ;; ==========================================================================
  (func $var (param $id i32) (result (ref $lam))
    (struct.new $lvar (local.get $id))
  )
  (func $abs (param $id i32) (param $body (ref $lam)) (result (ref $lam))
    (struct.new $labs (local.get $id) (local.get $body))
  )
  (func $app2 (param $f (ref $lam)) (param $a (ref $lam)) (result (ref $lam))
    (struct.new $lapp (local.get $f) (local.get $a))
  )
  (func $app3 (param $f (ref $lam)) (param $a (ref $lam)) (param $b (ref $lam)) (result (ref $lam))
    (struct.new $lapp (struct.new $lapp (local.get $f) (local.get $a)) (local.get $b))
  )
  (func $app4 (param $f (ref $lam)) (param $a (ref $lam)) (param $b (ref $lam)) (param $c (ref $lam)) (result (ref $lam))
    (struct.new $lapp (call $app3 (local.get $f) (local.get $a) (local.get $b)) (local.get $c))
  )
  (func $num (param $v i32) (result (ref $lam))
    (struct.new $lnum (ref.i31 (local.get $v)))
  )
  (func $prim (param $t i32) (result (ref $lam))
    (struct.new $lprim (local.get $t))
  )

  ;; Church numeral n = \f. \x. f^n x  (f=1, x=2)
  (func $church (param $n i32) (result (ref $lam))
    (local $body (ref $lam))
    (local $i i32)
    (local.set $body (call $var (i32.const 2)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $i) (local.get $n)))
        (local.set $body (call $app2 (call $var (i32.const 1)) (local.get $body)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (call $abs (i32.const 1) (call $abs (i32.const 2) (local.get $body)))
  )

  ;; Church PLUS = \m.\n.\f.\x. m f (n f x)
  (func $lam_plus (result (ref $lam))
    (call $abs (i32.const 10)
      (call $abs (i32.const 11)
        (call $abs (i32.const 1)
          (call $abs (i32.const 2)
            (call $app3
              (call $var (i32.const 10))
              (call $var (i32.const 1))
              (call $app3 (call $var (i32.const 11)) (call $var (i32.const 1)) (call $var (i32.const 2)))
            )
          )
        )
      )
    )
  )

  ;; Church MULT = \m.\n.\f. m (n f)
  (func $lam_mult (result (ref $lam))
    (call $abs (i32.const 10)
      (call $abs (i32.const 11)
        (call $abs (i32.const 1)
          (call $app2
            (call $var (i32.const 10))
            (call $app2 (call $var (i32.const 11)) (call $var (i32.const 1)))
          )
        )
      )
    )
  )

  ;; Church POW = \b.\e. e b
  (func $lam_pow (result (ref $lam))
    (call $abs (i32.const 10)
      (call $abs (i32.const 11)
        (call $app2 (call $var (i32.const 11)) (call $var (i32.const 10)))
      )
    )
  )

  ;; Church PAIR = \x.\y.\p. p x y
  (func $lam_pair (result (ref $lam))
    (call $abs (i32.const 20)
      (call $abs (i32.const 21)
        (call $abs (i32.const 22)
          (call $app3 (call $var (i32.const 22)) (call $var (i32.const 20)) (call $var (i32.const 21)))
        )
      )
    )
  )

  ;; Church FST = \p. p (\x.\y. x), SND = \p. p (\x.\y. y)
  (func $lam_fst (result (ref $lam))
    (call $abs (i32.const 22)
      (call $app2 (call $var (i32.const 22))
        (call $abs (i32.const 20) (call $abs (i32.const 21) (call $var (i32.const 20))))
      )
    )
  )
  (func $lam_snd (result (ref $lam))
    (call $abs (i32.const 22)
      (call $app2 (call $var (i32.const 22))
        (call $abs (i32.const 20) (call $abs (i32.const 21) (call $var (i32.const 21))))
      )
    )
  )

  ;; Y-combinator factorial: Y (\f.\n. IFZ n 1 (MUL n (f (SUB n 1))))
  (func $lam_fact (result (ref $lam))
    (call $app2 (call $prim (i32.const 5))
      (call $abs (i32.const 1)
        (call $abs (i32.const 2)
          (call $app4 (call $prim (i32.const 9))
            (call $var (i32.const 2))
            (call $num (i32.const 1))
            (call $app3 (call $prim (i32.const 8))
              (call $var (i32.const 2))
              (call $app2 (call $var (i32.const 1))
                (call $app3 (call $prim (i32.const 7)) (call $var (i32.const 2)) (call $num (i32.const 1)))
              )
            )
          )
        )
      )
    )
  )

  ;; Y-combinator recursive fib: Y (\f.\n. IFZ n 0 (IFZ (SUB n 1) 1 (ADD (f (SUB n 1)) (f (SUB n 2)))))
  (func $lam_fib (result (ref $lam))
    (call $app2 (call $prim (i32.const 5))
      (call $abs (i32.const 1)
        (call $abs (i32.const 2)
          (call $app4 (call $prim (i32.const 9))
            (call $var (i32.const 2))
            (call $num (i32.const 0))
            (call $app4 (call $prim (i32.const 9))
              (call $app3 (call $prim (i32.const 7)) (call $var (i32.const 2)) (call $num (i32.const 1)))
              (call $num (i32.const 1))
              (call $app3 (call $prim (i32.const 6))
                (call $app2 (call $var (i32.const 1))
                  (call $app3 (call $prim (i32.const 7)) (call $var (i32.const 2)) (call $num (i32.const 1)))
                )
                (call $app2 (call $var (i32.const 1))
                  (call $app3 (call $prim (i32.const 7)) (call $var (i32.const 2)) (call $num (i32.const 2)))
                )
              )
            )
          )
        )
      )
    )
  )

  ;; Y-combinator sum of squares: Y (\f.\n. IFZ n 0 (ADD (MUL n n) (f (SUB n 1))))
  (func $lam_sumsq (result (ref $lam))
    (call $app2 (call $prim (i32.const 5))
      (call $abs (i32.const 1)
        (call $abs (i32.const 2)
          (call $app4 (call $prim (i32.const 9))
            (call $var (i32.const 2))
            (call $num (i32.const 0))
            (call $app3 (call $prim (i32.const 6))
              (call $app3 (call $prim (i32.const 8)) (call $var (i32.const 2)) (call $var (i32.const 2)))
              (call $app2 (call $var (i32.const 1))
                (call $app3 (call $prim (i32.const 7)) (call $var (i32.const 2)) (call $num (i32.const 1)))
              )
            )
          )
        )
      )
    )
  )

  ;; Call-by-need sharing tower: depth nested (\x. ADD x x) applications
  ;; Without in-place sharing this takes O(2^depth); with graph sharing it takes O(depth)!
  (func $lam_shared_tower (param $depth i32) (param $seed i32) (result (ref $lam))
    (local $e (ref $lam))
    (local $i i32)
    (local.set $e (call $num (local.get $seed)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $i) (local.get $depth)))
        (local.set $e
          (call $app2
            (call $abs (i32.const 30)
              (call $app3 (call $prim (i32.const 6)) (call $var (i32.const 30)) (call $var (i32.const 30)))
            )
            (local.get $e)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $e)
  )

  ;; Mix a value into FNV-1a 32-bit checksum
  (func $mix (param $h i32) (param $v i32) (result i32)
    (i32.mul (i32.xor (local.get $h) (local.get $v)) (i32.const 16777619))
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure & Idempotent)
  ;; ==========================================================================
  (func (export "benchmark") (result i32)
    (local $h i32)
    (local $r i32)
    (local $i i32)
    (local $val i32)
    (local $ski_fact (ref $node))
    (local $ski_fib (ref $node))
    (local $ski_sumsq (ref $node))
    (local $ski_plus (ref $node))
    (local $ski_mult (ref $node))
    (local $ski_pow (ref $node))
    (local $ski_step (ref $node))
    (local $ski_pair (ref $node))
    (local $ski_fst (ref $node))
    (local $expr (ref $node))
    (local $step_lam (ref $lam))

    ;; Reset reduction counter for strict idempotence
    (global.set $steps (i32.const 0))
    (local.set $h (i32.const -2128831035)) ;; FNV-1a offset basis 2166136261

    ;; Compile reusable lambda definitions into SKI/BC combinator graphs
    (local.set $ski_fact  (call $compile (call $lam_fact)))
    (local.set $ski_fib   (call $compile (call $lam_fib)))
    (local.set $ski_sumsq (call $compile (call $lam_sumsq)))
    (local.set $ski_plus  (call $compile (call $lam_plus)))
    (local.set $ski_mult  (call $compile (call $lam_mult)))
    (local.set $ski_pow   (call $compile (call $lam_pow)))
    (local.set $ski_pair  (call $compile (call $lam_pair)))
    (local.set $ski_fst   (call $compile (call $lam_fst)))

    ;; Fibonacci pair stepper: \p. PAIR (SND p) (ADD (FST p) (SND p))
    (local.set $step_lam
      (call $abs (i32.const 40)
        (call $app3 (call $lam_pair)
          (call $app2 (call $lam_snd) (call $var (i32.const 40)))
          (call $app3 (call $prim (i32.const 6))
            (call $app2 (call $lam_fst) (call $var (i32.const 40)))
            (call $app2 (call $lam_snd) (call $var (i32.const 40)))
          )
        )
      )
    )
    (local.set $ski_step (call $compile (local.get $step_lam)))

    ;; Run 8 deterministic rounds exercising every reduction path
    (local.set $r (i32.const 0))
    (block $rounds_done
      (loop $round_lp
        (br_if $rounds_done (i32.ge_s (local.get $r) (i32.const 8)))

        ;; 1. Church arithmetic: ((MULT (PLUS C(3+r%4) C(4+r%3)) C(5)) SUCC 0)
        (local.set $expr
          (struct.new $app
            (struct.new $app
              (struct.new $app
                (struct.new $app
                  (local.get $ski_mult)
                  (struct.new $app
                    (struct.new $app
                      (local.get $ski_plus)
                      (call $compile (call $church (i32.add (i32.const 3) (i32.and (local.get $r) (i32.const 3)))))
                    )
                    (call $compile (call $church (i32.add (i32.const 4) (i32.rem_u (local.get $r) (i32.const 3)))))
                  )
                )
                (call $compile (call $church (i32.const 5)))
              )
              (global.get $C_SUCC)
            )
            (struct.new $num (ref.i31 (i32.const 0)))
          )
        )
        (local.set $val (call $eval_int (local.get $expr)))
        (local.set $h (call $mix (local.get $h) (local.get $val)))

        ;; 2. Church exponentiation: (POW C3 C(4 + r%3)) SUCC 0
        (local.set $expr
          (struct.new $app
            (struct.new $app
              (struct.new $app
                (struct.new $app
                  (local.get $ski_pow)
                  (call $compile (call $church (i32.const 3)))
                )
                (call $compile (call $church (i32.add (i32.const 4) (i32.rem_u (local.get $r) (i32.const 3)))))
              )
              (global.get $C_SUCC)
            )
            (struct.new $num (ref.i31 (i32.const 0)))
          )
        )
        (local.set $val (call $eval_int (local.get $expr)))
        (local.set $h (call $mix (local.get $h) (local.get $val)))

        ;; 3. Y-combinator factorial sweep (n = 5..12)
        (local.set $val
          (call $eval_int
            (struct.new $app
              (local.get $ski_fact)
              (struct.new $num (ref.i31 (i32.add (i32.const 5) (local.get $r))))
            )
          )
        )
        (local.set $h (call $mix (local.get $h) (local.get $val)))

        ;; 4. Y-combinator recursive Fibonacci (n = 11..18)
        (local.set $val
          (call $eval_int
            (struct.new $app
              (local.get $ski_fib)
              (struct.new $num (ref.i31 (i32.add (i32.const 11) (local.get $r))))
            )
          )
        )
        (local.set $h (call $mix (local.get $h) (local.get $val)))

        ;; 5. Y-combinator sum of squares (n = 40 + r*10)
        (local.set $val
          (call $eval_int
            (struct.new $app
              (local.get $ski_sumsq)
              (struct.new $num (ref.i31 (i32.add (i32.const 40) (i32.mul (local.get $r) (i32.const 10)))))
            )
          )
        )
        (local.set $h (call $mix (local.get $h) (local.get $val)))

        ;; 6. Church Pair iterative Fibonacci: FST ((CHURCH (16 + r)) step (PAIR 0 1))
        (local.set $expr
          (struct.new $app
            (local.get $ski_fst)
            (struct.new $app
              (struct.new $app
                (call $compile (call $church (i32.add (i32.const 16) (local.get $r))))
                (local.get $ski_step)
              )
              (struct.new $app
                (struct.new $app
                  (local.get $ski_pair)
                  (struct.new $num (ref.i31 (i32.const 0)))
                )
                (struct.new $num (ref.i31 (i32.const 1)))
              )
            )
          )
        )
        (local.set $val (call $eval_int (local.get $expr)))
        (local.set $h (call $mix (local.get $h) (local.get $val)))

        ;; 7. Call-by-need sharing tower: depth=22 (2^22 * seed without exponential blowup!)
        (local.set $val
          (call $eval_int
            (call $compile (call $lam_shared_tower (i32.const 22) (i32.add (i32.const 3) (local.get $r))))
          )
        )
        (local.set $h (call $mix (local.get $h) (local.get $val)))

        (local.set $r (i32.add (local.get $r) (i32.const 1)))
        (br $round_lp)
      )
    )

    ;; Include exact total reduction step count in checksum
    (call $mix (local.get $h) (global.get $steps))
  )
)
