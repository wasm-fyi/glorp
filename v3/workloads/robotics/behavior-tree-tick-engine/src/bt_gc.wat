(module
  (import "env" "memory" (memory $mem0 i64 1))

  ;; Heterogeneous WasmGC BehaviorTree node hierarchy + typed blackboard refs + tail-call dispatch
  (rec
    ;; Status codes: 0 = FAILURE, 1 = SUCCESS, 2 = RUNNING
    ;; Blackboard typed value box (GC heap object)
    (type $bb_val (sub (struct
      (field $key i32)
      (field $ival (mut i32))
      (field $fval (mut f32))
    )))
    (type $bb_arr (array (mut (ref null $bb_val))))

    ;; Typed tick function reference
    (type $tick_fn (func (param (ref $bt_node) (ref $bb_arr) i32) (result i32)))

    ;; Base BehaviorTree node
    (type $bt_node (sub (struct
      (field $id i32)
      (field $tick_cb (ref $tick_fn))
      (field $last_status (mut i32))
      (field $tick_count (mut i32))
    )))

    (type $node_arr (array (mut (ref null $bt_node))))

    ;; Composite node (Sequence=0, Fallback=1, ReactiveSequence=2, ReactiveFallback=3)
    (type $bt_composite (sub $bt_node (struct
      (field $id i32)
      (field $tick_cb (ref $tick_fn))
      (field $last_status (mut i32))
      (field $tick_count (mut i32))
      (field $kind i32)
      (field $running_idx (mut i32))
      (field $children (ref $node_arr))
    )))

    ;; Decorator node (Inverter=0, RetryN=1, Cooldown=2)
    (type $bt_decorator (sub $bt_node (struct
      (field $id i32)
      (field $tick_cb (ref $tick_fn))
      (field $last_status (mut i32))
      (field $tick_count (mut i32))
      (field $dec_kind i32)
      (field $param_i (mut i32))
      (field $aux_i (mut i32))
      (field $child (ref $bt_node))
    )))

    ;; Leaf node (Condition/Action reading/mutating typed GC blackboard refs)
    (type $bt_leaf (sub $bt_node (struct
      (field $id i32)
      (field $tick_cb (ref $tick_fn))
      (field $last_status (mut i32))
      (field $tick_count (mut i32))
      (field $op_code i32)
      (field $bb_slot i32)
      (field $thresh f32)
      (field $progress (mut i32))
    )))
  )

  (elem declare func $tick_composite $tick_decorator $tick_leaf)

  (global $bb (mut (ref null $bb_arr)) (ref.null $bb_arr))
  (global $root (mut (ref null $bt_node)) (ref.null $bt_node))
  (global $stat_total_ticks (mut i64) (i64.const 0))
  (global $stat_halted (mut i64) (i64.const 0))
  (global $stat_retries (mut i64) (i64.const 0))

  ;; Halt subtree recursively when reactive parent switches branch
  (func $halt_node (param $n (ref $bt_node))
    (local $comp (ref $bt_composite))
    (local $dec (ref $bt_decorator))
    (local $leaf (ref $bt_leaf))
    (local $i i32)
    (local $len i32)

    (if (i32.eq (struct.get $bt_node $last_status (local.get $n)) (i32.const 2))
      (then
        (global.set $stat_halted (i64.add (global.get $stat_halted) (i64.const 1)))
      )
    )
    (struct.set $bt_node $last_status (local.get $n) (i32.const 0))

    (block $not_comp (result (ref $bt_node))
      (local.set $comp
        (br_on_cast_fail $not_comp (ref $bt_node) (ref $bt_composite) (local.get $n)))
      (struct.set $bt_composite $running_idx (local.get $comp) (i32.const 0))
      (local.set $len (array.len (struct.get $bt_composite $children (local.get $comp))))
      (local.set $i (i32.const 0))
      (block $done
        (loop $lp
          (br_if $done (i32.ge_s (local.get $i) (local.get $len)))
          (call $halt_node
            (ref.as_non_null
              (array.get $node_arr (struct.get $bt_composite $children (local.get $comp)) (local.get $i))))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $lp)
        )
      )
      (return)
    )
    (drop)

    (block $not_dec (result (ref $bt_node))
      (local.set $dec
        (br_on_cast_fail $not_dec (ref $bt_node) (ref $bt_decorator) (local.get $n)))
      (return_call $halt_node (struct.get $bt_decorator $child (local.get $dec)))
    )
    (drop)

    (block $not_leaf (result (ref $bt_node))
      (local.set $leaf
        (br_on_cast_fail $not_leaf (ref $bt_node) (ref $bt_leaf) (local.get $n)))
      (struct.set $bt_leaf $progress (local.get $leaf) (i32.const 0))
      (return)
    )
    (drop)
  )

  ;; Composite tick via typed function reference & tail-call child iteration
  (func $tick_composite (type $tick_fn)
    (param $base (ref $bt_node)) (param $bb_ref (ref $bb_arr)) (param $tick_id i32) (result i32)
    (local $self (ref $bt_composite))
    (local $kind i32)
    (local $children (ref $node_arr))
    (local $len i32)
    (local $i i32)
    (local $child (ref $bt_node))
    (local $st i32)
    (local $j i32)

    (local.set $self (ref.cast (ref $bt_composite) (local.get $base)))
    (struct.set $bt_node $tick_count (local.get $self)
      (i32.add (struct.get $bt_node $tick_count (local.get $self)) (i32.const 1)))
    (global.set $stat_total_ticks (i64.add (global.get $stat_total_ticks) (i64.const 1)))

    (local.set $kind (struct.get $bt_composite $kind (local.get $self)))
    (local.set $children (struct.get $bt_composite $children (local.get $self)))
    (local.set $len (array.len (local.get $children)))

    ;; Reactive nodes (2,3) always start from child 0; stateful nodes (0,1) resume at running_idx
    (if (i32.ge_s (local.get $kind) (i32.const 2))
      (then (local.set $i (i32.const 0)))
      (else (local.set $i (struct.get $bt_composite $running_idx (local.get $self))))
    )

    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $i) (local.get $len)))
        (local.set $child (ref.as_non_null (array.get $node_arr (local.get $children) (local.get $i))))
        (local.set $st
          (call_ref $tick_fn
            (local.get $child) (local.get $bb_ref) (local.get $tick_id)
            (struct.get $bt_node $tick_cb (local.get $child))))

        ;; Sequence (0) & ReactiveSequence (2): stop on FAILURE(0) or RUNNING(2)
        (if (i32.eq (i32.and (local.get $kind) (i32.const 1)) (i32.const 0))
          (then
            (if (i32.eq (local.get $st) (i32.const 0))
              (then
                (struct.set $bt_composite $running_idx (local.get $self) (i32.const 0))
                ;; If reactive, halt any subsequent children that might have been running earlier
                (if (i32.eq (local.get $kind) (i32.const 2))
                  (then
                    (local.set $j (i32.add (local.get $i) (i32.const 1)))
                    (block $hd
                      (loop $hl
                        (br_if $hd (i32.ge_s (local.get $j) (local.get $len)))
                        (call $halt_node (ref.as_non_null (array.get $node_arr (local.get $children) (local.get $j))))
                        (local.set $j (i32.add (local.get $j) (i32.const 1)))
                        (br $hl)
                      )
                    )
                  )
                )
                (struct.set $bt_node $last_status (local.get $self) (i32.const 0))
                (return (i32.const 0))
              )
            )
            (if (i32.eq (local.get $st) (i32.const 2))
              (then
                (struct.set $bt_composite $running_idx (local.get $self) (local.get $i))
                (struct.set $bt_node $last_status (local.get $self) (i32.const 2))
                (return (i32.const 2))
              )
            )
          )
          ;; Fallback (1) & ReactiveFallback (3): stop on SUCCESS(1) or RUNNING(2)
          (else
            (if (i32.eq (local.get $st) (i32.const 1))
              (then
                (struct.set $bt_composite $running_idx (local.get $self) (i32.const 0))
                (if (i32.eq (local.get $kind) (i32.const 3))
                  (then
                    (local.set $j (i32.add (local.get $i) (i32.const 1)))
                    (block $hd2
                      (loop $hl2
                        (br_if $hd2 (i32.ge_s (local.get $j) (local.get $len)))
                        (call $halt_node (ref.as_non_null (array.get $node_arr (local.get $children) (local.get $j))))
                        (local.set $j (i32.add (local.get $j) (i32.const 1)))
                        (br $hl2)
                      )
                    )
                  )
                )
                (struct.set $bt_node $last_status (local.get $self) (i32.const 1))
                (return (i32.const 1))
              )
            )
            (if (i32.eq (local.get $st) (i32.const 2))
              (then
                (struct.set $bt_composite $running_idx (local.get $self) (local.get $i))
                (struct.set $bt_node $last_status (local.get $self) (i32.const 2))
                (return (i32.const 2))
              )
            )
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )

    ;; Completed all children
    (struct.set $bt_composite $running_idx (local.get $self) (i32.const 0))
    (local.set $st (select (i32.const 1) (i32.const 0) (i32.eq (i32.and (local.get $kind) (i32.const 1)) (i32.const 0))))
    (struct.set $bt_node $last_status (local.get $self) (local.get $st))
    (local.get $st)
  )

  ;; Tail-recursive RetryN helper using return_call_ref
  (func $decorator_retry_tail
    (param $dec (ref $bt_decorator))
    (param $child (ref $bt_node))
    (param $bb_ref (ref $bb_arr))
    (param $tick_id i32)
    (param $attempts_left i32)
    (result i32)
    (local $st i32)
    (local.set $st
      (call_ref $tick_fn
        (local.get $child) (local.get $bb_ref) (local.get $tick_id)
        (struct.get $bt_node $tick_cb (local.get $child))))
    (if (i32.ne (local.get $st) (i32.const 0))
      (then (return (local.get $st)))
    )
    (if (i32.le_s (local.get $attempts_left) (i32.const 1))
      (then (return (i32.const 0)))
    )
    (global.set $stat_retries (i64.add (global.get $stat_retries) (i64.const 1)))
    (return_call $decorator_retry_tail
      (local.get $dec) (local.get $child) (local.get $bb_ref) (local.get $tick_id)
      (i32.sub (local.get $attempts_left) (i32.const 1)))
  )

  (func $tick_decorator (type $tick_fn)
    (param $base (ref $bt_node)) (param $bb_ref (ref $bb_arr)) (param $tick_id i32) (result i32)
    (local $self (ref $bt_decorator))
    (local $dk i32)
    (local $child (ref $bt_node))
    (local $st i32)

    (local.set $self (ref.cast (ref $bt_decorator) (local.get $base)))
    (struct.set $bt_node $tick_count (local.get $self)
      (i32.add (struct.get $bt_node $tick_count (local.get $self)) (i32.const 1)))
    (global.set $stat_total_ticks (i64.add (global.get $stat_total_ticks) (i64.const 1)))

    (local.set $dk (struct.get $bt_decorator $dec_kind (local.get $self)))
    (local.set $child (struct.get $bt_decorator $child (local.get $self)))

    ;; Inverter (0)
    (if (i32.eq (local.get $dk) (i32.const 0))
      (then
        (local.set $st
          (call_ref $tick_fn
            (local.get $child) (local.get $bb_ref) (local.get $tick_id)
            (struct.get $bt_node $tick_cb (local.get $child))))
        (if (i32.eq (local.get $st) (i32.const 1)) (then (local.set $st (i32.const 0)))
        (else (if (i32.eq (local.get $st) (i32.const 0)) (then (local.set $st (i32.const 1))))))
        (struct.set $bt_node $last_status (local.get $self) (local.get $st))
        (return (local.get $st))
      )
    )

    ;; RetryN (1)
    (if (i32.eq (local.get $dk) (i32.const 1))
      (then
        (local.set $st
          (call $decorator_retry_tail
            (local.get $self) (local.get $child) (local.get $bb_ref) (local.get $tick_id)
            (struct.get $bt_decorator $param_i (local.get $self))))
        (struct.set $bt_node $last_status (local.get $self) (local.get $st))
        (return (local.get $st))
      )
    )

    ;; Cooldown (2): param_i = cooldown ticks, aux_i = last_success_tick
    (if (i32.lt_s
          (i32.sub (local.get $tick_id) (struct.get $bt_decorator $aux_i (local.get $self)))
          (struct.get $bt_decorator $param_i (local.get $self)))
      (then
        (struct.set $bt_node $last_status (local.get $self) (i32.const 0))
        (return (i32.const 0))
      )
    )
    (local.set $st
      (call_ref $tick_fn
        (local.get $child) (local.get $bb_ref) (local.get $tick_id)
        (struct.get $bt_node $tick_cb (local.get $child))))
    (if (i32.eq (local.get $st) (i32.const 1))
      (then (struct.set $bt_decorator $aux_i (local.get $self) (local.get $tick_id)))
    )
    (struct.set $bt_node $last_status (local.get $self) (local.get $st))
    (local.get $st)
  )

  ;; Leaf execution operating on typed GC blackboard refs
  ;; op_code:
  ;;   0 = Condition fval >= thresh
  ;;   1 = Condition ival == 0 (clear flag)
  ;;   2 = Action multi-tick progress (needs param=int(thresh) ticks, sets bb_slot.ival = 1 when done)
  ;;   3 = Action recharge (increments bb_slot.fval until >= thresh)
  ;;   4 = Action scan/acquire (sets bb_slot.ival = 1 immediately)
  (func $tick_leaf (type $tick_fn)
    (param $base (ref $bt_node)) (param $bb_ref (ref $bb_arr)) (param $tick_id i32) (result i32)
    (local $self (ref $bt_leaf))
    (local $op i32)
    (local $entry (ref $bb_val))
    (local $st i32)
    (local $p i32)

    (local.set $self (ref.cast (ref $bt_leaf) (local.get $base)))
    (struct.set $bt_node $tick_count (local.get $self)
      (i32.add (struct.get $bt_node $tick_count (local.get $self)) (i32.const 1)))
    (global.set $stat_total_ticks (i64.add (global.get $stat_total_ticks) (i64.const 1)))

    (local.set $op (struct.get $bt_leaf $op_code (local.get $self)))
    (local.set $entry (ref.as_non_null (array.get $bb_arr (local.get $bb_ref) (struct.get $bt_leaf $bb_slot (local.get $self)))))

    (local.set $st (i32.const 0))
    (if (i32.eq (local.get $op) (i32.const 0))
      (then
        (local.set $st (select (i32.const 1) (i32.const 0)
          (f32.ge (struct.get $bb_val $fval (local.get $entry)) (struct.get $bt_leaf $thresh (local.get $self)))))
      )
    )
    (if (i32.eq (local.get $op) (i32.const 1))
      (then
        (local.set $st (select (i32.const 1) (i32.const 0)
          (i32.eq (struct.get $bb_val $ival (local.get $entry)) (i32.const 0))))
      )
    )
    (if (i32.eq (local.get $op) (i32.const 2))
      (then
        (local.set $p (i32.add (struct.get $bt_leaf $progress (local.get $self)) (i32.const 1)))
        (struct.set $bt_leaf $progress (local.get $self) (local.get $p))
        (if (i32.ge_s (local.get $p) (i32.trunc_f32_s (struct.get $bt_leaf $thresh (local.get $self))))
          (then
            (struct.set $bt_leaf $progress (local.get $self) (i32.const 0))
            (struct.set $bb_val $ival (local.get $entry) (i32.add (struct.get $bb_val $ival (local.get $entry)) (i32.const 1)))
            (local.set $st (i32.const 1))
          )
          (else
            (local.set $st (i32.const 2))
          )
        )
      )
    )
    (if (i32.eq (local.get $op) (i32.const 3))
      (then
        (struct.set $bb_val $fval (local.get $entry)
          (f32.add (struct.get $bb_val $fval (local.get $entry)) (f32.const 18.0)))
        (if (f32.ge (struct.get $bb_val $fval (local.get $entry)) (struct.get $bt_leaf $thresh (local.get $self)))
          (then (local.set $st (i32.const 1)))
          (else (local.set $st (i32.const 2)))
        )
      )
    )
    (if (i32.eq (local.get $op) (i32.const 4))
      (then
        ;; Fails if tick_id % 5 == 0 (transient sensor occlusion -> triggers RetryN!)
        (if (i32.eq (i32.rem_s (local.get $tick_id) (i32.const 5)) (i32.const 0))
          (then (local.set $st (i32.const 0)))
          (else
            (struct.set $bb_val $ival (local.get $entry) (i32.const 1))
            (local.set $st (i32.const 1))
          )
        )
      )
    )

    (struct.set $bt_node $last_status (local.get $self) (local.get $st))
    (local.get $st)
  )

  ;; Helper constructors
  (func $mk_leaf (param $id i32) (param $op i32) (param $slot i32) (param $thresh f32) (result (ref $bt_node))
    (struct.new $bt_leaf
      (local.get $id) (ref.func $tick_leaf) (i32.const 0) (i32.const 0)
      (local.get $op) (local.get $slot) (local.get $thresh) (i32.const 0))
  )

  (func $mk_comp2 (param $id i32) (param $kind i32) (param $a (ref $bt_node)) (param $b (ref $bt_node)) (result (ref $bt_node))
    (local $arr (ref $node_arr))
    (local.set $arr (array.new_default $node_arr (i32.const 2)))
    (array.set $node_arr (local.get $arr) (i32.const 0) (local.get $a))
    (array.set $node_arr (local.get $arr) (i32.const 1) (local.get $b))
    (struct.new $bt_composite
      (local.get $id) (ref.func $tick_composite) (i32.const 0) (i32.const 0)
      (local.get $kind) (i32.const 0) (local.get $arr))
  )

  (func $mk_comp3 (param $id i32) (param $kind i32) (param $a (ref $bt_node)) (param $b (ref $bt_node)) (param $c (ref $bt_node)) (result (ref $bt_node))
    (local $arr (ref $node_arr))
    (local.set $arr (array.new_default $node_arr (i32.const 3)))
    (array.set $node_arr (local.get $arr) (i32.const 0) (local.get $a))
    (array.set $node_arr (local.get $arr) (i32.const 1) (local.get $b))
    (array.set $node_arr (local.get $arr) (i32.const 2) (local.get $c))
    (struct.new $bt_composite
      (local.get $id) (ref.func $tick_composite) (i32.const 0) (i32.const 0)
      (local.get $kind) (i32.const 0) (local.get $arr))
  )

  (func $mk_dec (param $id i32) (param $dk i32) (param $param i32) (param $child (ref $bt_node)) (result (ref $bt_node))
    (struct.new $bt_decorator
      (local.get $id) (ref.func $tick_decorator) (i32.const 0) (i32.const 0)
      (local.get $dk) (local.get $param) (i32.const -100) (local.get $child))
  )

  ;; Initialize blackboard (6 typed entries) + autonomous mission BehaviorTree
  ;; Blackboard slots:
  ;;   0: battery_pct (fval)
  ;;   1: obstacle_detected (ival: 0=clear, 1=blocked)
  ;;   2: has_target (ival: 0/1)
  ;;   3: gripper_fault (ival: 0=ok, 1=fault)
  ;;   4: delivered_count (ival)
  ;;   5: backoff_count (ival)
  (func (export "bt_init")
    (local $arr (ref $bb_arr))
    (local $i i32)
    (local $safety_branch (ref $bt_node))
    (local $avoid_branch (ref $bt_node))
    (local $mission_seq (ref $bt_node))

    (global.set $stat_total_ticks (i64.const 0))
    (global.set $stat_halted (i64.const 0))
    (global.set $stat_retries (i64.const 0))

    (local.set $arr (array.new_default $bb_arr (i32.const 6)))
    (local.set $i (i32.const 0))
    (block $bd
      (loop $bl
        (br_if $bd (i32.ge_s (local.get $i) (i32.const 6)))
        (array.set $bb_arr (local.get $arr) (local.get $i)
          (struct.new $bb_val (local.get $i) (i32.const 0) (f32.const 0.0)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $bl)
      )
    )
    (struct.set $bb_val $fval (ref.as_non_null (array.get $bb_arr (local.get $arr) (i32.const 0))) (f32.const 85.0))
    (global.set $bb (local.get $arr))

    ;; Branch 1: Inverter(Battery >= 25%) -> RechargeUntil(65%)
    (local.set $safety_branch
      (call $mk_comp2 (i32.const 10) (i32.const 0)
        (call $mk_dec (i32.const 11) (i32.const 0) (i32.const 0)
          (call $mk_leaf (i32.const 12) (i32.const 0) (i32.const 0) (f32.const 25.0)))
        (call $mk_leaf (i32.const 13) (i32.const 3) (i32.const 0) (f32.const 65.0))
      )
    )

    ;; Branch 2: Inverter(ObstacleClear) -> Cooldown(3, Backoff)
    (local.set $avoid_branch
      (call $mk_comp2 (i32.const 20) (i32.const 0)
        (call $mk_dec (i32.const 21) (i32.const 0) (i32.const 0)
          (call $mk_leaf (i32.const 22) (i32.const 1) (i32.const 1) (f32.const 0.0)))
        (call $mk_dec (i32.const 23) (i32.const 2) (i32.const 3)
          (call $mk_leaf (i32.const 24) (i32.const 2) (i32.const 5) (f32.const 2.0)))
      )
    )

    ;; Branch 3: ReactiveSequence(GripperOk, Retry(3, ScanTarget), Sequence(NavToTarget, PickAndDeliver))
    (local.set $mission_seq
      (call $mk_comp3 (i32.const 30) (i32.const 2)
        (call $mk_leaf (i32.const 31) (i32.const 1) (i32.const 3) (f32.const 0.0))
        (call $mk_dec (i32.const 32) (i32.const 1) (i32.const 3)
          (call $mk_leaf (i32.const 33) (i32.const 4) (i32.const 2) (f32.const 0.0)))
        (call $mk_comp2 (i32.const 34) (i32.const 0)
          (call $mk_leaf (i32.const 35) (i32.const 2) (i32.const 4) (f32.const 3.0))
          (call $mk_leaf (i32.const 36) (i32.const 2) (i32.const 4) (f32.const 2.0))
        )
      )
    )

    ;; Root ReactiveFallback
    (global.set $root
      (call $mk_comp3 (i32.const 1) (i32.const 3)
        (local.get $safety_branch)
        (local.get $avoid_branch)
        (local.get $mission_seq)
      )
    )
  )

  (func (export "bt_set_bb") (param $slot i32) (param $ival i32) (param $fval f32)
    (local $entry (ref $bb_val))
    (local.set $entry (ref.as_non_null (array.get $bb_arr (ref.as_non_null (global.get $bb)) (local.get $slot))))
    (struct.set $bb_val $ival (local.get $entry) (local.get $ival))
    (struct.set $bb_val $fval (local.get $entry) (local.get $fval))
  )

  (func (export "bt_get_bb_i") (param $slot i32) (result i32)
    (struct.get $bb_val $ival
      (ref.as_non_null (array.get $bb_arr (ref.as_non_null (global.get $bb)) (local.get $slot))))
  )

  (func (export "bt_get_bb_f") (param $slot i32) (result f32)
    (struct.get $bb_val $fval
      (ref.as_non_null (array.get $bb_arr (ref.as_non_null (global.get $bb)) (local.get $slot))))
  )

  (func (export "bt_tick") (param $tick_id i32) (result i32)
    (local $r (ref $bt_node))
    (local.set $r (ref.as_non_null (global.get $root)))
    (return_call_ref $tick_fn
      (local.get $r) (ref.as_non_null (global.get $bb)) (local.get $tick_id)
      (struct.get $bt_node $tick_cb (local.get $r)))
  )

  (func (export "bt_get_stats") (param $which i32) (result i64)
    (if (i32.eq (local.get $which) (i32.const 0)) (then (return (global.get $stat_total_ticks))))
    (if (i32.eq (local.get $which) (i32.const 1)) (then (return (global.get $stat_halted))))
    (global.get $stat_retries)
  )
)
