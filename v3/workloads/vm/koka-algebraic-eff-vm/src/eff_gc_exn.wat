(module
  ;; ==========================================================================
  ;; Koka Algebraic-Effects WasmGC Evidence-Passing & Exception Runtime
  ;; Features: gc, typed-function-references, exceptions, reference-types
  ;; ==========================================================================
  (rec
    ;; Typed function reference for evidence-vector effect operation clauses
    (type $op_fn (func (param (ref $ev_node)) (param i32) (param i32) (result i32)))

    ;; WasmGC evidence-vector linked frame
    ;; eff_tag: 1=Reader, 2=State, 3=Yield, 4=Choice, 5=Abort, 6=Writer
    (type $ev_node (struct
      (field $eff_tag i32)
      (field $marker_id i32)
      (field $tail_resumptive i32)
      (field $state_val (mut i32))
      (field $extra_val (mut i32))
      (field $fn (ref $op_fn))
      (field $parent (ref null $ev_node))
    ))

    (type $i32_arr (array (mut i32)))

    ;; Multi-shot continuation frame snapshot stored in WasmGC
    (type $cont_frame (struct
      (field $pc i32)
      (field $sp i32)
      (field $fp i32)
      (field $marker_id i32)
      (field $ev (ref null $ev_node))
      (field $regs (ref $i32_arr))
      (field $clones (mut i32))
    ))

    (type $cont_tbl (array (mut (ref null $cont_frame))))
  )

  ;; Wasm 3.0 Exception Tags for non-tail-resumptive effects
  (tag $exn_abort (param i32 i32))      ;; (marker_id, abort_val)
  (tag $exn_yield (param i32 i32))      ;; (marker_id, yield_val)
  (tag $exn_fail (param i32))           ;; (marker_id)

  (global $MAX_CONTS i32 (i32.const 256))
  (global $ev_head (mut (ref null $ev_node)) (ref.null $ev_node))
  (global $conts (mut (ref null $cont_tbl)) (ref.null $cont_tbl))
  (global $cont_cnt (mut i32) (i32.const 0))

  ;; Stats & deterministic trace hash
  (global $stat_ev_lookups (mut i32) (i32.const 0))
  (global $stat_call_refs (mut i32) (i32.const 0))
  (global $stat_exns_thrown (mut i32) (i32.const 0))
  (global $stat_cont_captures (mut i32) (i32.const 0))
  (global $stat_cont_clones (mut i32) (i32.const 0))
  (global $trace_hash (mut i32) (i32.const 0x811c9dc5))

  (elem declare func
    $op_reader
    $op_state
    $op_yield
    $op_choice
    $op_abort
    $op_writer
  )

  (func $mix (param $x i32)
    (local $h i32)
    (local.set $h (i32.mul (i32.xor (global.get $trace_hash) (local.get $x)) (i32.const 16777619)))
    (global.set $trace_hash (i32.xor (local.get $h) (i32.shr_u (local.get $h) (i32.const 11))))
  )

  ;; Effect 1: Reader (op 0=ask, op 1=local_set)
  (func $op_reader (type $op_fn) (param $ev (ref $ev_node)) (param $op i32) (param $arg i32) (result i32)
    (if (i32.eq (local.get $op) (i32.const 1))
      (then
        (struct.set $ev_node $state_val (local.get $ev) (local.get $arg))
        (return (local.get $arg))
      )
    )
    (struct.get $ev_node $state_val (local.get $ev))
  )

  ;; Effect 2: State (op 0=get, op 1=put, op 2=add)
  (func $op_state (type $op_fn) (param $ev (ref $ev_node)) (param $op i32) (param $arg i32) (result i32)
    (local $cur i32)
    (local.set $cur (struct.get $ev_node $state_val (local.get $ev)))
    (if (i32.eq (local.get $op) (i32.const 1))
      (then
        (struct.set $ev_node $state_val (local.get $ev) (local.get $arg))
        (return (local.get $cur))
      )
    )
    (if (i32.eq (local.get $op) (i32.const 2))
      (then
        (local.set $cur (i32.add (local.get $cur) (local.get $arg)))
        (struct.set $ev_node $state_val (local.get $ev) (local.get $cur))
        (return (local.get $cur))
      )
    )
    (local.get $cur)
  )

  ;; Effect 3: Yield (throws $exn_yield)
  (func $op_yield (type $op_fn) (param $ev (ref $ev_node)) (param $op i32) (param $arg i32) (result i32)
    (struct.set $ev_node $extra_val (local.get $ev) (local.get $arg))
    (global.set $stat_exns_thrown (i32.add (global.get $stat_exns_thrown) (i32.const 1)))
    (throw $exn_yield (struct.get $ev_node $marker_id (local.get $ev)) (local.get $arg))
  )

  ;; Effect 4: Choice (op 0=flip -> yields choice point, op 1=fail -> throws $exn_fail)
  (func $op_choice (type $op_fn) (param $ev (ref $ev_node)) (param $op i32) (param $arg i32) (result i32)
    (global.set $stat_exns_thrown (i32.add (global.get $stat_exns_thrown) (i32.const 1)))
    (if (i32.eq (local.get $op) (i32.const 1))
      (then (throw $exn_fail (struct.get $ev_node $marker_id (local.get $ev))))
    )
    (throw $exn_yield (struct.get $ev_node $marker_id (local.get $ev)) (i32.or (local.get $arg) (i32.const 0x40000000)))
  )

  ;; Effect 5: Abort (throws $exn_abort)
  (func $op_abort (type $op_fn) (param $ev (ref $ev_node)) (param $op i32) (param $arg i32) (result i32)
    (struct.set $ev_node $state_val (local.get $ev) (local.get $arg))
    (global.set $stat_exns_thrown (i32.add (global.get $stat_exns_thrown) (i32.const 1)))
    (throw $exn_abort (struct.get $ev_node $marker_id (local.get $ev)) (local.get $arg))
  )

  ;; Effect 6: Writer (op 0=emit mixes into state_val & increments extra_val, op 1=read)
  (func $op_writer (type $op_fn) (param $ev (ref $ev_node)) (param $op i32) (param $arg i32) (result i32)
    (local $h i32)
    (if (i32.eq (local.get $op) (i32.const 1))
      (then (return (struct.get $ev_node $state_val (local.get $ev))))
    )
    (local.set $h (struct.get $ev_node $state_val (local.get $ev)))
    (local.set $h (i32.mul (i32.xor (local.get $h) (local.get $arg)) (i32.const 16777619)))
    (struct.set $ev_node $state_val (local.get $ev) (local.get $h))
    (struct.set $ev_node $extra_val (local.get $ev) (i32.add (struct.get $ev_node $extra_val (local.get $ev)) (i32.const 1)))
    (local.get $h)
  )

  (func $pick_op_fn (param $tag i32) (result (ref $op_fn))
    (if (i32.eq (local.get $tag) (i32.const 1)) (then (return (ref.func $op_reader))))
    (if (i32.eq (local.get $tag) (i32.const 2)) (then (return (ref.func $op_state))))
    (if (i32.eq (local.get $tag) (i32.const 3)) (then (return (ref.func $op_yield))))
    (if (i32.eq (local.get $tag) (i32.const 4)) (then (return (ref.func $op_choice))))
    (if (i32.eq (local.get $tag) (i32.const 5)) (then (return (ref.func $op_abort))))
    (ref.func $op_writer)
  )

  (func $find_ev (param $eff_tag i32) (result (ref null $ev_node))
    (local $cur (ref null $ev_node))
    (local $nd (ref $ev_node))
    (local.set $cur (global.get $ev_head))
    (block $done
      (loop $lp
        (local.set $nd (br_on_null $done (local.get $cur)))
        (global.set $stat_ev_lookups (i32.add (global.get $stat_ev_lookups) (i32.const 1)))
        (if (i32.eq (struct.get $ev_node $eff_tag (local.get $nd)) (local.get $eff_tag))
          (then (return (local.get $nd)))
        )
        (local.set $cur (struct.get $ev_node $parent (local.get $nd)))
        (br $lp)
      )
    )
    (ref.null $ev_node)
  )

  (func (export "eff_gc_reset")
    (global.set $ev_head (ref.null $ev_node))
    (global.set $conts (array.new $cont_tbl (ref.null $cont_frame) (global.get $MAX_CONTS)))
    (global.set $cont_cnt (i32.const 0))
    (global.set $stat_ev_lookups (i32.const 0))
    (global.set $stat_call_refs (i32.const 0))
    (global.set $stat_exns_thrown (i32.const 0))
    (global.set $stat_cont_captures (i32.const 0))
    (global.set $stat_cont_clones (i32.const 0))
    (global.set $trace_hash (i32.const 0x811c9dc5))
  )

  (func (export "eff_ev_push") (param $eff_tag i32) (param $marker_id i32) (param $tail_res i32) (param $init_state i32) (result i32)
    (local $node (ref $ev_node))
    (local.set $node
      (struct.new $ev_node
        (local.get $eff_tag)
        (local.get $marker_id)
        (local.get $tail_res)
        (local.get $init_state)
        (i32.const 0)
        (call $pick_op_fn (local.get $eff_tag))
        (global.get $ev_head)
      )
    )
    (global.set $ev_head (local.get $node))
    (call $mix (i32.xor (local.get $eff_tag) (i32.shl (local.get $marker_id) (i32.const 4))))
    (local.get $marker_id)
  )

  (func (export "eff_ev_pop") (result i32)
    (local $nd (ref $ev_node))
    (local $val i32)
    (block $empty
      (local.set $nd (br_on_null $empty (global.get $ev_head)))
      (local.set $val (struct.get $ev_node $state_val (local.get $nd)))
      (global.set $ev_head (struct.get $ev_node $parent (local.get $nd)))
      (return (local.get $val))
    )
    (i32.const 0)
  )

  (func (export "eff_ev_lookup_state") (param $eff_tag i32) (result i32)
    (local $nd (ref $ev_node))
    (block $missing
      (local.set $nd (br_on_null $missing (call $find_ev (local.get $eff_tag))))
      (return (struct.get $ev_node $state_val (local.get $nd)))
    )
    (i32.const 0)
  )

  ;; Performs an effect operation via WasmGC evidence passing & call_ref,
  ;; catching Wasm 3.0 exceptions ($exn_abort, $exn_yield, $exn_fail) with try_table!
  ;; Return i64:
  ;;   high 32 = status (0=normal, 1=abort, 2=yield, 3=fail, -1=unhandled)
  ;;   low  32 = payload / result (or marker_id for fail)
  (func (export "eff_ev_perform") (param $eff_tag i32) (param $op i32) (param $arg i32) (result i64)
    (local $nd (ref $ev_node))
    (local $res i32)
    (local $p0 i32)
    (local $p1 i32)

    (block $missing
      (local.set $nd (br_on_null $missing (call $find_ev (local.get $eff_tag))))
      (block $on_fail (result i32)
        (block $on_yield (result i32 i32)
          (block $on_abort (result i32 i32)
            (try_table
              (catch $exn_abort $on_abort)
              (catch $exn_yield $on_yield)
              (catch $exn_fail $on_fail)
              (global.set $stat_call_refs (i32.add (global.get $stat_call_refs) (i32.const 1)))
              (local.set $res
                (call_ref $op_fn
                  (local.get $nd)
                  (local.get $op)
                  (local.get $arg)
                  (struct.get $ev_node $fn (local.get $nd))
                )
              )
              (call $mix (local.get $res))
              (return (i64.and (i64.extend_i32_s (local.get $res)) (i64.const 0xffffffff)))
            )
          )
          ;; Caught $exn_abort (marker_id, abort_val)
          (local.set $p1)
          (local.set $p0)
          (call $mix (i32.xor (local.get $p0) (local.get $p1)))
          (return
            (i64.or
              (i64.shl (i64.const 1) (i64.const 32))
              (i64.or
                (i64.shl (i64.and (i64.extend_i32_u (local.get $p0)) (i64.const 0xff)) (i64.const 24))
                (i64.and (i64.extend_i32_u (local.get $p1)) (i64.const 0xffffff))
              )
            )
          )
        )
        ;; Caught $exn_yield (marker_id, yield_val)
        (local.set $p1)
        (local.set $p0)
        (call $mix (i32.xor (local.get $p0) (local.get $p1)))
        (return
          (i64.or
            (i64.shl (i64.const 2) (i64.const 32))
            (i64.and (i64.extend_i32_u (local.get $p1)) (i64.const 0xffffffff))
          )
        )
      )
      ;; Caught $exn_fail (marker_id)
      (local.set $p0)
      (call $mix (local.get $p0))
      (return
        (i64.or
          (i64.shl (i64.const 3) (i64.const 32))
          (i64.and (i64.extend_i32_u (local.get $p0)) (i64.const 0xffffffff))
        )
      )
    )
    (i64.or (i64.shl (i64.const -1) (i64.const 32)) (i64.const 0))
  )

  (func (export "eff_cont_capture")
    (param $pc i32) (param $sp i32) (param $fp i32) (param $marker_id i32)
    (param $r0 i32) (param $r1 i32) (param $r2 i32) (param $r3 i32)
    (result i32)
    (local $cid i32)
    (local $arr (ref $i32_arr))
    (local $cf (ref $cont_frame))
    (local.set $cid (global.get $cont_cnt))
    (if (i32.ge_u (local.get $cid) (global.get $MAX_CONTS))
      (then (local.set $cid (i32.rem_u (local.get $cid) (global.get $MAX_CONTS))))
      (else (global.set $cont_cnt (i32.add (local.get $cid) (i32.const 1))))
    )
    (local.set $arr (array.new $i32_arr (i32.const 0) (i32.const 4)))
    (array.set $i32_arr (local.get $arr) (i32.const 0) (local.get $r0))
    (array.set $i32_arr (local.get $arr) (i32.const 1) (local.get $r1))
    (array.set $i32_arr (local.get $arr) (i32.const 2) (local.get $r2))
    (array.set $i32_arr (local.get $arr) (i32.const 3) (local.get $r3))
    (local.set $cf
      (struct.new $cont_frame
        (local.get $pc)
        (local.get $sp)
        (local.get $fp)
        (local.get $marker_id)
        (global.get $ev_head)
        (local.get $arr)
        (i32.const 0)
      )
    )
    (array.set $cont_tbl (ref.as_non_null (global.get $conts)) (local.get $cid) (local.get $cf))
    (global.set $stat_cont_captures (i32.add (global.get $stat_cont_captures) (i32.const 1)))
    (local.get $cid)
  )

  ;; Multi-shot continuation clone in WasmGC!
  (func (export "eff_cont_clone") (param $cid i32) (result i32)
    (local $orig (ref $cont_frame))
    (local $nid i32)
    (local $new_arr (ref $i32_arr))
    (local $orig_arr (ref $i32_arr))
    (local $cf (ref $cont_frame))
    (local.set $orig (ref.as_non_null (array.get $cont_tbl (ref.as_non_null (global.get $conts)) (local.get $cid))))
    (struct.set $cont_frame $clones (local.get $orig) (i32.add (struct.get $cont_frame $clones (local.get $orig)) (i32.const 1)))
    (local.set $orig_arr (struct.get $cont_frame $regs (local.get $orig)))
    (local.set $new_arr (array.new $i32_arr (i32.const 0) (i32.const 4)))
    (array.copy $i32_arr $i32_arr (local.get $new_arr) (i32.const 0) (local.get $orig_arr) (i32.const 0) (i32.const 4))
    (local.set $nid (global.get $cont_cnt))
    (if (i32.ge_u (local.get $nid) (global.get $MAX_CONTS))
      (then (local.set $nid (i32.rem_u (local.get $nid) (global.get $MAX_CONTS))))
      (else (global.set $cont_cnt (i32.add (local.get $nid) (i32.const 1))))
    )
    (local.set $cf
      (struct.new $cont_frame
        (struct.get $cont_frame $pc (local.get $orig))
        (struct.get $cont_frame $sp (local.get $orig))
        (struct.get $cont_frame $fp (local.get $orig))
        (struct.get $cont_frame $marker_id (local.get $orig))
        (struct.get $cont_frame $ev (local.get $orig))
        (local.get $new_arr)
        (i32.const 0)
      )
    )
    (array.set $cont_tbl (ref.as_non_null (global.get $conts)) (local.get $nid) (local.get $cf))
    (global.set $stat_cont_clones (i32.add (global.get $stat_cont_clones) (i32.const 1)))
    (local.get $nid)
  )

  (func (export "eff_cont_restore_ev") (param $cid i32) (result i32)
    (local $cf (ref $cont_frame))
    (local.set $cf (ref.as_non_null (array.get $cont_tbl (ref.as_non_null (global.get $conts)) (local.get $cid))))
    (global.set $ev_head (struct.get $cont_frame $ev (local.get $cf)))
    (struct.get $cont_frame $pc (local.get $cf))
  )

  (func (export "eff_cont_get") (param $cid i32) (param $which i32) (result i32)
    (local $cf (ref $cont_frame))
    (local.set $cf (ref.as_non_null (array.get $cont_tbl (ref.as_non_null (global.get $conts)) (local.get $cid))))
    (if (i32.eq (local.get $which) (i32.const 0)) (then (return (struct.get $cont_frame $pc (local.get $cf)))))
    (if (i32.eq (local.get $which) (i32.const 1)) (then (return (struct.get $cont_frame $sp (local.get $cf)))))
    (if (i32.eq (local.get $which) (i32.const 2)) (then (return (struct.get $cont_frame $fp (local.get $cf)))))
    (if (i32.eq (local.get $which) (i32.const 3)) (then (return (struct.get $cont_frame $marker_id (local.get $cf)))))
    (array.get $i32_arr (struct.get $cont_frame $regs (local.get $cf)) (i32.sub (local.get $which) (i32.const 4)))
  )

  (func (export "eff_get_stat") (param $which i32) (result i32)
    (if (i32.eq (local.get $which) (i32.const 0)) (then (return (global.get $stat_ev_lookups))))
    (if (i32.eq (local.get $which) (i32.const 1)) (then (return (global.get $stat_call_refs))))
    (if (i32.eq (local.get $which) (i32.const 2)) (then (return (global.get $stat_exns_thrown))))
    (if (i32.eq (local.get $which) (i32.const 3)) (then (return (global.get $stat_cont_captures))))
    (if (i32.eq (local.get $which) (i32.const 4)) (then (return (global.get $stat_cont_clones))))
    (global.get $trace_hash)
  )
)
