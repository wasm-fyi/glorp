(module
  (import "env" "memory" (memory $m 1))

  ;; ==========================================================================
  ;; Xavier Leroy ZINC Abstract Machine on WasmGC & Tail-Calls
  ;; Features: gc, typed-function-references, tail-call, reference-types
  ;;
  ;; Bytecode in linear memory at $code_ptr: each insn is 3 x i32 (12 bytes):
  ;;   +0: op
  ;;   +4: arg0
  ;;   +8: arg1
  ;; ==========================================================================
  (rec
    (type $zval (sub (struct (field $tag i32))))
    ;; tag: 1=Int, 2=Closure, 3=Block(ADT)

    (type $z_int (sub final $zval (struct
      (field $tag i32)
      (field $val i32)
    )))

    (type $z_arr (array (mut (ref null $zval))))

    (type $z_closure (sub final $zval (struct
      (field $tag i32)
      (field $pc i32)
      (field $env (ref null $z_arr))
      (field $offset i32)
    )))

    (type $z_block (sub final $zval (struct
      (field $tag i32)
      (field $blk_tag i32)
      (field $fields (ref $z_arr))
    )))

    (type $z_frame (struct
      (field $ret_pc i32)
      (field $env (ref null $z_arr))
      (field $extra_args i32)
      (field $next (ref null $z_frame))
    ))
  )

  ;; Typed-function-reference dispatch table (24 opcodes)
  (type $op_fn (func (result i32)))
  (table $op_tbl 24 funcref)
  (elem (i32.const 0)
    $op_halt         ;; 0
    $op_const        ;; 1
    $op_access       ;; 2
    $op_closure      ;; 3
    $op_closurerec   ;; 4
    $op_offsetclos   ;; 5
    $op_push         ;; 6
    $op_pop          ;; 7
    $op_apply        ;; 8
    $op_appterm      ;; 9
    $op_grab         ;; 10
    $op_return       ;; 11
    $op_pushretaddr  ;; 12
    $op_makeblock    ;; 13
    $op_getfield     ;; 14
    $op_branch       ;; 15
    $op_branchif     ;; 16
    $op_branchifnot  ;; 17
    $op_binop        ;; 18 (0=add,1=sub,2=mul,3=div,4=mod,5=eq,6=lt,7=xor)
    $op_tag_is       ;; 19
    $op_dup          ;; 20
    $op_swap_accu    ;; 21
    $op_nop          ;; 22
    $op_nop          ;; 23
  )

  (global $STACK_CAP i32 (i32.const 2048))
  (global $code_ptr (mut i32) (i32.const 0))
  (global $code_len (mut i32) (i32.const 0))
  (global $pc (mut i32) (i32.const 0))
  (global $extra_args (mut i32) (i32.const 0))

  (global $accu (mut (ref null $zval)) (ref.null $zval))
  (global $env (mut (ref null $z_arr)) (ref.null $z_arr))
  (global $stack (mut (ref null $z_arr)) (ref.null $z_arr))
  (global $sp (mut i32) (i32.const 0))
  (global $frames (mut (ref null $z_frame)) (ref.null $z_frame))

  ;; Telemetry
  (global $stat_steps (mut i32) (i32.const 0))
  (global $stat_closures (mut i32) (i32.const 0))
  (global $stat_blocks (mut i32) (i32.const 0))
  (global $stat_tail_calls (mut i32) (i32.const 0))
  (global $stat_over_apps (mut i32) (i32.const 0))
  (global $stat_grabs (mut i32) (i32.const 0))
  (global $trace_hash (mut i32) (i32.const 0x811c9dc5))

  (func $mix (param $x i32)
    (local $h i32)
    (local.set $h (i32.mul (i32.xor (global.get $trace_hash) (local.get $x)) (i32.const 16777619)))
    (global.set $trace_hash (i32.xor (local.get $h) (i32.shr_u (local.get $h) (i32.const 13))))
  )

  (func $insn_op (result i32)
    (i32.load $m (i32.add (global.get $code_ptr) (i32.mul (global.get $pc) (i32.const 12))))
  )

  (func $insn_a (result i32)
    (i32.load $m (i32.add (global.get $code_ptr) (i32.add (i32.mul (global.get $pc) (i32.const 12)) (i32.const 4))))
  )

  (func $insn_b (result i32)
    (i32.load $m (i32.add (global.get $code_ptr) (i32.add (i32.mul (global.get $pc) (i32.const 12)) (i32.const 8))))
  )

  (func $push_val (param $v (ref null $zval))
    (local $s i32)
    (local.set $s (global.get $sp))
    (array.set $z_arr (ref.as_non_null (global.get $stack)) (local.get $s) (local.get $v))
    (global.set $sp (i32.add (local.get $s) (i32.const 1)))
  )

  (func $pop_val (result (ref null $zval))
    (local $s i32)
    (local.set $s (i32.sub (global.get $sp) (i32.const 1)))
    (global.set $sp (local.get $s))
    (array.get $z_arr (ref.as_non_null (global.get $stack)) (local.get $s))
  )

  (func $as_int (param $v (ref null $zval)) (result i32)
    (local $zv (ref $zval))
    (block $null
      (local.set $zv (br_on_null $null (local.get $v)))
      (if (i32.eq (struct.get $zval $tag (local.get $zv)) (i32.const 1))
        (then (return (struct.get $z_int $val (ref.cast (ref $z_int) (local.get $zv)))))
      )
      (if (i32.eq (struct.get $zval $tag (local.get $zv)) (i32.const 3))
        (then (return (struct.get $z_block $blk_tag (ref.cast (ref $z_block) (local.get $zv)))))
      )
    )
    (i32.const 0)
  )

  (func $dispatch (result i32)
    (local $op i32)
    (local $steps i32)
    (local.set $steps (global.get $stat_steps))
    (if (i32.or (i32.ge_u (global.get $pc) (global.get $code_len)) (i32.ge_u (local.get $steps) (i32.const 120000)))
      (then (return (call $as_int (global.get $accu))))
    )
    (global.set $stat_steps (i32.add (local.get $steps) (i32.const 1)))
    (local.set $op (i32.and (call $insn_op) (i32.const 31)))
    (if (i32.ge_u (local.get $op) (i32.const 24)) (then (local.set $op (i32.const 21))))
    (return_call_indirect $op_tbl (type $op_fn) (local.get $op))
  )

  (func $op_nop (type $op_fn) (result i32)
    (global.set $pc (i32.add (global.get $pc) (i32.const 1)))
    (return_call $dispatch)
  )

  (func $op_halt (type $op_fn) (result i32)
    (local $v i32)
    (local.set $v (call $as_int (global.get $accu)))
    (call $mix (local.get $v))
    (local.get $v)
  )

  (func $op_const (type $op_fn) (result i32)
    (global.set $accu (struct.new $z_int (i32.const 1) (call $insn_a)))
    (global.set $pc (i32.add (global.get $pc) (i32.const 1)))
    (return_call $dispatch)
  )

  ;; ACCESS n: read env[n]
  (func $op_access (type $op_fn) (result i32)
    (local $idx i32)
    (local.set $idx (call $insn_a))
    (global.set $accu (array.get $z_arr (ref.as_non_null (global.get $env)) (local.get $idx)))
    (global.set $pc (i32.add (global.get $pc) (i32.const 1)))
    (return_call $dispatch)
  )

  ;; CLOSURE target_pc, nvars: pops nvars from stack into new env array, builds $z_closure
  (func $op_closure (type $op_fn) (result i32)
    (local $tpc i32)
    (local $nv i32)
    (local $new_env (ref $z_arr))
    (local $i i32)
    (local.set $tpc (call $insn_a))
    (local.set $nv (call $insn_b))
    (local.set $new_env (array.new $z_arr (ref.null $zval) (local.get $nv)))
    (if (i32.gt_s (local.get $nv) (i32.const 0))
      (then
        (array.set $z_arr (local.get $new_env) (i32.const 0) (global.get $accu))
        (local.set $i (i32.const 1))
        (block $done
          (loop $lp
            (br_if $done (i32.ge_s (local.get $i) (local.get $nv)))
            (array.set $z_arr (local.get $new_env) (local.get $i) (call $pop_val))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $lp)
          )
        )
      )
    )
    (global.set $stat_closures (i32.add (global.get $stat_closures) (i32.const 1)))
    (global.set $accu (struct.new $z_closure (i32.const 2) (local.get $tpc) (local.get $new_env) (i32.const 0)))
    (global.set $pc (i32.add (global.get $pc) (i32.const 1)))
    (return_call $dispatch)
  )

  ;; CLOSUREREC pc0, pc1_or_neg1 (mutual recursion closure sharing env!)
  ;; arg0 = pc0, arg1 = (n_free << 16) | (pc1_plus_1)
  (func $op_closurerec (type $op_fn) (result i32)
    (local $pc0 i32)
    (local $packed i32)
    (local $pc1p1 i32)
    (local $nfree i32)
    (local $nfuns i32)
    (local $new_env (ref $z_arr))
    (local $c0 (ref $z_closure))
    (local $c1 (ref $z_closure))
    (local $i i32)
    (local.set $pc0 (call $insn_a))
    (local.set $packed (call $insn_b))
    (local.set $nfree (i32.shr_u (local.get $packed) (i32.const 16)))
    (local.set $pc1p1 (i32.and (local.get $packed) (i32.const 0xffff)))
    (local.set $nfuns (if (result i32) (i32.gt_s (local.get $pc1p1) (i32.const 0)) (then (i32.const 2)) (else (i32.const 1))))
    (local.set $new_env (array.new $z_arr (ref.null $zval) (i32.add (local.get $nfuns) (local.get $nfree))))
    (local.set $c0 (struct.new $z_closure (i32.const 2) (local.get $pc0) (local.get $new_env) (i32.const 0)))
    (array.set $z_arr (local.get $new_env) (i32.const 0) (local.get $c0))
    (if (i32.gt_s (local.get $pc1p1) (i32.const 0))
      (then
        (local.set $c1 (struct.new $z_closure (i32.const 2) (i32.sub (local.get $pc1p1) (i32.const 1)) (local.get $new_env) (i32.const 1)))
        (array.set $z_arr (local.get $new_env) (i32.const 1) (local.get $c1))
        (call $push_val (local.get $c1))
        (global.set $stat_closures (i32.add (global.get $stat_closures) (i32.const 1)))
      )
    )
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $i) (local.get $nfree)))
        (array.set $z_arr (local.get $new_env) (i32.add (local.get $nfuns) (local.get $i)) (call $pop_val))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (call $push_val (local.get $c0))
    (global.set $accu (local.get $c0))
    (global.set $stat_closures (i32.add (global.get $stat_closures) (i32.const 1)))
    (global.set $pc (i32.add (global.get $pc) (i32.const 1)))
    (return_call $dispatch)
  )

  ;; OFFSETCLOSURE idx: loads env[idx] (self/sibling mutual closure) into accu
  (func $op_offsetclos (type $op_fn) (result i32)
    (global.set $accu (array.get $z_arr (ref.as_non_null (global.get $env)) (call $insn_a)))
    (global.set $pc (i32.add (global.get $pc) (i32.const 1)))
    (return_call $dispatch)
  )

  (func $op_push (type $op_fn) (result i32)
    (call $push_val (global.get $accu))
    (global.set $pc (i32.add (global.get $pc) (i32.const 1)))
    (return_call $dispatch)
  )

  (func $op_pop (type $op_fn) (result i32)
    (local $n i32)
    (local.set $n (call $insn_a))
    (global.set $sp (i32.sub (global.get $sp) (local.get $n)))
    (global.set $pc (i32.add (global.get $pc) (i32.const 1)))
    (return_call $dispatch)
  )

  ;; APPLY nargs: calls closure in accu with nargs on stack; uses tail-call dispatch!
  (func $op_apply (type $op_fn) (result i32)
    (local $nargs i32)
    (local $cl (ref $z_closure))
    (local $fr (ref $z_frame))
    (local.set $nargs (call $insn_a))
    (local.set $cl (ref.cast (ref $z_closure) (ref.as_non_null (global.get $accu))))
    (local.set $fr
      (struct.new $z_frame
        (i32.add (global.get $pc) (i32.const 1))
        (global.get $env)
        (global.get $extra_args)
        (global.get $frames)
      )
    )
    (global.set $frames (local.get $fr))
    (global.set $extra_args (i32.sub (local.get $nargs) (i32.const 1)))
    (global.set $env (struct.get $z_closure $env (local.get $cl)))
    (global.set $pc (struct.get $z_closure $pc (local.get $cl)))
    (return_call $dispatch)
  )

  ;; APPTERM nargs, slotsize: genuine ZINC tail-call! Drops slotsize locals, preserves return frame!
  (func $op_appterm (type $op_fn) (result i32)
    (local $nargs i32)
    (local $slotsize i32)
    (local $cl (ref $z_closure))
    (local $s_arr (ref $z_arr))
    (local $base i32)
    (local $i i32)
    (local.set $nargs (call $insn_a))
    (local.set $slotsize (call $insn_b))
    (local.set $cl (ref.cast (ref $z_closure) (ref.as_non_null (global.get $accu))))
    ;; Shift nargs arguments down over slotsize stack entries
    (local.set $s_arr (ref.as_non_null (global.get $stack)))
    (local.set $base (i32.sub (global.get $sp) (local.get $slotsize)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $i) (local.get $nargs)))
        (array.set $z_arr (local.get $s_arr)
          (i32.add (local.get $base) (local.get $i))
          (array.get $z_arr (local.get $s_arr) (i32.add (i32.sub (global.get $sp) (local.get $nargs)) (local.get $i)))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (global.set $sp (i32.add (local.get $base) (local.get $nargs)))
    (global.set $extra_args (i32.add (global.get $extra_args) (i32.sub (local.get $nargs) (i32.const 1))))
    (global.set $env (struct.get $z_closure $env (local.get $cl)))
    (global.set $pc (struct.get $z_closure $pc (local.get $cl)))
    (global.set $stat_tail_calls (i32.add (global.get $stat_tail_calls) (i32.const 1)))
    (return_call $dispatch)
  )

  ;; GRAB required_extra: mark-free curried partial-application handler!
  (func $op_grab (type $op_fn) (result i32)
    (local $req i32)
    (local $avail i32)
    (local $fr (ref $z_frame))
    (local $cap_env (ref $z_arr))
    (local $old_env (ref null $z_arr))
    (local $old_len i32)
    (local $i i32)
    (local.set $req (call $insn_a))
    (local.set $avail (global.get $extra_args))
    (global.set $stat_grabs (i32.add (global.get $stat_grabs) (i32.const 1)))
    (if (i32.ge_s (local.get $avail) (local.get $req))
      (then
        (global.set $extra_args (i32.sub (local.get $avail) (local.get $req)))
        (global.set $pc (i32.add (global.get $pc) (i32.const 1)))
        (return_call $dispatch)
      )
    )
    ;; Not enough args -> build partial application WasmGC closure capturing (avail + 1) args + old env!
    (local.set $old_env (global.get $env))
    (local.set $old_len (if (result i32) (ref.is_null (local.get $old_env)) (then (i32.const 0)) (else (array.len (ref.as_non_null (local.get $old_env))))))
    (local.set $cap_env (array.new $z_arr (ref.null $zval) (i32.add (i32.add (local.get $avail) (i32.const 1)) (local.get $old_len))))
    (local.set $i (i32.const 0))
    (block $done_args
      (loop $lp_args
        (br_if $done_args (i32.gt_s (local.get $i) (local.get $avail)))
        (array.set $z_arr (local.get $cap_env) (local.get $i) (call $pop_val))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp_args)
      )
    )
    (if (i32.gt_s (local.get $old_len) (i32.const 0))
      (then
        (array.copy $z_arr $z_arr
          (local.get $cap_env) (i32.add (local.get $avail) (i32.const 1))
          (ref.as_non_null (local.get $old_env)) (i32.const 0)
          (local.get $old_len)
        )
      )
    )
    ;; Wait: when resumed later, restart at current GRAB pc or restart entry!
    ;; We use RESTART-style convention: store closure pointing to (pc - 1) if preceded by RESTART,
    ;; or store (pc) with updated extra_args; here compiler emits RESTART right before GRAB-bound body,
    ;; or simpler: we pack partial-app arg directly onto stack when resumed via $z_closure!
    ;; Wait: let's follow OCaml bytecode: RESTART pops env into stack and increments extra_args!
    ;; Here, pc - 1 is RESTART (opcode 22 or we use a dedicated $op_restart)!
    (global.set $accu (struct.new $z_closure (i32.const 2) (i32.sub (global.get $pc) (i32.const 1)) (local.get $cap_env) (i32.const 0)))
    (global.set $stat_closures (i32.add (global.get $stat_closures) (i32.const 1)))
    (local.set $fr (ref.as_non_null (global.get $frames)))
    (global.set $frames (struct.get $z_frame $next (local.get $fr)))
    (global.set $pc (struct.get $z_frame $ret_pc (local.get $fr)))
    (global.set $env (struct.get $z_frame $env (local.get $fr)))
    (global.set $extra_args (struct.get $z_frame $extra_args (local.get $fr)))
    (return_call $dispatch)
  )

  ;; RETURN n: pops n locals; if extra_args > 0, tail-calls closure in accu (curried over-application!)
  (func $op_return (type $op_fn) (result i32)
    (local $n i32)
    (local $cl (ref $z_closure))
    (local $fr (ref $z_frame))
    (local.set $n (call $insn_a))
    (global.set $sp (i32.sub (global.get $sp) (local.get $n)))
    (call $mix (call $as_int (global.get $accu)))
    (if (i32.gt_s (global.get $extra_args) (i32.const 0))
      (then
        (global.set $extra_args (i32.sub (global.get $extra_args) (i32.const 1)))
        (local.set $cl (ref.cast (ref $z_closure) (ref.as_non_null (global.get $accu))))
        (global.set $env (struct.get $z_closure $env (local.get $cl)))
        (global.set $pc (struct.get $z_closure $pc (local.get $cl)))
        (global.set $stat_over_apps (i32.add (global.get $stat_over_apps) (i32.const 1)))
        (return_call $dispatch)
      )
    )
    (block $no_frame
      (local.set $fr (br_on_null $no_frame (global.get $frames)))
      (global.set $frames (struct.get $z_frame $next (local.get $fr)))
      (global.set $pc (struct.get $z_frame $ret_pc (local.get $fr)))
      (global.set $env (struct.get $z_frame $env (local.get $fr)))
      (global.set $extra_args (struct.get $z_frame $extra_args (local.get $fr)))
      (return_call $dispatch)
    )
    (call $as_int (global.get $accu))
  )

  ;; PUSHRETADDR / RESTART (arg0=captured_args_count for partial app restart!)
  ;; When arg0 == -1, acts as PUSHRETADDR(arg1=ret_pc); when arg0 >= 0, acts as RESTART!
  (func $op_pushretaddr (type $op_fn) (result i32)
    (local $a i32)
    (local $e (ref $z_arr))
    (local $len i32)
    (local $i i32)
    (local.set $a (call $insn_a))
    (if (i32.lt_s (local.get $a) (i32.const 0))
      (then
        (global.set $frames
          (struct.new $z_frame (call $insn_b) (global.get $env) (global.get $extra_args) (global.get $frames)))
        (global.set $extra_args (i32.const 0))
      )
      (else
        ;; RESTART partial application: push all captured args from env onto stack
        (local.set $e (ref.as_non_null (global.get $env)))
        (local.set $len (array.len (local.get $e)))
        (local.set $i (i32.sub (local.get $len) (i32.const 1)))
        (block $done
          (loop $lp
            (br_if $done (i32.lt_s (local.get $i) (i32.const 0)))
            (call $push_val (array.get $z_arr (local.get $e) (local.get $i)))
            (local.set $i (i32.sub (local.get $i) (i32.const 1)))
            (br $lp)
          )
        )
        (global.set $extra_args (i32.add (global.get $extra_args) (local.get $len)))
        (global.set $env (array.new $z_arr (ref.null $zval) (i32.const 0)))
      )
    )
    (global.set $pc (i32.add (global.get $pc) (i32.const 1)))
    (return_call $dispatch)
  )

  ;; MAKEBLOCK tag, nfields (accu is field 0, stack has fields 1..n-1)
  (func $op_makeblock (type $op_fn) (result i32)
    (local $btag i32)
    (local $nf i32)
    (local $arr (ref $z_arr))
    (local $i i32)
    (local.set $btag (call $insn_a))
    (local.set $nf (call $insn_b))
    (local.set $arr (array.new $z_arr (ref.null $zval) (local.get $nf)))
    (if (i32.gt_s (local.get $nf) (i32.const 0))
      (then
        (array.set $z_arr (local.get $arr) (i32.const 0) (global.get $accu))
        (local.set $i (i32.const 1))
        (block $done
          (loop $lp
            (br_if $done (i32.ge_s (local.get $i) (local.get $nf)))
            (array.set $z_arr (local.get $arr) (local.get $i) (call $pop_val))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $lp)
          )
        )
      )
    )
    (global.set $stat_blocks (i32.add (global.get $stat_blocks) (i32.const 1)))
    (global.set $accu (struct.new $z_block (i32.const 3) (local.get $btag) (local.get $arr)))
    (global.set $pc (i32.add (global.get $pc) (i32.const 1)))
    (return_call $dispatch)
  )

  ;; GETFIELD idx: extracts field idx from $z_block in accu
  (func $op_getfield (type $op_fn) (result i32)
    (local $b (ref $z_block))
    (local.set $b (ref.cast (ref $z_block) (ref.as_non_null (global.get $accu))))
    (global.set $accu (array.get $z_arr (struct.get $z_block $fields (local.get $b)) (call $insn_a)))
    (global.set $pc (i32.add (global.get $pc) (i32.const 1)))
    (return_call $dispatch)
  )

  (func $op_branch (type $op_fn) (result i32)
    (global.set $pc (call $insn_a))
    (return_call $dispatch)
  )

  (func $op_branchif (type $op_fn) (result i32)
    (if (i32.ne (call $as_int (global.get $accu)) (i32.const 0))
      (then (global.set $pc (call $insn_a)))
      (else (global.set $pc (i32.add (global.get $pc) (i32.const 1))))
    )
    (return_call $dispatch)
  )

  (func $op_branchifnot (type $op_fn) (result i32)
    (if (i32.eq (call $as_int (global.get $accu)) (i32.const 0))
      (then (global.set $pc (call $insn_a)))
      (else (global.set $pc (i32.add (global.get $pc) (i32.const 1))))
    )
    (return_call $dispatch)
  )

  ;; BINOP subop: pops rhs? Wait: OCaml ZINC: lhs=accu, rhs=pop()!
  (func $op_binop (type $op_fn) (result i32)
    (local $sub i32)
    (local $lhs i32)
    (local $rhs i32)
    (local $res i32)
    (local.set $sub (call $insn_a))
    (local.set $lhs (call $as_int (global.get $accu)))
    (local.set $rhs (call $as_int (call $pop_val)))
    (if (i32.eq (local.get $sub) (i32.const 0)) (then (local.set $res (i32.add (local.get $lhs) (local.get $rhs)))))
    (if (i32.eq (local.get $sub) (i32.const 1)) (then (local.set $res (i32.sub (local.get $lhs) (local.get $rhs)))))
    (if (i32.eq (local.get $sub) (i32.const 2)) (then (local.set $res (i32.mul (local.get $lhs) (local.get $rhs)))))
    (if (i32.eq (local.get $sub) (i32.const 3)) (then (local.set $res (if (result i32) (i32.ne (local.get $rhs) (i32.const 0)) (then (i32.div_s (local.get $lhs) (local.get $rhs))) (else (i32.const 0))))))
    (if (i32.eq (local.get $sub) (i32.const 4)) (then (local.set $res (if (result i32) (i32.ne (local.get $rhs) (i32.const 0)) (then (i32.rem_s (local.get $lhs) (local.get $rhs))) (else (i32.const 0))))))
    (if (i32.eq (local.get $sub) (i32.const 5)) (then (local.set $res (i32.eq (local.get $lhs) (local.get $rhs)))))
    (if (i32.eq (local.get $sub) (i32.const 6)) (then (local.set $res (i32.lt_s (local.get $lhs) (local.get $rhs)))))
    (if (i32.eq (local.get $sub) (i32.const 7)) (then (local.set $res (i32.xor (local.get $lhs) (local.get $rhs)))))
    (global.set $accu (struct.new $z_int (i32.const 1) (local.get $res)))
    (global.set $pc (i32.add (global.get $pc) (i32.const 1)))
    (return_call $dispatch)
  )

  ;; TAG_IS expected_blk_tag: sets accu to 1 if accu is $z_block with blk_tag == arg0 else 0
  (func $op_tag_is (type $op_fn) (result i32)
    (local $v (ref null $zval))
    (local $zv (ref $zval))
    (local $eq i32)
    (local.set $eq (i32.const 0))
    (local.set $v (global.get $accu))
    (block $done
      (local.set $zv (br_on_null $done (local.get $v)))
      (if (i32.eq (struct.get $zval $tag (local.get $zv)) (i32.const 3))
        (then
          (local.set $eq (i32.eq (struct.get $z_block $blk_tag (ref.cast (ref $z_block) (local.get $zv))) (call $insn_a)))
        )
      )
    )
    (global.set $accu (struct.new $z_int (i32.const 1) (local.get $eq)))
    (global.set $pc (i32.add (global.get $pc) (i32.const 1)))
    (return_call $dispatch)
  )

  ;; DUP_STACK_OFFSET idx: reads stack[sp - 1 - idx] into accu
  (func $op_dup (type $op_fn) (result i32)
    (local $idx i32)
    (local.set $idx (i32.sub (i32.sub (global.get $sp) (i32.const 1)) (call $insn_a)))
    (global.set $accu (array.get $z_arr (ref.as_non_null (global.get $stack)) (local.get $idx)))
    (global.set $pc (i32.add (global.get $pc) (i32.const 1)))
    (return_call $dispatch)
  )

  ;; SWAP_ACCU: swaps accu with stack[sp - 1]
  (func $op_swap_accu (type $op_fn) (result i32)
    (local $idx i32)
    (local $tmp (ref null $zval))
    (local.set $idx (i32.sub (global.get $sp) (i32.const 1)))
    (local.set $tmp (array.get $z_arr (ref.as_non_null (global.get $stack)) (local.get $idx)))
    (array.set $z_arr (ref.as_non_null (global.get $stack)) (local.get $idx) (global.get $accu))
    (global.set $accu (local.get $tmp))
    (global.set $pc (i32.add (global.get $pc) (i32.const 1)))
    (return_call $dispatch)
  )

  (func (export "zinc_run") (param $c_ptr i32) (param $c_len i32) (result i32)
    (global.set $code_ptr (local.get $c_ptr))
    (global.set $code_len (local.get $c_len))
    (global.set $pc (i32.const 0))
    (global.set $extra_args (i32.const 0))
    (global.set $accu (struct.new $z_int (i32.const 1) (i32.const 0)))
    (global.set $env (array.new $z_arr (ref.null $zval) (i32.const 0)))
    (global.set $stack (array.new $z_arr (ref.null $zval) (global.get $STACK_CAP)))
    (global.set $sp (i32.const 0))
    (global.set $frames (ref.null $z_frame))
    (global.set $stat_steps (i32.const 0))
    (global.set $stat_closures (i32.const 0))
    (global.set $stat_blocks (i32.const 0))
    (global.set $stat_tail_calls (i32.const 0))
    (global.set $stat_over_apps (i32.const 0))
    (global.set $stat_grabs (i32.const 0))
    (global.set $trace_hash (i32.const 0x811c9dc5))
    (call $dispatch)
  )

  (func (export "zinc_get_stat") (param $which i32) (result i32)
    (if (i32.eq (local.get $which) (i32.const 0)) (then (return (global.get $stat_steps))))
    (if (i32.eq (local.get $which) (i32.const 1)) (then (return (global.get $stat_closures))))
    (if (i32.eq (local.get $which) (i32.const 2)) (then (return (global.get $stat_blocks))))
    (if (i32.eq (local.get $which) (i32.const 3)) (then (return (global.get $stat_tail_calls))))
    (if (i32.eq (local.get $which) (i32.const 4)) (then (return (global.get $stat_over_apps))))
    (if (i32.eq (local.get $which) (i32.const 5)) (then (return (global.get $stat_grabs))))
    (global.get $trace_hash)
  )
)
