(module
  ;; ==========================================================================
  ;; WasmGC JS Event-Loop & Microtask Promise-Reaction Queue Runtime
  ;; Uses WasmGC structs/arrays, typed-function-references (call_ref), and
  ;; reference-types (ref.null, ref.as_non_null, br_on_null).
  ;; ==========================================================================
  (rec
    (type $reaction_fn (func (param (ref null $promise)) (param i32) (param i32) (result i32)))

    (type $reaction (struct
      (field $fn (ref $reaction_fn))
      (field $arg i32)
      (field $child (ref null $promise))
      (field $next (mut (ref null $reaction)))
    ))

    (type $promise (struct
      (field $id i32)
      (field $state (mut i32))   ;; 0=pending, 1=fulfilled, 2=rejected
      (field $value (mut i32))
      (field $r_head (mut (ref null $reaction)))
      (field $r_tail (mut (ref null $reaction)))
    ))

    (type $macro_task (struct
      (field $id i32)
      (field $kind i32)          ;; 0=timer, 1=io, 2=raf, 3=postmsg
      (field $due i32)
      (field $fn (ref $reaction_fn))
      (field $target (ref null $promise))
      (field $arg i32)
      (field $next (mut (ref null $macro_task)))
    ))

    (type $micro_task (struct
      (field $fn (ref $reaction_fn))
      (field $target (ref null $promise))
      (field $child (ref null $promise))
      (field $arg i32)
      (field $val i32)
      (field $depth i32)
      (field $next (mut (ref null $micro_task)))
    ))

    (type $promise_tbl (array (mut (ref null $promise))))
    (type $barrier_arr (array (mut i32)))
  )

  (global $MAX_PROMISES i32 (i32.const 512))
  (global $promises (mut (ref null $promise_tbl)) (ref.null $promise_tbl))
  (global $barrier_rem (mut (ref null $barrier_arr)) (ref.null $barrier_arr))
  (global $barrier_acc (mut (ref null $barrier_arr)) (ref.null $barrier_arr))
  (global $p_count (mut i32) (i32.const 0))

  (global $macro_head (mut (ref null $macro_task)) (ref.null $macro_task))
  (global $macro_tail (mut (ref null $macro_task)) (ref.null $macro_task))
  (global $macro_seq (mut i32) (i32.const 0))

  (global $micro_head (mut (ref null $micro_task)) (ref.null $micro_task))
  (global $micro_tail (mut (ref null $micro_task)) (ref.null $micro_task))

  (global $tick_now (mut i32) (i32.const 0))
  (global $macros_run (mut i32) (i32.const 0))
  (global $micros_run (mut i32) (i32.const 0))
  (global $max_depth (mut i32) (i32.const 0))
  (global $unhandled_rej (mut i32) (i32.const 0))
  (global $trace_hash (mut i32) (i32.const 0))

  (elem declare func
    $fn_resolve_mix
    $fn_chain_spawn
    $fn_reject_recover
    $fn_timer_tick
    $fn_io_callback
    $fn_barrier_join
  )

  (func $mix_hash (param $x i32)
    (local $h i32)
    (local.set $h (i32.xor (global.get $trace_hash) (local.get $x)))
    (local.set $h (i32.mul (local.get $h) (i32.const 16777619)))
    (global.set $trace_hash (i32.xor (local.get $h) (i32.shr_u (local.get $h) (i32.const 13))))
  )

  (func $pick_fn (param $kind i32) (result (ref $reaction_fn))
    (if (i32.eq (local.get $kind) (i32.const 0)) (then (return (ref.func $fn_resolve_mix))))
    (if (i32.eq (local.get $kind) (i32.const 1)) (then (return (ref.func $fn_chain_spawn))))
    (if (i32.eq (local.get $kind) (i32.const 2)) (then (return (ref.func $fn_reject_recover))))
    (if (i32.eq (local.get $kind) (i32.const 3)) (then (return (ref.func $fn_timer_tick))))
    (if (i32.eq (local.get $kind) (i32.const 4)) (then (return (ref.func $fn_io_callback))))
    (ref.func $fn_barrier_join)
  )

  (func $push_micro
    (param $fn (ref $reaction_fn))
    (param $target (ref null $promise))
    (param $child (ref null $promise))
    (param $arg i32)
    (param $val i32)
    (param $depth i32)
    (local $node (ref $micro_task))
    (local.set $node
      (struct.new $micro_task
        (local.get $fn)
        (local.get $target)
        (local.get $child)
        (local.get $arg)
        (local.get $val)
        (local.get $depth)
        (ref.null $micro_task)
      )
    )
    (if (ref.is_null (global.get $micro_tail))
      (then
        (global.set $micro_head (local.get $node))
        (global.set $micro_tail (local.get $node))
      )
      (else
        (struct.set $micro_task $next (ref.as_non_null (global.get $micro_tail)) (local.get $node))
        (global.set $micro_tail (local.get $node))
      )
    )
    (if (i32.gt_s (local.get $depth) (global.get $max_depth))
      (then (global.set $max_depth (local.get $depth)))
    )
  )

  (func $settle_internal (param $p (ref $promise)) (param $state i32) (param $val i32) (param $depth i32)
    (local $r (ref null $reaction))
    (local $rn (ref $reaction))
    (if (i32.ne (struct.get $promise $state (local.get $p)) (i32.const 0))
      (then (return))
    )
    (struct.set $promise $state (local.get $p) (local.get $state))
    (struct.set $promise $value (local.get $p) (local.get $val))
    (call $mix_hash (i32.xor (struct.get $promise $id (local.get $p)) (local.get $val)))

    (local.set $r (struct.get $promise $r_head (local.get $p)))
    (if (i32.and (i32.eq (local.get $state) (i32.const 2)) (ref.is_null (local.get $r)))
      (then (global.set $unhandled_rej (i32.add (global.get $unhandled_rej) (i32.const 1))))
    )
    (block $done
      (loop $lp
        (local.set $rn (br_on_null $done (local.get $r)))
        (call $push_micro
          (struct.get $reaction $fn (local.get $rn))
          (struct.get $reaction $child (local.get $rn))
          (local.get $p)
          (struct.get $reaction $arg (local.get $rn))
          (local.get $val)
          (i32.add (local.get $depth) (i32.const 1))
        )
        (local.set $r (struct.get $reaction $next (local.get $rn)))
        (br $lp)
      )
    )
    (struct.set $promise $r_head (local.get $p) (ref.null $reaction))
    (struct.set $promise $r_tail (local.get $p) (ref.null $reaction))
  )

  ;; Handler 0: Fulfill/mix value and settle target promise
  (func $fn_resolve_mix (type $reaction_fn) (param $target (ref null $promise)) (param $arg i32) (param $val i32) (result i32)
    (local $out i32)
    (local $tp (ref $promise))
    (local.set $out
      (i32.xor (i32.add (i32.mul (local.get $val) (i32.const 1103515245)) (local.get $arg)) (i32.const 0x5bd1e995))
    )
    (block $no_target
      (local.set $tp (br_on_null $no_target (local.get $target)))
      (call $settle_internal (local.get $tp) (i32.const 1) (local.get $out) (i32.const 1))
    )
    (local.get $out)
  )

  ;; Handler 1: Spawn nested microtasks up to depth 4, then settle target
  (func $fn_chain_spawn (type $reaction_fn) (param $target (ref null $promise)) (param $arg i32) (param $val i32) (result i32)
    (local $rem i32)
    (local $next_val i32)
    (local $tp (ref $promise))
    (local.set $rem (i32.and (local.get $arg) (i32.const 7)))
    (local.set $next_val (i32.xor (i32.rotl (local.get $val) (i32.const 5)) (local.get $arg)))
    (if (i32.gt_s (local.get $rem) (i32.const 0))
      (then
        (call $push_micro
          (ref.func $fn_chain_spawn)
          (local.get $target)
          (ref.null $promise)
          (i32.or (i32.and (local.get $arg) (i32.const -8)) (i32.sub (local.get $rem) (i32.const 1)))
          (local.get $next_val)
          (i32.add (i32.const 1) (local.get $rem))
        )
        (return (local.get $next_val))
      )
    )
    (block $no_target
      (local.set $tp (br_on_null $no_target (local.get $target)))
      (call $settle_internal (local.get $tp) (i32.const 1) (local.get $next_val) (i32.const 2))
    )
    (local.get $next_val)
  )

  ;; Handler 2: Reject/recover handler
  (func $fn_reject_recover (type $reaction_fn) (param $target (ref null $promise)) (param $arg i32) (param $val i32) (result i32)
    (local $tp (ref $promise))
    (local $out i32)
    (local.set $out (i32.xor (local.get $val) (i32.mul (local.get $arg) (i32.const 2654435761))))
    (block $no_target
      (local.set $tp (br_on_null $no_target (local.get $target)))
      (if (i32.eq (i32.and (local.get $arg) (i32.const 1)) (i32.const 0))
        (then (call $settle_internal (local.get $tp) (i32.const 1) (local.get $out) (i32.const 1)))
        (else (call $settle_internal (local.get $tp) (i32.const 2) (local.get $out) (i32.const 1)))
      )
    )
    (local.get $out)
  )

  ;; Handler 3: Timer macrotask tick
  (func $fn_timer_tick (type $reaction_fn) (param $target (ref null $promise)) (param $arg i32) (param $val i32) (result i32)
    (local $tp (ref $promise))
    (local $v i32)
    (local.set $v (i32.add (i32.mul (global.get $tick_now) (i32.const 31337)) (local.get $arg)))
    (block $no_target
      (local.set $tp (br_on_null $no_target (local.get $target)))
      (call $settle_internal (local.get $tp) (i32.const 1) (local.get $v) (i32.const 0))
    )
    ;; Enqueue extra queueMicrotask
    (call $push_micro (ref.func $fn_resolve_mix) (ref.null $promise) (ref.null $promise) (local.get $arg) (local.get $v) (i32.const 1))
    (local.get $v)
  )

  ;; Handler 4: IO completion macrotask
  (func $fn_io_callback (type $reaction_fn) (param $target (ref null $promise)) (param $arg i32) (param $val i32) (result i32)
    (local $tp (ref $promise))
    (local $v i32)
    (local.set $v (i32.xor (i32.mul (local.get $arg) (i32.const 0x45d9f3b)) (global.get $macros_run)))
    (block $no_target
      (local.set $tp (br_on_null $no_target (local.get $target)))
      (if (i32.eq (i32.and (local.get $arg) (i32.const 15)) (i32.const 13))
        (then (call $settle_internal (local.get $tp) (i32.const 2) (local.get $v) (i32.const 0)))
        (else (call $settle_internal (local.get $tp) (i32.const 1) (local.get $v) (i32.const 0)))
      )
    )
    (local.get $v)
  )

  ;; Handler 5: Promise.all / barrier fan-in join (arg encodes barrier slot 0..63)
  (func $fn_barrier_join (type $reaction_fn) (param $target (ref null $promise)) (param $arg i32) (param $val i32) (result i32)
    (local $slot i32)
    (local $rem i32)
    (local $acc i32)
    (local $tp (ref $promise))
    (local $arr_rem (ref $barrier_arr))
    (local $arr_acc (ref $barrier_arr))
    (local.set $slot (i32.and (local.get $arg) (i32.const 63)))
    (local.set $arr_rem (ref.as_non_null (global.get $barrier_rem)))
    (local.set $arr_acc (ref.as_non_null (global.get $barrier_acc)))
    (local.set $rem (i32.sub (array.get $barrier_arr (local.get $arr_rem) (local.get $slot)) (i32.const 1)))
    (local.set $acc (i32.xor (i32.rotl (array.get $barrier_arr (local.get $arr_acc) (local.get $slot)) (i32.const 7)) (local.get $val)))
    (array.set $barrier_arr (local.get $arr_rem) (local.get $slot) (local.get $rem))
    (array.set $barrier_arr (local.get $arr_acc) (local.get $slot) (local.get $acc))
    (if (i32.le_s (local.get $rem) (i32.const 0))
      (then
        (block $no_target
          (local.set $tp (br_on_null $no_target (local.get $target)))
          (call $settle_internal (local.get $tp) (i32.const 1) (local.get $acc) (i32.const 1))
        )
      )
    )
    (local.get $acc)
  )

  (func (export "el_gc_reset")
    (global.set $promises (array.new $promise_tbl (ref.null $promise) (global.get $MAX_PROMISES)))
    (global.set $barrier_rem (array.new $barrier_arr (i32.const 0) (i32.const 64)))
    (global.set $barrier_acc (array.new $barrier_arr (i32.const 0) (i32.const 64)))
    (global.set $p_count (i32.const 0))
    (global.set $macro_head (ref.null $macro_task))
    (global.set $macro_tail (ref.null $macro_task))
    (global.set $macro_seq (i32.const 0))
    (global.set $micro_head (ref.null $micro_task))
    (global.set $micro_tail (ref.null $micro_task))
    (global.set $tick_now (i32.const 0))
    (global.set $macros_run (i32.const 0))
    (global.set $micros_run (i32.const 0))
    (global.set $max_depth (i32.const 0))
    (global.set $unhandled_rej (i32.const 0))
    (global.set $trace_hash (i32.const 0x811c9dc5))
  )

  (func (export "el_gc_init_barrier") (param $slot i32) (param $count i32)
    (local $s i32)
    (local.set $s (i32.and (local.get $slot) (i32.const 63)))
    (array.set $barrier_arr (ref.as_non_null (global.get $barrier_rem)) (local.get $s) (local.get $count))
    (array.set $barrier_arr (ref.as_non_null (global.get $barrier_acc)) (local.get $s) (i32.const 0x12345678))
  )

  (func (export "el_gc_new_promise") (result i32)
    (local $id i32)
    (local $p (ref $promise))
    (local.set $id (global.get $p_count))
    (if (i32.ge_u (local.get $id) (global.get $MAX_PROMISES)) (then (return (i32.const -1))))
    (local.set $p (struct.new $promise (local.get $id) (i32.const 0) (i32.const 0) (ref.null $reaction) (ref.null $reaction)))
    (array.set $promise_tbl (ref.as_non_null (global.get $promises)) (local.get $id) (local.get $p))
    (global.set $p_count (i32.add (local.get $id) (i32.const 1)))
    (local.get $id)
  )

  (func (export "el_gc_then") (param $pid i32) (param $handler_kind i32) (param $arg i32) (param $child_pid i32)
    (local $p (ref $promise))
    (local $child (ref null $promise))
    (local $r (ref $reaction))
    (local $fn (ref $reaction_fn))
    (local $st i32)
    (local.set $p (ref.as_non_null (array.get $promise_tbl (ref.as_non_null (global.get $promises)) (local.get $pid))))
    (if (i32.ge_s (local.get $child_pid) (i32.const 0))
      (then (local.set $child (array.get $promise_tbl (ref.as_non_null (global.get $promises)) (local.get $child_pid))))
      (else (local.set $child (ref.null $promise)))
    )
    (local.set $fn (call $pick_fn (local.get $handler_kind)))
    (local.set $st (struct.get $promise $state (local.get $p)))
    (if (i32.ne (local.get $st) (i32.const 0))
      (then
        (call $push_micro (local.get $fn) (local.get $child) (local.get $p) (local.get $arg) (struct.get $promise $value (local.get $p)) (i32.const 1))
        (return)
      )
    )
    (local.set $r (struct.new $reaction (local.get $fn) (local.get $arg) (local.get $child) (ref.null $reaction)))
    (if (ref.is_null (struct.get $promise $r_tail (local.get $p)))
      (then
        (struct.set $promise $r_head (local.get $p) (local.get $r))
        (struct.set $promise $r_tail (local.get $p) (local.get $r))
      )
      (else
        (struct.set $reaction $next (ref.as_non_null (struct.get $promise $r_tail (local.get $p))) (local.get $r))
        (struct.set $promise $r_tail (local.get $p) (local.get $r))
      )
    )
  )

  (func (export "el_gc_enqueue_macro") (param $kind i32) (param $due i32) (param $handler_kind i32) (param $pid i32) (param $arg i32)
    (local $target (ref null $promise))
    (local $node (ref $macro_task))
    (if (i32.ge_s (local.get $pid) (i32.const 0))
      (then (local.set $target (array.get $promise_tbl (ref.as_non_null (global.get $promises)) (local.get $pid))))
      (else (local.set $target (ref.null $promise)))
    )
    (local.set $node
      (struct.new $macro_task
        (global.get $macro_seq)
        (local.get $kind)
        (local.get $due)
        (call $pick_fn (local.get $handler_kind))
        (local.get $target)
        (local.get $arg)
        (ref.null $macro_task)
      )
    )
    (global.set $macro_seq (i32.add (global.get $macro_seq) (i32.const 1)))
    (if (ref.is_null (global.get $macro_tail))
      (then
        (global.set $macro_head (local.get $node))
        (global.set $macro_tail (local.get $node))
      )
      (else
        (struct.set $macro_task $next (ref.as_non_null (global.get $macro_tail)) (local.get $node))
        (global.set $macro_tail (local.get $node))
      )
    )
  )

  (func (export "el_gc_enqueue_micro") (param $handler_kind i32) (param $pid i32) (param $arg i32) (param $depth i32)
    (local $target (ref null $promise))
    (if (i32.ge_s (local.get $pid) (i32.const 0))
      (then (local.set $target (array.get $promise_tbl (ref.as_non_null (global.get $promises)) (local.get $pid))))
      (else (local.set $target (ref.null $promise)))
    )
    (call $push_micro (call $pick_fn (local.get $handler_kind)) (local.get $target) (ref.null $promise) (local.get $arg) (local.get $arg) (local.get $depth))
  )

  (func (export "el_gc_settle") (param $pid i32) (param $state i32) (param $val i32)
    (local $p (ref $promise))
    (local.set $p (ref.as_non_null (array.get $promise_tbl (ref.as_non_null (global.get $promises)) (local.get $pid))))
    (call $settle_internal (local.get $p) (local.get $state) (local.get $val) (i32.const 0))
  )

  (func $drain_microtasks
    (local $m (ref $micro_task))
    (local $res i32)
    (block $done
      (loop $lp
        (local.set $m (br_on_null $done (global.get $micro_head)))
        (global.set $micro_head (struct.get $micro_task $next (local.get $m)))
        (if (ref.is_null (global.get $micro_head))
          (then (global.set $micro_tail (ref.null $micro_task)))
        )
        (local.set $res
          (call_ref $reaction_fn
            (struct.get $micro_task $target (local.get $m))
            (struct.get $micro_task $arg (local.get $m))
            (struct.get $micro_task $val (local.get $m))
            (struct.get $micro_task $fn (local.get $m))
          )
        )
        (call $mix_hash (local.get $res))
        (global.set $micros_run (i32.add (global.get $micros_run) (i32.const 1)))
        (br $lp)
      )
    )
  )

  (func (export "el_gc_run_loop") (param $max_ticks i32) (result i32)
    (local $ticks i32)
    (local $t (ref $macro_task))
    (local $res i32)
    ;; Initial microtask checkpoint before first macrotask
    (call $drain_microtasks)
    (local.set $ticks (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $ticks) (local.get $max_ticks)))
        (local.set $t (br_on_null $done (global.get $macro_head)))
        (global.set $macro_head (struct.get $macro_task $next (local.get $t)))
        (if (ref.is_null (global.get $macro_head))
          (then (global.set $macro_tail (ref.null $macro_task)))
        )
        (if (i32.gt_s (struct.get $macro_task $due (local.get $t)) (global.get $tick_now))
          (then (global.set $tick_now (struct.get $macro_task $due (local.get $t))))
        )
        (local.set $res
          (call_ref $reaction_fn
            (struct.get $macro_task $target (local.get $t))
            (struct.get $macro_task $arg (local.get $t))
            (struct.get $macro_task $id (local.get $t))
            (struct.get $macro_task $fn (local.get $t))
          )
        )
        (call $mix_hash (local.get $res))
        (global.set $macros_run (i32.add (global.get $macros_run) (i32.const 1)))
        ;; HTML event-loop checkpoint: drain all microtasks after each macrotask
        (call $drain_microtasks)
        (local.set $ticks (i32.add (local.get $ticks) (i32.const 1)))
        (br $lp)
      )
    )
    (global.get $trace_hash)
  )

  (func (export "el_gc_get_promise_state") (param $pid i32) (result i32)
    (struct.get $promise $state (ref.as_non_null (array.get $promise_tbl (ref.as_non_null (global.get $promises)) (local.get $pid))))
  )

  (func (export "el_gc_get_promise_val") (param $pid i32) (result i32)
    (struct.get $promise $value (ref.as_non_null (array.get $promise_tbl (ref.as_non_null (global.get $promises)) (local.get $pid))))
  )

  (func (export "el_gc_get_stat") (param $which i32) (result i32)
    (if (i32.eq (local.get $which) (i32.const 0)) (then (return (global.get $macros_run))))
    (if (i32.eq (local.get $which) (i32.const 1)) (then (return (global.get $micros_run))))
    (if (i32.eq (local.get $which) (i32.const 2)) (then (return (global.get $max_depth))))
    (if (i32.eq (local.get $which) (i32.const 3)) (then (return (global.get $unhandled_rej))))
    (global.get $trace_hash)
  )
)
