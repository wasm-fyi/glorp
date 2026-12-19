(module
  (import "env" "memory" (memory $mem0 1))
  ;; Isolated GC metadata memory (memory 1):
  ;;   0x0000..0x3FFF: SATB write-barrier ring buffer (i32 node ids)
  ;;   0x4000..0x7FFF: Incremental tri-color gray mark stack (i32 node ids)
  ;;   0x8000..0xBFFF: Free-list & allocation bitmap
  (memory $gc_meta_mem 1)

  ;; WasmGC object graph descriptors & typed-function-reference barrier hook
  (rec
    (type $ref_arr (array (mut i32)))
    (type $gc_node
      (struct
        (field $id i32)
        (field $color (mut i32))     ;; 0=WHITE, 1=GRAY, 2=BLACK
        (field $alive (mut i32))     ;; 1=live slot, 0=reclaimed
        (field $payload (mut i64))
        (field $refs (ref $ref_arr)) ;; 4 outgoing edge slots
      )
    )
    (type $barrier_hook (func (param i32) (param i32) (result i32)))
  )

  (table $nodes 2048 (ref null $gc_node))
  (table $hooks 4 (ref null $barrier_hook))

  (global $satb_head (mut i32) (i32.const 0))
  (global $gray_sp (mut i32) (i32.const 0))
  (global $barrier_fires (mut i32) (i32.const 0))
  (global $nodes_marked (mut i32) (i32.const 0))

  ;; Typed hook 0: mixes barrier telemetry deterministically
  (func $hook_satb (type $barrier_hook) (param $old_id i32) (param $new_id i32) (result i32)
    (i32.xor
      (i32.mul (local.get $old_id) (i32.const 2654435761))
      (i32.add (local.get $new_id) (i32.const 0x9E37))
    )
  )
  ;; Typed hook 1: sweep telemetry
  (func $hook_sweep (type $barrier_hook) (param $id i32) (param $color i32) (result i32)
    (i32.add (i32.mul (local.get $id) (i32.const 31)) (local.get $color))
  )

  (elem (table $hooks) (i32.const 0) (ref $barrier_hook)
    (ref.func $hook_satb)
    (ref.func $hook_sweep)
  )

  (func (export "satb_rt_reset")
    (global.set $satb_head (i32.const 0))
    (global.set $gray_sp (i32.const 0))
    (global.set $barrier_fires (i32.const 0))
    (global.set $nodes_marked (i32.const 0))
    (memory.fill $gc_meta_mem (i32.const 0) (i32.const 0) (i32.const 49152))
  )

  (func (export "satb_alloc_node") (param $id i32) (param $init_color i32) (param $payload i64)
    (table.set $nodes (local.get $id)
      (struct.new $gc_node
        (local.get $id)
        (local.get $init_color)
        (i32.const 1)
        (local.get $payload)
        (array.new $ref_arr (i32.const 0) (i32.const 4))
      )
    )
  )

  (func (export "satb_free_node") (param $id i32)
    (local $n (ref null $gc_node))
    (local.set $n (table.get $nodes (local.get $id)))
    (if (ref.is_null (local.get $n)) (then (return)))
    (struct.set $gc_node $alive (ref.as_non_null (local.get $n)) (i32.const 0))
    (table.set $nodes (local.get $id) (ref.null $gc_node))
  )

  (func (export "satb_get_color") (param $id i32) (result i32)
    (local $n (ref null $gc_node))
    (local.set $n (table.get $nodes (local.get $id)))
    (if (ref.is_null (local.get $n)) (then (return (i32.const -1))))
    (struct.get $gc_node $color (ref.as_non_null (local.get $n)))
  )

  (func (export "satb_set_color") (param $id i32) (param $color i32)
    (local $n (ref null $gc_node))
    (local.set $n (table.get $nodes (local.get $id)))
    (if (ref.is_null (local.get $n)) (then (return)))
    (struct.set $gc_node $color (ref.as_non_null (local.get $n)) (local.get $color))
  )

  (func (export "satb_get_alive") (param $id i32) (result i32)
    (local $n (ref null $gc_node))
    (local.set $n (table.get $nodes (local.get $id)))
    (if (ref.is_null (local.get $n)) (then (return (i32.const 0))))
    (struct.get $gc_node $alive (ref.as_non_null (local.get $n)))
  )

  (func (export "satb_get_payload") (param $id i32) (result i64)
    (local $n (ref null $gc_node))
    (local.set $n (table.get $nodes (local.get $id)))
    (if (ref.is_null (local.get $n)) (then (return (i64.const 0))))
    (struct.get $gc_node $payload (ref.as_non_null (local.get $n)))
  )

  (func (export "satb_get_ref") (param $id i32) (param $slot i32) (result i32)
    (local $n (ref null $gc_node))
    (local.set $n (table.get $nodes (local.get $id)))
    (if (ref.is_null (local.get $n)) (then (return (i32.const 0))))
    (array.get $ref_arr (struct.get $gc_node $refs (ref.as_non_null (local.get $n))) (local.get $slot))
  )

  (func (export "satb_set_ref") (param $id i32) (param $slot i32) (param $tgt i32)
    (local $n (ref null $gc_node))
    (local.set $n (table.get $nodes (local.get $id)))
    (if (ref.is_null (local.get $n)) (then (return)))
    (array.set $ref_arr (struct.get $gc_node $refs (ref.as_non_null (local.get $n))) (local.get $slot) (local.get $tgt))
  )

  ;; Push overwritten white pointer to isolated SATB write-barrier buffer in $gc_meta_mem (memory 1)
  (func (export "satb_barrier_push") (param $old_id i32) (param $new_id i32) (result i32)
    (local $idx i32)
    (local $n (ref null $gc_node))
    (local $nn (ref $gc_node))
    (local.set $n (table.get $nodes (local.get $old_id)))
    (if (ref.is_null (local.get $n)) (then (return (i32.const 0))))
    (local.set $nn (ref.as_non_null (local.get $n)))
    (if (i32.eq (struct.get $gc_node $color (local.get $nn)) (i32.const 0))
      (then
        (struct.set $gc_node $color (local.get $nn) (i32.const 1)) ;; shade GRAY
        (local.set $idx (global.get $satb_head))
        (if (i32.lt_u (local.get $idx) (i32.const 4096))
          (then
            (i32.store $gc_meta_mem (i32.shl (local.get $idx) (i32.const 2)) (local.get $old_id))
            (global.set $satb_head (i32.add (local.get $idx) (i32.const 1)))
          )
        )
        (global.set $barrier_fires (i32.add (global.get $barrier_fires) (i32.const 1)))
      )
    )
    (call_ref $barrier_hook
      (local.get $old_id)
      (local.get $new_id)
      (ref.as_non_null (table.get $hooks (i32.const 0)))
    )
  )

  ;; Push onto gray mark stack in $gc_meta_mem at offset 0x4000
  (func $push_gray (param $id i32)
    (local $sp i32)
    (local $n (ref null $gc_node))
    (local $nn (ref $gc_node))
    (if (i32.le_s (local.get $id) (i32.const 0)) (then (return)))
    (local.set $n (table.get $nodes (local.get $id)))
    (if (ref.is_null (local.get $n)) (then (return)))
    (local.set $nn (ref.as_non_null (local.get $n)))
    (if (i32.eq (struct.get $gc_node $color (local.get $nn)) (i32.const 0))
      (then
        (struct.set $gc_node $color (local.get $nn) (i32.const 1))
        (local.set $sp (global.get $gray_sp))
        (if (i32.lt_u (local.get $sp) (i32.const 4096))
          (then
            (i32.store $gc_meta_mem (i32.add (i32.const 16384) (i32.shl (local.get $sp) (i32.const 2))) (local.get $id))
            (global.set $gray_sp (i32.add (local.get $sp) (i32.const 1)))
          )
        )
      )
    )
  )

  (func (export "satb_shade_root") (param $id i32)
    (call $push_gray (local.get $id))
  )

  ;; Drain SATB barrier buffer into gray mark stack, then scan up to $budget gray nodes
  (func (export "satb_mark_slice") (param $budget i32) (result i32)
    (local $i i32)
    (local $n_satb i32)
    (local $gid i32)
    (local $sp i32)
    (local $node (ref $gc_node))
    (local $refs (ref $ref_arr))
    (local $k i32)
    (local $done i32)

    ;; Flush SATB write-barrier buffer into gray stack
    (local.set $n_satb (global.get $satb_head))
    (local.set $i (i32.const 0))
    (block $done_satb
      (loop $drain_satb
        (br_if $done_satb (i32.ge_s (local.get $i) (local.get $n_satb)))
        (local.set $gid (i32.load $gc_meta_mem (i32.shl (local.get $i) (i32.const 2))))
        (local.set $sp (global.get $gray_sp))
        (if (i32.lt_u (local.get $sp) (i32.const 4096))
          (then
            (i32.store $gc_meta_mem (i32.add (i32.const 16384) (i32.shl (local.get $sp) (i32.const 2))) (local.get $gid))
            (global.set $gray_sp (i32.add (local.get $sp) (i32.const 1)))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $drain_satb)
      )
    )
    (global.set $satb_head (i32.const 0))

    ;; Pop up to $budget gray nodes and trace WasmGC $refs arrays
    (local.set $done (i32.const 0))
    (block $stop
      (loop $mark_loop
        (br_if $stop (i32.ge_s (local.get $done) (local.get $budget)))
        (local.set $sp (global.get $gray_sp))
        (br_if $stop (i32.le_s (local.get $sp) (i32.const 0)))
        (local.set $sp (i32.sub (local.get $sp) (i32.const 1)))
        (global.set $gray_sp (local.get $sp))
        (local.set $gid (i32.load $gc_meta_mem (i32.add (i32.const 16384) (i32.shl (local.get $sp) (i32.const 2)))))

        (if (i32.and (i32.gt_s (local.get $gid) (i32.const 0)) (i32.eqz (ref.is_null (table.get $nodes (local.get $gid)))))
          (then
            (local.set $node (ref.as_non_null (table.get $nodes (local.get $gid))))
            (if (i32.ne (struct.get $gc_node $color (local.get $node)) (i32.const 2))
              (then
                (struct.set $gc_node $color (local.get $node) (i32.const 2)) ;; BLACK
                (local.set $refs (struct.get $gc_node $refs (local.get $node)))
                (local.set $k (i32.const 0))
                (block $end_refs
                  (loop $scan_refs
                    (br_if $end_refs (i32.ge_s (local.get $k) (i32.const 4)))
                    (call $push_gray (array.get $ref_arr (local.get $refs) (local.get $k)))
                    (local.set $k (i32.add (local.get $k) (i32.const 1)))
                    (br $scan_refs)
                  )
                )
                (global.set $nodes_marked (i32.add (global.get $nodes_marked) (i32.const 1)))
                (local.set $done (i32.add (local.get $done) (i32.const 1)))
              )
            )
          )
        )
        (br $mark_loop)
      )
    )
    (global.get $gray_sp)
  )

  (func (export "satb_call_sweep_hook") (param $id i32) (param $color i32) (result i32)
    (call_ref $barrier_hook
      (local.get $id)
      (local.get $color)
      (ref.as_non_null (table.get $hooks (i32.const 1)))
    )
  )

  (func (export "satb_stat_barriers") (result i32) (global.get $barrier_fires))
  (func (export "satb_stat_marked") (result i32) (global.get $nodes_marked))
  (func (export "satb_stat_gray_sp") (result i32) (global.get $gray_sp))
)
