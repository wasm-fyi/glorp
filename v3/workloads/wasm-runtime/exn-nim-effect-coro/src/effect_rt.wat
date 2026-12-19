(module
  ;; Wasm 3.0 Algebraic-Effect Runtime:
  ;;   - Exception tags ($eff_yield, $eff_raise, $eff_abort)
  ;;   - try_table delimited handlers (catch, catch_ref, catch_all)
  ;;   - Tail-call coroutine trampoline (return_call)
  ;;   - Multivalue (result i32 i32) state/status dispatch
  (import "env" "memory" (memory $mem 1))
  (import "env" "__indirect_function_table" (table $tbl 1 funcref))

  (type $coro_step_t (func (param i32 i32) (result i32)))
  (type $mv_step_t (func (param i32 i32) (result i32 i32)))

  (tag $eff_yield (param i32 i32))
  (tag $eff_raise (param i32 i32))
  (tag $eff_abort (param i32))

  ;; Perform Yield effect: suspends coroutine with (val, next_pc)
  (func (export "eff_throw_yield") (param $val i32) (param $next_pc i32)
    (local.get $val)
    (local.get $next_pc)
    (throw $eff_yield)
  )

  ;; Perform Raise / Fail effect: unwinds to enclosing try_table handler
  (func (export "eff_throw_raise") (param $code i32) (param $payload i32)
    (local.get $code)
    (local.get $payload)
    (throw $eff_raise)
  )

  ;; Perform Abort effect
  (func (export "eff_throw_abort") (param $code i32)
    (local.get $code)
    (throw $eff_abort)
  )

  ;; Multivalue effect step classifier: returns (tag_kind, packed_val)
  (func $mv_classify (param $code i32) (param $payload i32) (result i32 i32)
    (if (result i32 i32) (i32.lt_s (local.get $code) (i32.const 100))
      (then (i32.const 1) (i32.add (local.get $code) (i32.mul (local.get $payload) (i32.const 31))))
      (else (i32.const 2) (i32.xor (local.get $code) (local.get $payload)))
    )
  )

  ;; Tail-recursive coroutine trampoline:
  ;; Repeatedly executes step_fn(env_ptr, pc) inside try_table:
  ;;   - Normal return (pc >= 0): tail-resumes at returned pc (if 0x7fffffff, completes)
  ;;   - $eff_yield(val, next_pc): folds val into FNV-1a acc (stored at env_ptr[0..7]),
  ;;     increments yield_count (env_ptr[8..11]), and tail-calls next_pc!
  ;;   - $eff_raise(code, payload): invokes mv_classify multivalue handler, records error,
  ;;     and tail-calls resume pc = payload & 0xffff!
  ;;   - $eff_abort(code): exits cleanly with abort code mixed in.
  (func $coro_trampoline
    (param $fn_idx i32) (param $env_ptr i32) (param $pc i32) (param $acc i64) (param $steps i32)
    (result i64)
    (local $next_pc i32)
    (local $v0 i32)
    (local $v1 i32)
    (local $kind i32)
    (local $mixed i32)

    (if (i32.le_s (local.get $steps) (i32.const 0))
      (then (return (local.get $acc)))
    )

    ;; Try executing one step inside delimited try_table handler
    (block $on_abort (result i32)
      (block $on_raise (result i32 i32)
        (block $on_yield (result i32 i32)
          (try_table
            (catch $eff_yield $on_yield)
            (catch $eff_raise $on_raise)
            (catch $eff_abort $on_abort)
            (local.set $next_pc
              (call_indirect $tbl (type $coro_step_t) (local.get $env_ptr) (local.get $pc) (local.get $fn_idx)))
          )
          ;; Normal completion or explicit next_pc
          (if (i32.eq (local.get $next_pc) (i32.const -1))
            (then (return (local.get $acc)))
          )
          (return_call $coro_trampoline
            (local.get $fn_idx)
            (local.get $env_ptr)
            (local.get $next_pc)
            (i64.mul
              (i64.xor (local.get $acc) (i64.extend_i32_u (local.get $next_pc)))
              (i64.const 1099511628211))
            (i32.sub (local.get $steps) (i32.const 1)))
        )
        ;; $on_yield (val, next_pc)
        (local.set $next_pc)
        (local.set $v0)
        ;; Increment yield counter at env_ptr[0]
        (i32.store (local.get $env_ptr) (i32.add (i32.load (local.get $env_ptr)) (i32.const 1)))
        (return_call $coro_trampoline
          (local.get $fn_idx)
          (local.get $env_ptr)
          (local.get $next_pc)
          (i64.mul
            (i64.xor (local.get $acc) (i64.extend_i32_s (local.get $v0)))
            (i64.const 1099511628211))
          (i32.sub (local.get $steps) (i32.const 1)))
      )
      ;; $on_raise (code, payload) -> multivalue handler dispatch
      (local.set $v1)
      (local.set $v0)
      (call $mv_classify (local.get $v0) (local.get $v1))
      (local.set $mixed)
      (local.set $kind)
      ;; Increment raise counter at env_ptr[4]
      (i32.store offset=4 (local.get $env_ptr) (i32.add (i32.load offset=4 (local.get $env_ptr)) (i32.const 1)))
      (return_call $coro_trampoline
        (local.get $fn_idx)
        (local.get $env_ptr)
        (i32.and (local.get $v1) (i32.const 0x7fff))
        (i64.mul
          (i64.xor (local.get $acc) (i64.extend_i32_u (i32.xor (local.get $kind) (local.get $mixed))))
          (i64.const 1099511628211))
        (i32.sub (local.get $steps) (i32.const 1)))
    )
    ;; $on_abort (code)
    (local.set $v0)
    (i32.store offset=8 (local.get $env_ptr) (i32.add (i32.load offset=8 (local.get $env_ptr)) (i32.const 1)))
    (i64.xor (local.get $acc) (i64.extend_i32_u (local.get $v0)))
  )

  (func (export "eff_run_coro") (param $fn_idx i32) (param $env_ptr i32) (param $start_pc i32) (param $max_steps i32) (result i64)
    (return_call $coro_trampoline
      (local.get $fn_idx)
      (local.get $env_ptr)
      (local.get $start_pc)
      (i64.const 0xcbf29ce484222325)
      (local.get $max_steps))
  )

  ;; Delimited try_table wrapper for backtracking search probes:
  ;; Calls probe_fn(env_ptr, depth). Returns (status=0, res) on normal return,
  ;; or (status=1, fail_code) if $eff_raise was thrown.
  (func $try_probe_mv (param $fn_idx i32) (param $env_ptr i32) (param $depth i32) (result i32 i32)
    (local $res i32)
    (local $code i32)
    (local $payload i32)
    (block $failed (result i32 i32)
      (try_table (catch $eff_raise $failed)
        (local.set $res
          (call_indirect $tbl (type $coro_step_t) (local.get $env_ptr) (local.get $depth) (local.get $fn_idx)))
      )
      (return (i32.const 0) (local.get $res))
    )
    (local.set $payload)
    (local.set $code)
    (return (i32.const 1) (i32.xor (local.get $code) (local.get $payload)))
  )

  (func (export "eff_try_probe") (param $fn_idx i32) (param $env_ptr i32) (param $depth i32) (result i64)
    (local $st i32)
    (local $val i32)
    (call $try_probe_mv (local.get $fn_idx) (local.get $env_ptr) (local.get $depth))
    (local.set $val)
    (local.set $st)
    (i64.or
      (i64.extend_i32_u (local.get $st))
      (i64.shl (i64.extend_i32_u (local.get $val)) (i64.const 32)))
  )
)
