(module
  ;; ==========================================================================
  ;; Wasm 3.0 Continuation-Passing Style (CPS) Closure Engine
  ;;
  ;; Uses pure WasmGC structs/arrays, iso-recursive `rec` subtyping,
  ;; typed function references `(ref $cont)`, and `return_call_ref` to run:
  ;;   1. A multi-stage CPS stream processing pipeline (map -> xor/rot ->
  ;;      branching filter -> stateful GC fold -> stream pump) over 4,096 items.
  ;;   2. A zero-stack CPS expression-tree evaluator dynamically allocating
  ;;      GC continuation closures ($env_bin_rhs, $env_bin_apply, $env_if_branch,
  ;;      $env_let_bind, $env_let_restore) across 32 deep/balanced ASTs.
  ;; ==========================================================================

  (rec
    ;; Open base GC environment for all CPS closures
    (type $env (sub (struct (field $tag i32))))

    ;; Typed continuation signature: (val, env) -> final result
    (type $cont (func (param $val i64) (param $env (ref $env)) (result i64)))

    ;; First-class CPS closure pairing typed funcref with GC environment
    (type $closure (struct
      (field $fn (ref $cont))
      (field $env (ref $env))
    ))

    ;; GC lexical variable array
    (type $val_arr (array (mut i64)))

    ;; --- Stream Pipeline Continuation Environments ---
    (type $env_halt (sub final $env (struct
      (field $tag i32)
      (field $salt i64)
    )))

    (type $env_affine (sub final $env (struct
      (field $tag i32)
      (field $mul i64)
      (field $add i64)
      (field $next (ref $closure))
    )))

    (type $env_xor_rot (sub final $env (struct
      (field $tag i32)
      (field $mask i64)
      (field $rot i64)
      (field $next (ref $closure))
    )))

    (type $env_filter (sub final $env (struct
      (field $tag i32)
      (field $mod i64)
      (field $rem i64)
      (field $on_pass (ref $closure))
      (field $on_fail (ref $closure))
    )))

    (type $env_fold (sub final $env (struct
      (field $tag i32)
      (field $acc (mut i64))
      (field $count (mut i32))
      (field $next (ref $closure))
    )))

    (type $env_stream (sub final $env (struct
      (field $tag i32)
      (field $cur (mut i32))
      (field $limit i32)
      (field $seed (mut i64))
      (field $entry (mut (ref null $closure)))
      (field $done (ref $closure))
    )))

    ;; --- GC Expression AST Hierarchy ---
    (type $expr (sub (struct)))

    (type $e_lit (sub final $expr (struct
      (field $val i64)
    )))

    (type $e_var (sub final $expr (struct
      (field $slot i32)
    )))

    (type $e_bin (sub final $expr (struct
      (field $op i32)
      (field $lhs (ref $expr))
      (field $rhs (ref $expr))
    )))

    (type $e_if (sub final $expr (struct
      (field $cond (ref $expr))
      (field $then (ref $expr))
      (field $else (ref $expr))
    )))

    (type $e_let (sub final $expr (struct
      (field $slot i32)
      (field $rhs (ref $expr))
      (field $body (ref $expr))
    )))

    ;; --- CPS AST Evaluator Continuation Environments ---
    (type $env_bin_rhs (sub final $env (struct
      (field $tag i32)
      (field $op i32)
      (field $rhs (ref $expr))
      (field $vars (ref $val_arr))
      (field $k (ref $closure))
    )))

    (type $env_bin_apply (sub final $env (struct
      (field $tag i32)
      (field $op i32)
      (field $lhs_val i64)
      (field $k (ref $closure))
    )))

    (type $env_if_branch (sub final $env (struct
      (field $tag i32)
      (field $then (ref $expr))
      (field $else (ref $expr))
      (field $vars (ref $val_arr))
      (field $k (ref $closure))
    )))

    (type $env_let_bind (sub final $env (struct
      (field $tag i32)
      (field $slot i32)
      (field $body (ref $expr))
      (field $vars (ref $val_arr))
      (field $k (ref $closure))
    )))

    (type $env_let_restore (sub final $env (struct
      (field $tag i32)
      (field $slot i32)
      (field $old_val i64)
      (field $vars (ref $val_arr))
      (field $k (ref $closure))
    )))
  )

  ;; Declare all continuation functions used with ref.func
  (elem declare func
    $k_halt
    $k_affine
    $k_xor_rot
    $k_filter
    $k_fold
    $k_stream_pump
    $k_bin_rhs
    $k_bin_apply
    $k_if_branch
    $k_let_bind
    $k_let_restore
  )

  ;; ==========================================================================
  ;; Helper: Tail-invoke a first-class closure via `return_call_ref $cont`
  ;; ==========================================================================
  (func $apply_closure (param $c (ref $closure)) (param $val i64) (result i64)
    (return_call_ref $cont
      (local.get $val)
      (struct.get $closure $env (local.get $c))
      (struct.get $closure $fn (local.get $c)))
  )

  ;; Deterministic 64-bit SplitMix step
  (func $splitmix64 (param $x i64) (result i64)
    (local $z i64)
    (local.set $z (i64.add (local.get $x) (i64.const 0x9e3779b97f4a7c15)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31)))
  )

  ;; ==========================================================================
  ;; Part 1: Stream Pipeline CPS Continuations
  ;; ==========================================================================

  ;; Terminal continuation: mix salt and halt
  (func $k_halt (type $cont) (param $val i64) (param $env (ref $env)) (result i64)
    (local $e (ref $env_halt))
    (local.set $e (ref.cast (ref $env_halt) (local.get $env)))
    (call $splitmix64 (i64.xor (local.get $val) (struct.get $env_halt $salt (local.get $e))))
  )

  ;; Affine map continuation: val = val * mul + add -> next
  (func $k_affine (type $cont) (param $val i64) (param $env (ref $env)) (result i64)
    (local $e (ref $env_affine))
    (local $next (ref $closure))
    (local.set $e (ref.cast (ref $env_affine) (local.get $env)))
    (local.set $next (struct.get $env_affine $next (local.get $e)))
    (return_call_ref $cont
      (i64.add
        (i64.mul (local.get $val) (struct.get $env_affine $mul (local.get $e)))
        (struct.get $env_affine $add (local.get $e)))
      (struct.get $closure $env (local.get $next))
      (struct.get $closure $fn (local.get $next)))
  )

  ;; Bitwise XOR + rotate continuation
  (func $k_xor_rot (type $cont) (param $val i64) (param $env (ref $env)) (result i64)
    (local $e (ref $env_xor_rot))
    (local $next (ref $closure))
    (local $v i64)
    (local.set $e (ref.cast (ref $env_xor_rot) (local.get $env)))
    (local.set $next (struct.get $env_xor_rot $next (local.get $e)))
    (local.set $v (i64.rotl (i64.xor (local.get $val) (struct.get $env_xor_rot $mask (local.get $e)))
                            (struct.get $env_xor_rot $rot (local.get $e))))
    (return_call_ref $cont
      (local.get $v)
      (struct.get $closure $env (local.get $next))
      (struct.get $closure $fn (local.get $next)))
  )

  ;; Branching filter continuation: routes to on_pass or on_fail closure
  (func $k_filter (type $cont) (param $val i64) (param $env (ref $env)) (result i64)
    (local $e (ref $env_filter))
    (local $target (ref $closure))
    (local.set $e (ref.cast (ref $env_filter) (local.get $env)))
    (local.set $target
      (if (result (ref $closure))
        (i64.eq (i64.rem_u (local.get $val) (struct.get $env_filter $mod (local.get $e)))
                (struct.get $env_filter $rem (local.get $e)))
        (then (struct.get $env_filter $on_pass (local.get $e)))
        (else (struct.get $env_filter $on_fail (local.get $e)))
      )
    )
    (return_call_ref $cont
      (local.get $val)
      (struct.get $closure $env (local.get $target))
      (struct.get $closure $fn (local.get $target)))
  )

  ;; Stateful GC fold continuation: mutates acc & count, forwards acc to next
  (func $k_fold (type $cont) (param $val i64) (param $env (ref $env)) (result i64)
    (local $e (ref $env_fold))
    (local $next (ref $closure))
    (local $nacc i64)
    (local $ncnt i32)
    (local.set $e (ref.cast (ref $env_fold) (local.get $env)))
    (local.set $ncnt (i32.add (struct.get $env_fold $count (local.get $e)) (i32.const 1)))
    (local.set $nacc
      (i64.xor
        (i64.mul (i64.xor (struct.get $env_fold $acc (local.get $e)) (local.get $val))
                 (i64.const 0x100000001b3))
        (i64.extend_i32_u (local.get $ncnt))))
    (struct.set $env_fold $acc (local.get $e) (local.get $nacc))
    (struct.set $env_fold $count (local.get $e) (local.get $ncnt))
    (local.set $next (struct.get $env_fold $next (local.get $e)))
    (return_call_ref $cont
      (local.get $nacc)
      (struct.get $closure $env (local.get $next))
      (struct.get $closure $fn (local.get $next)))
  )

  ;; Cyclic stream-driver continuation: pumps `limit` records through the CPS
  ;; closure pipeline, dynamically allocating fresh per-record closures on every
  ;; iteration, all in O(1) call stack via `return_call_ref`!
  (func $k_stream_pump (type $cont) (param $val i64) (param $env (ref $env)) (result i64)
    (local $e (ref $env_stream))
    (local $cur i32)
    (local $seed i64)
    (local $done (ref $closure))
    (local $entry (ref $closure))
    (local $dyn_stage (ref $closure))

    (local.set $e (ref.cast (ref $env_stream) (local.get $env)))
    (local.set $cur (struct.get $env_stream $cur (local.get $e)))
    (if (i32.ge_u (local.get $cur) (struct.get $env_stream $limit (local.get $e)))
      (then
        (local.set $done (struct.get $env_stream $done (local.get $e)))
        (return_call_ref $cont
          (local.get $val)
          (struct.get $closure $env (local.get $done))
          (struct.get $closure $fn (local.get $done)))
      )
    )
    (struct.set $env_stream $cur (local.get $e) (i32.add (local.get $cur) (i32.const 1)))
    (local.set $seed (call $splitmix64 (i64.xor (struct.get $env_stream $seed (local.get $e)) (local.get $val))))
    (struct.set $env_stream $seed (local.get $e) (local.get $seed))

    (local.set $entry (ref.as_non_null (struct.get $env_stream $entry (local.get $e))))

    ;; Allocate a fresh per-item GC closure wrapping $entry to stress GC closure chains
    (local.set $dyn_stage
      (struct.new $closure
        (ref.func $k_affine)
        (struct.new $env_affine
          (i32.const 10)
          (i64.or (i64.and (local.get $seed) (i64.const 0xFFFF)) (i64.const 1))
          (i64.extend_i32_u (local.get $cur))
          (local.get $entry))))

    (return_call_ref $cont
      (local.get $seed)
      (struct.get $closure $env (local.get $dyn_stage))
      (struct.get $closure $fn (local.get $dyn_stage)))
  )

  ;; ==========================================================================
  ;; Part 2: Zero-Stack CPS Expression-Tree Evaluator
  ;; ==========================================================================

  (func $eval_cps
    (param $node (ref $expr))
    (param $vars (ref $val_arr))
    (param $k (ref $closure))
    (result i64)
    (local $lit (ref $e_lit))
    (local $vr (ref $e_var))
    (local $bn (ref $e_bin))
    (local $ife (ref $e_if))
    (local $lt (ref $e_let))
    (local $next_k (ref $closure))

    ;; Literal leaf -> invoke continuation directly via return_call_ref
    (if (ref.test (ref $e_lit) (local.get $node))
      (then
        (local.set $lit (ref.cast (ref $e_lit) (local.get $node)))
        (return_call_ref $cont
          (struct.get $e_lit $val (local.get $lit))
          (struct.get $closure $env (local.get $k))
          (struct.get $closure $fn (local.get $k)))
      )
    )

    ;; Variable reference -> load from GC array and invoke continuation
    (if (ref.test (ref $e_var) (local.get $node))
      (then
        (local.set $vr (ref.cast (ref $e_var) (local.get $node)))
        (return_call_ref $cont
          (array.get $val_arr (local.get $vars) (struct.get $e_var $slot (local.get $vr)))
          (struct.get $closure $env (local.get $k))
          (struct.get $closure $fn (local.get $k)))
      )
    )

    ;; Binary node -> allocate GC continuation $k_bin_rhs and tail-eval LHS
    (if (ref.test (ref $e_bin) (local.get $node))
      (then
        (local.set $bn (ref.cast (ref $e_bin) (local.get $node)))
        (local.set $next_k
          (struct.new $closure
            (ref.func $k_bin_rhs)
            (struct.new $env_bin_rhs
              (i32.const 20)
              (struct.get $e_bin $op (local.get $bn))
              (struct.get $e_bin $rhs (local.get $bn))
              (local.get $vars)
              (local.get $k))))
        (return_call $eval_cps
          (struct.get $e_bin $lhs (local.get $bn))
          (local.get $vars)
          (local.get $next_k))
      )
    )

    ;; Conditional node -> allocate GC continuation $k_if_branch and tail-eval cond
    (if (ref.test (ref $e_if) (local.get $node))
      (then
        (local.set $ife (ref.cast (ref $e_if) (local.get $node)))
        (local.set $next_k
          (struct.new $closure
            (ref.func $k_if_branch)
            (struct.new $env_if_branch
              (i32.const 22)
              (struct.get $e_if $then (local.get $ife))
              (struct.get $e_if $else (local.get $ife))
              (local.get $vars)
              (local.get $k))))
        (return_call $eval_cps
          (struct.get $e_if $cond (local.get $ife))
          (local.get $vars)
          (local.get $next_k))
      )
    )

    ;; Let-binding node -> allocate GC continuation $k_let_bind and tail-eval rhs
    (local.set $lt (ref.cast (ref $e_let) (local.get $node)))
    (local.set $next_k
      (struct.new $closure
        (ref.func $k_let_bind)
        (struct.new $env_let_bind
          (i32.const 23)
          (struct.get $e_let $slot (local.get $lt))
          (struct.get $e_let $body (local.get $lt))
          (local.get $vars)
          (local.get $k))))
    (return_call $eval_cps
      (struct.get $e_let $rhs (local.get $lt))
      (local.get $vars)
      (local.get $next_k))
  )

  ;; Continuation after LHS of binary op finishes: allocate $k_bin_apply and eval RHS
  (func $k_bin_rhs (type $cont) (param $val i64) (param $env (ref $env)) (result i64)
    (local $e (ref $env_bin_rhs))
    (local $apply_k (ref $closure))
    (local.set $e (ref.cast (ref $env_bin_rhs) (local.get $env)))
    (local.set $apply_k
      (struct.new $closure
        (ref.func $k_bin_apply)
        (struct.new $env_bin_apply
          (i32.const 21)
          (struct.get $env_bin_rhs $op (local.get $e))
          (local.get $val)
          (struct.get $env_bin_rhs $k (local.get $e)))))
    (return_call $eval_cps
      (struct.get $env_bin_rhs $rhs (local.get $e))
      (struct.get $env_bin_rhs $vars (local.get $e))
      (local.get $apply_k))
  )

  ;; Continuation after RHS of binary op finishes: compute op(lhs, rhs) and tail-call k
  (func $k_bin_apply (type $cont) (param $val i64) (param $env (ref $env)) (result i64)
    (local $e (ref $env_bin_apply))
    (local $lhs i64)
    (local $op i32)
    (local $res i64)
    (local $k (ref $closure))
    (local.set $e (ref.cast (ref $env_bin_apply) (local.get $env)))
    (local.set $lhs (struct.get $env_bin_apply $lhs_val (local.get $e)))
    (local.set $op (struct.get $env_bin_apply $op (local.get $e)))
    (local.set $k (struct.get $env_bin_apply $k (local.get $e)))

    (if (i32.eq (local.get $op) (i32.const 0))
      (then (local.set $res (i64.add (local.get $lhs) (local.get $val))))
      (else
        (if (i32.eq (local.get $op) (i32.const 1))
          (then (local.set $res (i64.sub (local.get $lhs) (local.get $val))))
          (else
            (if (i32.eq (local.get $op) (i32.const 2))
              (then (local.set $res (i64.mul (local.get $lhs) (i64.or (local.get $val) (i64.const 1)))))
              (else
                (if (i32.eq (local.get $op) (i32.const 3))
                  (then (local.set $res (i64.xor (local.get $lhs) (local.get $val))))
                  (else
                    (local.set $res (i64.rotl (i64.xor (local.get $lhs) (local.get $val))
                                              (i64.and (local.get $val) (i64.const 31))))
                  )
                )
              )
            )
          )
        )
      )
    )
    (return_call_ref $cont
      (local.get $res)
      (struct.get $closure $env (local.get $k))
      (struct.get $closure $fn (local.get $k)))
  )

  ;; Continuation after condition of if-expr finishes: tail-eval chosen branch
  (func $k_if_branch (type $cont) (param $val i64) (param $env (ref $env)) (result i64)
    (local $e (ref $env_if_branch))
    (local.set $e (ref.cast (ref $env_if_branch) (local.get $env)))
    (if (i64.ne (i64.and (local.get $val) (i64.const 1)) (i64.const 0))
      (then
        (return_call $eval_cps
          (struct.get $env_if_branch $then (local.get $e))
          (struct.get $env_if_branch $vars (local.get $e))
          (struct.get $env_if_branch $k (local.get $e)))
      )
    )
    (return_call $eval_cps
      (struct.get $env_if_branch $else (local.get $e))
      (struct.get $env_if_branch $vars (local.get $e))
      (struct.get $env_if_branch $k (local.get $e)))
  )

  ;; Continuation after let RHS finishes: save old slot, bind new value, eval body
  (func $k_let_bind (type $cont) (param $val i64) (param $env (ref $env)) (result i64)
    (local $e (ref $env_let_bind))
    (local $slot i32)
    (local $vars (ref $val_arr))
    (local $old i64)
    (local $restore_k (ref $closure))
    (local.set $e (ref.cast (ref $env_let_bind) (local.get $env)))
    (local.set $slot (struct.get $env_let_bind $slot (local.get $e)))
    (local.set $vars (struct.get $env_let_bind $vars (local.get $e)))
    (local.set $old (array.get $val_arr (local.get $vars) (local.get $slot)))
    (array.set $val_arr (local.get $vars) (local.get $slot) (local.get $val))
    (local.set $restore_k
      (struct.new $closure
        (ref.func $k_let_restore)
        (struct.new $env_let_restore
          (i32.const 24)
          (local.get $slot)
          (local.get $old)
          (local.get $vars)
          (struct.get $env_let_bind $k (local.get $e)))))
    (return_call $eval_cps
      (struct.get $env_let_bind $body (local.get $e))
      (local.get $vars)
      (local.get $restore_k))
  )

  ;; Continuation after let body finishes: restore shadowed binding and tail-call k
  (func $k_let_restore (type $cont) (param $val i64) (param $env (ref $env)) (result i64)
    (local $e (ref $env_let_restore))
    (local $k (ref $closure))
    (local.set $e (ref.cast (ref $env_let_restore) (local.get $env)))
    (array.set $val_arr
      (struct.get $env_let_restore $vars (local.get $e))
      (struct.get $env_let_restore $slot (local.get $e))
      (struct.get $env_let_restore $old_val (local.get $e)))
    (local.set $k (struct.get $env_let_restore $k (local.get $e)))
    (return_call_ref $cont
      (local.get $val)
      (struct.get $closure $env (local.get $k))
      (struct.get $closure $fn (local.get $k)))
  )

  ;; ==========================================================================
  ;; Procedural GC Expression-Tree Builders
  ;; ==========================================================================

  ;; Build a balanced + let/if-rich AST of height $depth
  (func $build_tree (param $depth i32) (param $seed i64) (result (ref $expr))
    (local $s1 i64)
    (local $s2 i64)
    (local $s3 i64)
    (local $kind i32)
    (local $op i32)
    (local $slot i32)
    (local.set $s1 (call $splitmix64 (local.get $seed)))
    (if (i32.le_s (local.get $depth) (i32.const 0))
      (then
        (if (i64.ne (i64.and (local.get $s1) (i64.const 1)) (i64.const 0))
          (then
            (return (struct.new $e_var (i32.and (i32.wrap_i64 (i64.shr_u (local.get $s1) (i64.const 4))) (i32.const 7))))
          )
          (else
            (return (struct.new $e_lit (i64.or (i64.and (local.get $s1) (i64.const 0x7FFF)) (i64.const 3))))
          )
        )
      )
    )
    (local.set $s2 (call $splitmix64 (local.get $s1)))
    (local.set $s3 (call $splitmix64 (local.get $s2)))
    (local.set $kind (i32.rem_u (i32.wrap_i64 (local.get $s1)) (i32.const 7)))

    (if (i32.eq (local.get $kind) (i32.const 0))
      (then
        ;; let x = rhs in body
        (local.set $slot (i32.and (i32.wrap_i64 (local.get $s2)) (i32.const 7)))
        (return (struct.new $e_let
          (local.get $slot)
          (call $build_tree (i32.sub (local.get $depth) (i32.const 1)) (local.get $s2))
          (call $build_tree (i32.sub (local.get $depth) (i32.const 1)) (local.get $s3))))
      )
    )
    (if (i32.eq (local.get $kind) (i32.const 1))
      (then
        ;; if cond then a else b
        (return (struct.new $e_if
          (call $build_tree (i32.sub (local.get $depth) (i32.const 2)) (local.get $s1))
          (call $build_tree (i32.sub (local.get $depth) (i32.const 1)) (local.get $s2))
          (call $build_tree (i32.sub (local.get $depth) (i32.const 1)) (local.get $s3))))
      )
    )
    ;; Binary operator node (0..4)
    (local.set $op (i32.rem_u (i32.wrap_i64 (i64.shr_u (local.get $s1) (i64.const 8))) (i32.const 5)))
    (struct.new $e_bin
      (local.get $op)
      (call $build_tree (i32.sub (local.get $depth) (i32.const 1)) (local.get $s2))
      (call $build_tree (i32.sub (local.get $depth) (i32.const 1)) (local.get $s3)))
  )

  ;; Build a deep left-skewed AST chain of length $len (iteratively) to stress
  ;; deep GC continuation chain allocation & unwinding in O(1) call stack!
  (func $build_deep_chain (param $len i32) (param $seed i64) (result (ref $expr))
    (local $cur (ref $expr))
    (local $s i64)
    (local $i i32)
    (local.set $s (local.get $seed))
    (local.set $cur (struct.new $e_lit (i64.const 17)))
    (local.set $i (i32.const 0))
    (loop $lp
      (local.set $s (call $splitmix64 (local.get $s)))
      (if (i32.eqz (i32.and (local.get $i) (i32.const 15)))
        (then
          (local.set $cur
            (struct.new $e_let
              (i32.and (local.get $i) (i32.const 7))
              (local.get $cur)
              (struct.new $e_bin
                (i32.rem_u (local.get $i) (i32.const 5))
                (struct.new $e_var (i32.and (local.get $i) (i32.const 7)))
                (struct.new $e_lit (i64.or (i64.and (local.get $s) (i64.const 0xFF)) (i64.const 5))))))
        )
        (else
          (local.set $cur
            (struct.new $e_bin
              (i32.rem_u (i32.wrap_i64 (local.get $s)) (i32.const 5))
              (local.get $cur)
              (struct.new $e_lit (i64.or (i64.and (local.get $s) (i64.const 0x3FF)) (i64.const 1)))))
        )
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $lp (i32.lt_u (local.get $i) (local.get $len)))
    )
    (local.get $cur)
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure, Idempotent, Zero Imports)
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $halt_c (ref $closure))
    (local $stream_env (ref $env_stream))
    (local $pump_c (ref $closure))
    (local $fold_pass_env (ref $env_fold))
    (local $fold_fail_env (ref $env_fold))
    (local $pass_branch (ref $closure))
    (local $fail_branch (ref $closure))
    (local $filter_c (ref $closure))
    (local $entry_c (ref $closure))
    (local $stream_res i64)
    (local $vars (ref $val_arr))
    (local $i i32)
    (local $acc i64)
    (local $tree (ref $expr))
    (local $eval_res i64)

    ;; ------------------------------------------------------------------------
    ;; Phase 1: Assemble cyclic GC CPS stream pipeline & pump 4,096 records
    ;;   entry (xor_rot) -> filter (mod 3 == 0)
    ;;     pass -> affine -> fold_pass -> pump
    ;;     fail -> xor_rot -> fold_fail -> pump
    ;;   pump -> (allocates per-item affine closure -> entry) until 4096 -> halt
    ;; ------------------------------------------------------------------------
    (local.set $halt_c
      (struct.new $closure
        (ref.func $k_halt)
        (struct.new $env_halt (i32.const 0) (i64.const 0x243f6a8885a308d3))))

    (local.set $stream_env
      (struct.new $env_stream
        (i32.const 5)
        (i32.const 0)
        (i32.const 4096)
        (i64.const 0x13198a2e03707344)
        (ref.null $closure)
        (local.get $halt_c)))

    (local.set $pump_c
      (struct.new $closure (ref.func $k_stream_pump) (local.get $stream_env)))

    (local.set $fold_pass_env
      (struct.new $env_fold (i32.const 4) (i64.const 0xcbf29ce484222325) (i32.const 0) (local.get $pump_c)))
    (local.set $fold_fail_env
      (struct.new $env_fold (i32.const 4) (i64.const 0x84222325cbf29ce4) (i32.const 0) (local.get $pump_c)))

    (local.set $pass_branch
      (struct.new $closure
        (ref.func $k_affine)
        (struct.new $env_affine
          (i32.const 1)
          (i64.const 6364136223846793005)
          (i64.const 1442695040888963407)
          (struct.new $closure (ref.func $k_fold) (local.get $fold_pass_env)))))

    (local.set $fail_branch
      (struct.new $closure
        (ref.func $k_xor_rot)
        (struct.new $env_xor_rot
          (i32.const 2)
          (i64.const 0xa5a5a5a55a5a5a5a)
          (i64.const 17)
          (struct.new $closure (ref.func $k_fold) (local.get $fold_fail_env)))))

    (local.set $filter_c
      (struct.new $closure
        (ref.func $k_filter)
        (struct.new $env_filter
          (i32.const 3)
          (i64.const 3)
          (i64.const 0)
          (local.get $pass_branch)
          (local.get $fail_branch))))

    (local.set $entry_c
      (struct.new $closure
        (ref.func $k_xor_rot)
        (struct.new $env_xor_rot
          (i32.const 2)
          (i64.const 0x517cc1b727220a95)
          (i64.const 23)
          (local.get $filter_c))))

    ;; Close the cyclic GC closure reference
    (struct.set $env_stream $entry (local.get $stream_env) (local.get $entry_c))

    ;; Execute 4,096-record CPS pipeline
    (local.set $stream_res (call $apply_closure (local.get $pump_c) (i64.const 0xdeadbeefcafebabe)))

    ;; Combine both fold accumulators & counts
    (local.set $acc (call $splitmix64 (i64.xor (local.get $stream_res) (struct.get $env_fold $acc (local.get $fold_pass_env)))))
    (local.set $acc (call $splitmix64 (i64.xor (local.get $acc) (struct.get $env_fold $acc (local.get $fold_fail_env)))))
    (local.set $acc (i64.xor (local.get $acc)
      (i64.shl (i64.extend_i32_u (struct.get $env_fold $count (local.get $fold_pass_env))) (i64.const 16))))

    ;; ------------------------------------------------------------------------
    ;; Phase 2: CPS AST Evaluation (24 balanced trees + 8 deep chains of 512)
    ;; ------------------------------------------------------------------------
    (local.set $vars (array.new $val_arr (i64.const 0) (i32.const 8)))
    (local.set $i (i32.const 0))
    (loop $init_vars
      (array.set $val_arr (local.get $vars) (local.get $i)
        (i64.add (i64.mul (i64.extend_i32_u (local.get $i)) (i64.const 131)) (i64.const 7)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $init_vars (i32.lt_u (local.get $i) (i32.const 8)))
    )

    ;; Evaluate 24 balanced GC ASTs (depth 8 -> ~200-400 nodes each) in pure CPS
    (local.set $i (i32.const 0))
    (loop $trees_lp
      (local.set $tree (call $build_tree (i32.const 8) (i64.xor (local.get $acc) (i64.extend_i32_u (local.get $i)))))
      (local.set $eval_res (call $eval_cps (local.get $tree) (local.get $vars) (local.get $halt_c)))
      (local.set $acc (call $splitmix64 (i64.xor (local.get $acc) (local.get $eval_res))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $trees_lp (i32.lt_u (local.get $i) (i32.const 24)))
    )

    ;; Evaluate 8 deep left-skewed GC AST chains of depth 512 in pure CPS (O(1) call stack!)
    (local.set $i (i32.const 0))
    (loop $chains_lp
      (local.set $tree (call $build_deep_chain (i32.const 512) (i64.xor (local.get $acc) (i64.extend_i32_u (local.get $i)))))
      (local.set $eval_res (call $eval_cps (local.get $tree) (local.get $vars) (local.get $halt_c)))
      (local.set $acc (call $splitmix64 (i64.xor (local.get $acc) (local.get $eval_res))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $chains_lp (i32.lt_u (local.get $i) (i32.const 8)))
    )

    (local.get $acc)
  )
)
