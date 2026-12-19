(module
  (import "env" "memory" (memory $m0 1))

  (rec
    (type $Node (sub (struct (field $tag i32))))
    ;; tag=1: IntNode
    (type $IntNode (sub final $Node (struct (field $tag i32) (field $val i64))))
    ;; tag=2: FunNode (supercombinator descriptor + typed function ref)
    (type $NodeArr (array (mut (ref null $Node))))
    (type $ScFn (func (param i32) (param (ref $NodeArr)) (param i32) (result (ref $Node))))
    (type $FunNode (sub final $Node (struct (field $tag i32) (field $sc_id i32) (field $arity i32) (field $fn (ref $ScFn)))))
    ;; tag=3: AppNode (mutable $ind for in-place graph rewriting!)
    (type $AppNode (sub final $Node (struct (field $tag i32) (field $fun (mut (ref $Node))) (field $arg (mut (ref $Node))) (field $ind (mut (ref null $Node))))))
    ;; tag=4: IndNode (mutable $target for letrec/UPDATE knot-tying)
    (type $IndNode (sub final $Node (struct (field $tag i32) (field $target (mut (ref $Node))))))
    ;; tag=5: ConsNode
    (type $ConsNode (sub final $Node (struct (field $tag i32) (field $head (ref $Node)) (field $tail (ref $Node)))))
    ;; tag=6: NilNode
    (type $NilNode (sub final $Node (struct (field $tag i32))))
  )

  (table $sc_tbl 2 (ref null $ScFn))

  ;; Linear memory layout of G-machine program header (passed to gm_eval_program):
  ;;   sc_table_ptr: array of u32 code_off (in bytes from code_base) + u32 arity (8 bytes per SC)
  ;;   code_ptr: array of 12-byte insns [u32 op, i32 a, i32 b]
  (global $g_sc_tbl (mut i32) (i32.const 0))
  (global $g_code_ptr (mut i32) (i32.const 0))
  (global $g_n_scs (mut i32) (i32.const 0))
  (global $g_globals (mut (ref null $NodeArr)) (ref.null $NodeArr))
  (global $g_redexes (mut i32) (i32.const 0))
  (global $g_updates (mut i32) (i32.const 0))
  (global $g_ind_hits (mut i32) (i32.const 0))

  ;; Opcodes:
  ;;   0 = RET_TOP (returns stack[sp - 1])
  ;;   1 = PUSHGLOBAL(sc_id)
  ;;   2 = PUSHINT(imm)
  ;;   3 = PUSH(offset)      ;; pushes stack[sp - 1 - offset]
  ;;   4 = MKAP              ;; pops f, x -> pushes AppNode(f, x, null)
  ;;   5 = UPDATE(n)         ;; pops top, rewrites stack[sp - 1 - n] in-place!
  ;;   6 = POP(n)
  ;;   7 = SLIDE(n)          ;; keeps top, drops n items beneath it
  ;;   8 = ALLOC(n)          ;; pushes n IndNode(Nil) placeholders
  ;;   9 = EVAL              ;; unwinds top to WHNF
  ;;  10 = ADD
  ;;  11 = SUB
  ;;  12 = MUL
  ;;  13 = DIV
  ;;  14 = EQ
  ;;  15 = LT
  ;;  16 = COND(then_pc, else_pc)
  ;;  17 = JMP(pc)
  ;;  18 = MKCONS
  ;;  19 = MKNIL
  ;;  20 = HEAD
  ;;  21 = TAIL
  ;;  22 = ISNIL
  ;;  23 = UNWIND            ;; tail-calls $unwind!
  ;;  24 = PUSHARG(n)        ;; extracts argument n from spine AppNode stack[sp - 1 - n]

  (func $deref_ind (param $n (ref $Node)) (result (ref $Node))
    (local $app (ref $AppNode))
    (local $ind (ref $IndNode))
    (local $nxt (ref null $Node))
    (block $loop_exit
      (loop $lp
        (block $not_app
          (block $is_app (result (ref $AppNode))
            (drop (br_on_cast $is_app (ref $Node) (ref $AppNode) (local.get $n)))
            (br $not_app)
          )
          (local.set $app)
          (local.set $nxt (struct.get $AppNode $ind (local.get $app)))
          (if (ref.is_null (local.get $nxt)) (then (br $loop_exit)))
          (global.set $g_ind_hits (i32.add (global.get $g_ind_hits) (i32.const 1)))
          (local.set $n (ref.as_non_null (local.get $nxt)))
          (br $lp)
        )
        (block $not_ind
          (block $is_ind (result (ref $IndNode))
            (drop (br_on_cast $is_ind (ref $Node) (ref $IndNode) (local.get $n)))
            (br $not_ind)
          )
          (local.set $ind)
          (global.set $g_ind_hits (i32.add (global.get $g_ind_hits) (i32.const 1)))
          (local.set $n (struct.get $IndNode $target (local.get $ind)))
          (br $lp)
        )
        (br $loop_exit)
      )
    )
    (local.get $n)
  )

  ;; Tail-recursive G-machine UNWIND: walks left spine of AppNodes, then tail-calls Supercombinator via call_ref!
  (func $unwind (param $stack (ref $NodeArr)) (param $sp i32) (result (ref $Node))
    (local $top (ref $Node))
    (local $app (ref $AppNode))
    (local $fun (ref $FunNode))
    (local $ind (ref $IndNode))
    (local $nxt (ref null $Node))
    (local $arity i32)
    (local $sc_id i32)
    (local $code_pc i32)
    (local $i i32)
    (local $cur_app (ref $AppNode))

    (local.set $top (ref.as_non_null (array.get $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.const 1)))))

    ;; Follow in-place $AppNode indirection if already reduced
    (block $not_app
      (block $is_app (result (ref $AppNode))
        (drop (br_on_cast $is_app (ref $Node) (ref $AppNode) (local.get $top)))
        (br $not_app)
      )
      (local.set $app)
      (local.set $nxt (struct.get $AppNode $ind (local.get $app)))
      (if (i32.eqz (ref.is_null (local.get $nxt)))
        (then
          (global.set $g_ind_hits (i32.add (global.get $g_ind_hits) (i32.const 1)))
          (array.set $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.const 1)) (ref.as_non_null (local.get $nxt)))
          (return_call $unwind (local.get $stack) (local.get $sp))
        )
      )
      ;; Push $fun onto stack and tail-call $unwind
      (array.set $NodeArr (local.get $stack) (local.get $sp) (struct.get $AppNode $fun (local.get $app)))
      (return_call $unwind (local.get $stack) (i32.add (local.get $sp) (i32.const 1)))
    )

    ;; Follow $IndNode indirection
    (block $not_ind
      (block $is_ind (result (ref $IndNode))
        (drop (br_on_cast $is_ind (ref $Node) (ref $IndNode) (local.get $top)))
        (br $not_ind)
      )
      (local.set $ind)
      (global.set $g_ind_hits (i32.add (global.get $g_ind_hits) (i32.const 1)))
      (array.set $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.const 1)) (struct.get $IndNode $target (local.get $ind)))
      (return_call $unwind (local.get $stack) (local.get $sp))
    )

    ;; FunNode: check arity against spine depth (sp - 1)
    (block $not_fun
      (block $is_fun (result (ref $FunNode))
        (drop (br_on_cast $is_fun (ref $Node) (ref $FunNode) (local.get $top)))
        (br $not_fun)
      )
      (local.set $fun)
      (local.set $arity (struct.get $FunNode $arity (local.get $fun)))
      ;; Wait: stack has [..., root_app, ..., top_app, FunNode] at sp-1.
      ;; If sp - 1 < arity, return partial application (under-saturated WHNF)
      (if (i32.lt_s (i32.sub (local.get $sp) (i32.const 1)) (local.get $arity))
        (then
          ;; Slide back to root of spine (stack[0]) or bottom app
          (return (ref.as_non_null (array.get $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.const 1)))))
        )
      )
      ;; Rearrange spine on stack:
      ;; Keep root AppNode at stack[sp - 1 - arity] so UPDATE(arity) rewrites it in place!
      ;; Wait: currently stack[sp - 1] = FunNode, stack[sp - 2] = App1 (arg0), ..., stack[sp - 1 - arity] = App_arity (arg_{arity-1}).
      ;; Notice: App_k's $arg is argument k-1!
      ;; Let's replace stack[sp - 1] .. stack[sp - arity] with arg0 .. arg_{arity-1}
      ;; wait: we want stack[new_sp - 1] = arg0, stack[new_sp - 2] = arg1, ..., stack[new_sp - arity] = arg_{arity-1},
      ;; and stack[new_sp - 1 - arity] = App_arity (the root redex node to UPDATE)!
      ;; Check: sp - 1 - arity is ALREADY App_arity!!
      ;; Wait: if arity == 0, stack[sp - 1] is FunNode (root redex is FunNode itself, UPDATE(0) is no-op or pops FunNode).
      (if (i32.gt_s (local.get $arity) (i32.const 0))
        (then
          ;; Save args into slots sp - 1, sp - 2, ..., sp - arity?
          ;; careful: App_1 is at sp - 2, App_arity is at sp - 1 - arity.
          ;; Read from bottom (App_1 at sp-2) up or store into temporary?
          ;; Notice: App_1 is at sp - 2 -> its arg goes to sp - 1 (which holds FunNode, safe!).
          ;; App_2 is at sp - 3 -> its arg goes to sp - 2 (App_1 already read!).
          ;; ... App_arity is at sp - 1 - arity -> its arg goes to sp - arity (App_{arity-1} already read!).
          ;; And App_arity at sp - 1 - arity stays untouched as the redex root!
          (local.set $i (i32.const 0))
          (block $ad
            (loop $al
              (br_if $ad (i32.ge_u (local.get $i) (local.get $arity)))
              (local.set $cur_app (ref.cast (ref $AppNode)
                (ref.as_non_null (array.get $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.add (i32.const 2) (local.get $i)))))))
              (array.set $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.add (i32.const 1) (local.get $i)))
                (struct.get $AppNode $arg (local.get $cur_app)))
              (local.set $i (i32.add (local.get $i) (i32.const 1)))
              (br $al)
            )
          )
        )
        (else
          ;; arity == 0: keep FunNode at stack[sp-1] as dummy update target
        )
      )
      (global.set $g_redexes (i32.add (global.get $g_redexes) (i32.const 1)))
      (local.set $sc_id (struct.get $FunNode $sc_id (local.get $fun)))
      (local.set $code_pc (i32.load (i32.add (global.get $g_sc_tbl) (i32.shl (local.get $sc_id) (i32.const 3)))))
      ;; Tail-call supercombinator bytecode via typed function reference!
      (return_call_ref $ScFn (local.get $code_pc) (local.get $stack) (local.get $sp) (struct.get $FunNode $fn (local.get $fun)))
    )

    ;; Otherwise (IntNode, ConsNode, NilNode): already in WHNF!
    (local.get $top)
  )

  ;; Execute G-machine supercombinator bytecode starting at $pc via tail-calls!
  (func $exec_bc (type $ScFn) (param $pc i32) (param $stack (ref $NodeArr)) (param $sp i32) (result (ref $Node))
    (local $addr i32)
    (local $op i32)
    (local $a i32)
    (local $b i32)
    (local $n1 (ref $Node))
    (local $n2 (ref $Node))
    (local $x i64)
    (local $y i64)
    (local $target (ref $Node))
    (local $app (ref $AppNode))
    (local $ind (ref $IndNode))
    (local $i i32)

    (local.set $addr (i32.add (global.get $g_code_ptr) (i32.mul (local.get $pc) (i32.const 12))))
    (local.set $op (i32.load (local.get $addr)))
    (local.set $a  (i32.load (i32.add (local.get $addr) (i32.const 4))))
    (local.set $b  (i32.load (i32.add (local.get $addr) (i32.const 8))))

    ;; 0: RET_TOP
    (if (i32.eqz (local.get $op))
      (then (return (ref.as_non_null (array.get $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.const 1))))))
    )

    ;; 1: PUSHGLOBAL(sc_id)
    (if (i32.eq (local.get $op) (i32.const 1))
      (then
        (array.set $NodeArr (local.get $stack) (local.get $sp)
          (array.get $NodeArr (ref.as_non_null (global.get $g_globals)) (local.get $a)))
        (return_call $exec_bc (i32.add (local.get $pc) (i32.const 1)) (local.get $stack) (i32.add (local.get $sp) (i32.const 1)))
      )
    )

    ;; 2: PUSHINT(imm)
    (if (i32.eq (local.get $op) (i32.const 2))
      (then
        (array.set $NodeArr (local.get $stack) (local.get $sp) (struct.new $IntNode (i32.const 1) (i64.extend_i32_s (local.get $a))))
        (return_call $exec_bc (i32.add (local.get $pc) (i32.const 1)) (local.get $stack) (i32.add (local.get $sp) (i32.const 1)))
      )
    )

    ;; 3: PUSH(offset)
    (if (i32.eq (local.get $op) (i32.const 3))
      (then
        (array.set $NodeArr (local.get $stack) (local.get $sp)
          (array.get $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.add (i32.const 1) (local.get $a)))))
        (return_call $exec_bc (i32.add (local.get $pc) (i32.const 1)) (local.get $stack) (i32.add (local.get $sp) (i32.const 1)))
      )
    )

    ;; 4: MKAP (stack: f, x -> App(f, x))
    (if (i32.eq (local.get $op) (i32.const 4))
      (then
        (local.set $n1 (ref.as_non_null (array.get $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.const 1))))) ;; f (top)
        (local.set $n2 (ref.as_non_null (array.get $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.const 2))))) ;; x
        (local.set $sp (i32.sub (local.get $sp) (i32.const 1)))
        (array.set $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.const 1))
          (struct.new $AppNode (i32.const 3) (local.get $n1) (local.get $n2) (ref.null $Node)))
        (return_call $exec_bc (i32.add (local.get $pc) (i32.const 1)) (local.get $stack) (local.get $sp))
      )
    )

    ;; 5: UPDATE(n): pops top value $n1, rewrites stack[new_sp - 1 - n] in-place!
    (if (i32.eq (local.get $op) (i32.const 5))
      (then
        (local.set $sp (i32.sub (local.get $sp) (i32.const 1)))
        (local.set $n1 (ref.as_non_null (array.get $NodeArr (local.get $stack) (local.get $sp))))
        (local.set $target (ref.as_non_null (array.get $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.add (i32.const 1) (local.get $a))))))
        (global.set $g_updates (i32.add (global.get $g_updates) (i32.const 1)))
        (block $done_upd
          (block $not_app
            (block $is_app (result (ref $AppNode))
              (drop (br_on_cast $is_app (ref $Node) (ref $AppNode) (local.get $target)))
              (br $not_app)
            )
            (local.set $app)
            (struct.set $AppNode $ind (local.get $app) (local.get $n1))
            (br $done_upd)
          )
          (block $not_ind
            (block $is_ind (result (ref $IndNode))
              (drop (br_on_cast $is_ind (ref $Node) (ref $IndNode) (local.get $target)))
              (br $not_ind)
            )
            (local.set $ind)
            (struct.set $IndNode $target (local.get $ind) (local.get $n1))
            (br $done_upd)
          )
          ;; Otherwise replace slot directly
          (array.set $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.add (i32.const 1) (local.get $a))) (local.get $n1))
        )
        (return_call $exec_bc (i32.add (local.get $pc) (i32.const 1)) (local.get $stack) (local.get $sp))
      )
    )

    ;; 6: POP(n)
    (if (i32.eq (local.get $op) (i32.const 6))
      (then
        (return_call $exec_bc (i32.add (local.get $pc) (i32.const 1)) (local.get $stack) (i32.sub (local.get $sp) (local.get $a)))
      )
    )

    ;; 7: SLIDE(n)
    (if (i32.eq (local.get $op) (i32.const 7))
      (then
        (local.set $n1 (ref.as_non_null (array.get $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.const 1)))))
        (local.set $sp (i32.sub (local.get $sp) (local.get $a)))
        (array.set $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.const 1)) (local.get $n1))
        (return_call $exec_bc (i32.add (local.get $pc) (i32.const 1)) (local.get $stack) (local.get $sp))
      )
    )

    ;; 8: ALLOC(n): pushes n IndNodes for cyclic letrec
    (if (i32.eq (local.get $op) (i32.const 8))
      (then
        (local.set $i (i32.const 0))
        (block $ald
          (loop $all
            (br_if $ald (i32.ge_u (local.get $i) (local.get $a)))
            (array.set $NodeArr (local.get $stack) (local.get $sp) (struct.new $IndNode (i32.const 4) (struct.new $NilNode (i32.const 6))))
            (local.set $sp (i32.add (local.get $sp) (i32.const 1)))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $all)
          )
        )
        (return_call $exec_bc (i32.add (local.get $pc) (i32.const 1)) (local.get $stack) (local.get $sp))
      )
    )

    ;; 9: EVAL (evaluates top to WHNF using fresh sub-spine, keeps result on top)
    (if (i32.eq (local.get $op) (i32.const 9))
      (then
        (local.set $n1 (call $eval_node (ref.as_non_null (array.get $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.const 1))))))
        (array.set $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.const 1)) (local.get $n1))
        (return_call $exec_bc (i32.add (local.get $pc) (i32.const 1)) (local.get $stack) (local.get $sp))
      )
    )

    ;; 10..15: binary int ops on evaluated top-two IntNodes (top is lhs, top-1 is rhs)
    (if (i32.and (i32.ge_u (local.get $op) (i32.const 10)) (i32.le_u (local.get $op) (i32.const 15)))
      (then
        (local.set $x (struct.get $IntNode $val (ref.cast (ref $IntNode) (call $deref_ind (ref.as_non_null (array.get $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.const 1))))))))
        (local.set $y (struct.get $IntNode $val (ref.cast (ref $IntNode) (call $deref_ind (ref.as_non_null (array.get $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.const 2))))))))
        (local.set $sp (i32.sub (local.get $sp) (i32.const 1)))
        (if (i32.eq (local.get $op) (i32.const 10)) (then (local.set $x (i64.add (local.get $x) (local.get $y)))))
        (if (i32.eq (local.get $op) (i32.const 11)) (then (local.set $x (i64.sub (local.get $x) (local.get $y)))))
        (if (i32.eq (local.get $op) (i32.const 12)) (then (local.set $x (i64.mul (local.get $x) (local.get $y)))))
        (if (i32.eq (local.get $op) (i32.const 13)) (then (local.set $x (i64.div_s (local.get $x) (local.get $y)))))
        (if (i32.eq (local.get $op) (i32.const 14)) (then (local.set $x (i64.extend_i32_u (i64.eq (local.get $x) (local.get $y))))))
        (if (i32.eq (local.get $op) (i32.const 15)) (then (local.set $x (i64.extend_i32_u (i64.lt_s (local.get $x) (local.get $y))))))
        (array.set $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.const 1)) (struct.new $IntNode (i32.const 1) (local.get $x)))
        (return_call $exec_bc (i32.add (local.get $pc) (i32.const 1)) (local.get $stack) (local.get $sp))
      )
    )

    ;; 16: COND(then_pc, else_pc)
    (if (i32.eq (local.get $op) (i32.const 16))
      (then
        (local.set $sp (i32.sub (local.get $sp) (i32.const 1)))
        (local.set $x (struct.get $IntNode $val (ref.cast (ref $IntNode) (call $deref_ind (ref.as_non_null (array.get $NodeArr (local.get $stack) (local.get $sp)))))))
        (return_call $exec_bc
          (if (result i32) (i64.ne (local.get $x) (i64.const 0)) (then (local.get $a)) (else (local.get $b)))
          (local.get $stack) (local.get $sp))
      )
    )

    ;; 17: JMP(pc)
    (if (i32.eq (local.get $op) (i32.const 17))
      (then (return_call $exec_bc (local.get $a) (local.get $stack) (local.get $sp)))
    )

    ;; 18: MKCONS (stack: head, tail -> Cons(head, tail))
    (if (i32.eq (local.get $op) (i32.const 18))
      (then
        (local.set $n1 (ref.as_non_null (array.get $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.const 1)))))
        (local.set $n2 (ref.as_non_null (array.get $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.const 2)))))
        (local.set $sp (i32.sub (local.get $sp) (i32.const 1)))
        (array.set $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.const 1)) (struct.new $ConsNode (i32.const 5) (local.get $n1) (local.get $n2)))
        (return_call $exec_bc (i32.add (local.get $pc) (i32.const 1)) (local.get $stack) (local.get $sp))
      )
    )

    ;; 19: MKNIL
    (if (i32.eq (local.get $op) (i32.const 19))
      (then
        (array.set $NodeArr (local.get $stack) (local.get $sp) (struct.new $NilNode (i32.const 6)))
        (return_call $exec_bc (i32.add (local.get $pc) (i32.const 1)) (local.get $stack) (i32.add (local.get $sp) (i32.const 1)))
      )
    )

    ;; 20: HEAD
    (if (i32.eq (local.get $op) (i32.const 20))
      (then
        (local.set $n1 (call $deref_ind (ref.as_non_null (array.get $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.const 1))))))
        (array.set $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.const 1)) (struct.get $ConsNode $head (ref.cast (ref $ConsNode) (local.get $n1))))
        (return_call $exec_bc (i32.add (local.get $pc) (i32.const 1)) (local.get $stack) (local.get $sp))
      )
    )

    ;; 21: TAIL
    (if (i32.eq (local.get $op) (i32.const 21))
      (then
        (local.set $n1 (call $deref_ind (ref.as_non_null (array.get $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.const 1))))))
        (array.set $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.const 1)) (struct.get $ConsNode $tail (ref.cast (ref $ConsNode) (local.get $n1))))
        (return_call $exec_bc (i32.add (local.get $pc) (i32.const 1)) (local.get $stack) (local.get $sp))
      )
    )

    ;; 22: ISNIL
    (if (i32.eq (local.get $op) (i32.const 22))
      (then
        (local.set $n1 (call $deref_ind (ref.as_non_null (array.get $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.const 1))))))
        (array.set $NodeArr (local.get $stack) (i32.sub (local.get $sp) (i32.const 1))
          (struct.new $IntNode (i32.const 1) (i64.extend_i32_u (ref.test (ref $NilNode) (local.get $n1)))))
        (return_call $exec_bc (i32.add (local.get $pc) (i32.const 1)) (local.get $stack) (local.get $sp))
      )
    )

    ;; 23: UNWIND -> tail-call $unwind!
    (if (i32.eq (local.get $op) (i32.const 23))
      (then (return_call $unwind (local.get $stack) (local.get $sp)))
    )

    (struct.new $IntNode (i32.const 1) (i64.const -9999))
  )

  (func $eval_node (param $n (ref $Node)) (result (ref $Node))
    (local $sub (ref $NodeArr))
    (local.set $sub (array.new_default $NodeArr (i32.const 256)))
    (array.set $NodeArr (local.get $sub) (i32.const 0) (local.get $n))
    (call $unwind (local.get $sub) (i32.const 1))
  )

  (func (export "gm_eval_program")
    (param $sc_tbl i32) (param $n_scs i32) (param $code_ptr i32) (param $entry_sc i32) (param $out_stats i32)
    (result i64)
    (local $globals (ref $NodeArr))
    (local $i i32)
    (local $arity i32)
    (local $res (ref $Node))
    (local $fn (ref $ScFn))

    (table.set $sc_tbl (i32.const 0) (ref.func $exec_bc))
    (local.set $fn (ref.cast (ref $ScFn) (table.get $sc_tbl (i32.const 0))))
    (global.set $g_sc_tbl (local.get $sc_tbl))
    (global.set $g_code_ptr (local.get $code_ptr))
    (global.set $g_n_scs (local.get $n_scs))
    (global.set $g_redexes (i32.const 0))
    (global.set $g_updates (i32.const 0))
    (global.set $g_ind_hits (i32.const 0))

    (local.set $globals (array.new_default $NodeArr (local.get $n_scs)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $n_scs)))
        (local.set $arity (i32.load (i32.add (local.get $sc_tbl) (i32.add (i32.shl (local.get $i) (i32.const 3)) (i32.const 4)))))
        (array.set $NodeArr (local.get $globals) (local.get $i)
          (struct.new $FunNode (i32.const 2) (local.get $i) (local.get $arity) (local.get $fn)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (global.set $g_globals (local.get $globals))

    (local.set $res (call $eval_node (ref.as_non_null (array.get $NodeArr (local.get $globals) (local.get $entry_sc)))))
    (i32.store (local.get $out_stats) (global.get $g_redexes))
    (i32.store (i32.add (local.get $out_stats) (i32.const 4)) (global.get $g_updates))
    (i32.store (i32.add (local.get $out_stats) (i32.const 8)) (global.get $g_ind_hits))
    (struct.get $IntNode $val (ref.cast (ref $IntNode) (call $deref_ind (local.get $res))))
  )
)
