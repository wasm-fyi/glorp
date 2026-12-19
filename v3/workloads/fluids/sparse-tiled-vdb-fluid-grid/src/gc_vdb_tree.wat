(module
  ;; Shared memory64 sparse brick pool from the C engine
  (import "main" "memory" (memory $m0 i64 1))

  ;; OpenVDB-style hierarchical 5-4-3 WasmGC bitmask tree types:
  ;;   Leaf3:     8x8x8 voxels     (8 x i64 = 512-bit active mask) + brick_idx into memory64 pool
  ;;   Internal4: 16x16x16 Leaf3   (64 x i64 = 4096-bit child mask)
  ;;   Internal5: 32x32x32 Node4   (512 x i64 = 32768-bit child mask, 4096^3 virtual domain!)
  (rec
    (type $mask64 (array (mut i64)))
    (type $vdb_leaf (struct
      (field $bx i32)
      (field $by i32)
      (field $bz i32)
      (field $brick_idx (mut i32))
      (field $active_mask (ref $mask64))
    ))
    (type $leaf_arr (array (mut (ref null $vdb_leaf))))
    (type $vdb_node4 (struct
      (field $child_mask (ref $mask64))
      (field $children (ref $leaf_arr))
    ))
    (type $node4_arr (array (mut (ref null $vdb_node4))))
    (type $vdb_node5 (struct
      (field $child_mask (ref $mask64))
      (field $children (ref $node4_arr))
    ))

    ;; Typed function references for GC bitmask leaf visitor and neighbor lookup dispatch
    (type $leaf_visit_fn (func (param (ref $vdb_leaf)) (param i64) (result i64)))
    (type $lookup_fn (func (param i32) (param i32) (param i32) (result i32)))
  )

  ;; Root Internal5 node of the WasmGC VDB tree (reset cleanly on each benchmark() call)
  (global $g_root5 (mut (ref null $vdb_node5)) (ref.null $vdb_node5))

  (table $visit_tbl 1 (ref null $leaf_visit_fn))
  (table $lookup_tbl 1 (ref null $lookup_fn))

  ;; Bit-level helpers on WasmGC $mask64 arrays
  (func $mask_set (param $m (ref $mask64)) (param $idx i32)
    (local $w i32)
    (local $bit i64)
    (local.set $w (i32.shr_u (local.get $idx) (i32.const 6)))
    (local.set $bit (i64.shl (i64.const 1) (i64.extend_i32_u (i32.and (local.get $idx) (i32.const 63)))))
    (array.set $mask64 (local.get $m) (local.get $w)
      (i64.or (array.get $mask64 (local.get $m) (local.get $w)) (local.get $bit))
    )
  )

  (func $mask_test (param $m (ref $mask64)) (param $idx i32) (result i32)
    (local $w i32)
    (local $word i64)
    (local $shift i64)
    (local.set $w (i32.shr_u (local.get $idx) (i32.const 6)))
    (local.set $word (array.get $mask64 (local.get $m) (local.get $w)))
    (local.set $shift (i64.extend_i32_u (i32.and (local.get $idx) (i32.const 63))))
    (i32.wrap_i64 (i64.and (i64.shr_u (local.get $word) (local.get $shift)) (i64.const 1)))
  )

  ;; Compute 5-4-3 internal node indices from brick coordinates (bx, by, bz) in [0..511]^3:
  ;;   Node5 slot (0..32767): ((bz>>4) << 10) | ((by>>4) << 5) | (bx>>4)
  ;;   Node4 slot (0..4095):  ((bz&15) << 8)  | ((by&15) << 4) | (bx&15)
  (func $slot5 (param $bx i32) (param $by i32) (param $bz i32) (result i32)
    (i32.or
      (i32.shl (i32.and (i32.shr_u (local.get $bz) (i32.const 4)) (i32.const 31)) (i32.const 10))
      (i32.or
        (i32.shl (i32.and (i32.shr_u (local.get $by) (i32.const 4)) (i32.const 31)) (i32.const 5))
        (i32.and (i32.shr_u (local.get $bx) (i32.const 4)) (i32.const 31))
      )
    )
  )

  (func $slot4 (param $bx i32) (param $by i32) (param $bz i32) (result i32)
    (i32.or
      (i32.shl (i32.and (local.get $bz) (i32.const 15)) (i32.const 8))
      (i32.or
        (i32.shl (i32.and (local.get $by) (i32.const 15)) (i32.const 4))
        (i32.and (local.get $bx) (i32.const 15))
      )
    )
  )

  ;; Export 1: Reset WasmGC 5-4-3 VDB root (allocates fresh Internal5 node)
  (func (export "vdb_reset")
    (global.set $g_root5
      (struct.new $vdb_node5
        (array.new_default $mask64 (i32.const 512))
        (array.new_default $node4_arr (i32.const 32768))
      )
    )
  )

  ;; Export 2: Insert or update a Leaf3 brick in the WasmGC 5-4-3 tree, copying its 512-bit mask
  (func (export "vdb_insert_leaf")
    (param $bx i32) (param $by i32) (param $bz i32) (param $brick_idx i32) (param $mask_ptr i64)
    (result i32)
    (local $r5 (ref $vdb_node5))
    (local $s5 i32)
    (local $s4 i32)
    (local $n4 (ref $vdb_node4))
    (local $leaf (ref $vdb_leaf))
    (local $lmask (ref $mask64))
    (local $w i32)

    (block $no_root
      (local.set $r5 (br_on_null $no_root (global.get $g_root5)))
      (local.set $s5 (call $slot5 (local.get $bx) (local.get $by) (local.get $bz)))
      (local.set $s4 (call $slot4 (local.get $bx) (local.get $by) (local.get $bz)))

      ;; Get or allocate Internal4 child
      (local.set $n4
        (block $has_n4 (result (ref $vdb_node4))
          (br_on_non_null $has_n4
            (array.get $node4_arr (struct.get $vdb_node5 $children (local.get $r5)) (local.get $s5))
          )
          (local.set $n4
            (struct.new $vdb_node4
              (array.new_default $mask64 (i32.const 64))
              (array.new_default $leaf_arr (i32.const 4096))
            )
          )
          (array.set $node4_arr (struct.get $vdb_node5 $children (local.get $r5)) (local.get $s5) (local.get $n4))
          (call $mask_set (struct.get $vdb_node5 $child_mask (local.get $r5)) (local.get $s5))
          (local.get $n4)
        )
      )

      ;; Get or allocate Leaf3 child
      (local.set $leaf
        (block $has_leaf (result (ref $vdb_leaf))
          (br_on_non_null $has_leaf
            (array.get $leaf_arr (struct.get $vdb_node4 $children (local.get $n4)) (local.get $s4))
          )
          (local.set $leaf
            (struct.new $vdb_leaf
              (local.get $bx) (local.get $by) (local.get $bz)
              (local.get $brick_idx)
              (array.new_default $mask64 (i32.const 8))
            )
          )
          (array.set $leaf_arr (struct.get $vdb_node4 $children (local.get $n4)) (local.get $s4) (local.get $leaf))
          (call $mask_set (struct.get $vdb_node4 $child_mask (local.get $n4)) (local.get $s4))
          (local.get $leaf)
        )
      )

      (struct.set $vdb_leaf $brick_idx (local.get $leaf) (local.get $brick_idx))
      (local.set $lmask (struct.get $vdb_leaf $active_mask (local.get $leaf)))

      ;; Copy 8 x u64 (512-bit active voxel bitmask) from memory64 pool into GC Leaf3
      (local.set $w (i32.const 0))
      (loop $L_copy
        (if (i32.lt_u (local.get $w) (i32.const 8))
          (then
            (array.set $mask64 (local.get $lmask) (local.get $w)
              (i64.load (i64.add (local.get $mask_ptr) (i64.extend_i32_u (i32.shl (local.get $w) (i32.const 3)))))
            )
            (local.set $w (i32.add (local.get $w) (i32.const 1)))
            (br $L_copy)
          )
        )
      )
      (return (local.get $brick_idx))
    )
    (i32.const -1)
  )

  ;; Fast 5-4-3 bitmask-guarded lookup returning memory64 brick_idx or -1 (empty air)
  (func $lookup_impl (type $lookup_fn) (param $bx i32) (param $by i32) (param $bz i32) (result i32)
    (local $r5 (ref $vdb_node5))
    (local $s5 i32)
    (local $s4 i32)
    (local $n4 (ref $vdb_node4))
    (local $leaf (ref $vdb_leaf))

    (if (i32.or (i32.or (i32.ge_u (local.get $bx) (i32.const 512)) (i32.ge_u (local.get $by) (i32.const 512)))
                (i32.ge_u (local.get $bz) (i32.const 512)))
      (then (return (i32.const -1)))
    )

    (block $miss
      (local.set $r5 (br_on_null $miss (global.get $g_root5)))
      (local.set $s5 (call $slot5 (local.get $bx) (local.get $by) (local.get $bz)))
      (br_if $miss (i32.eqz (call $mask_test (struct.get $vdb_node5 $child_mask (local.get $r5)) (local.get $s5))))
      (local.set $n4
        (br_on_null $miss (array.get $node4_arr (struct.get $vdb_node5 $children (local.get $r5)) (local.get $s5)))
      )
      (local.set $s4 (call $slot4 (local.get $bx) (local.get $by) (local.get $bz)))
      (br_if $miss (i32.eqz (call $mask_test (struct.get $vdb_node4 $child_mask (local.get $n4)) (local.get $s4))))
      (local.set $leaf
        (br_on_null $miss (array.get $leaf_arr (struct.get $vdb_node4 $children (local.get $n4)) (local.get $s4)))
      )
      (return (struct.get $vdb_leaf $brick_idx (local.get $leaf)))
    )
    (i32.const -1)
  )

  ;; Export 3: Direct lookup via return_call_ref ($lookup_fn)
  (func (export "vdb_lookup_brick") (param $bx i32) (param $by i32) (param $bz i32) (result i32)
    (return_call_ref $lookup_fn
      (local.get $bx) (local.get $by) (local.get $bz)
      (ref.as_non_null (table.get $lookup_tbl (i32.const 0)))
    )
  )

  ;; Export 4: Batch-resolve all 6 face-neighbors (-x,+x,-y,+y,-z,+z) for every active brick via call_ref
  (func (export "vdb_resolve_neighbors")
    (param $coords_ptr i64) (param $count i32) (param $out_ptr i64)
    (result i32)
    (local $i i32)
    (local $in_off i64)
    (local $out_off i64)
    (local $bx i32) (local $by i32) (local $bz i32)
    (local $lfn (ref $lookup_fn))
    (local $found i32)
    (local $nid i32)

    (local.set $lfn (ref.as_non_null (table.get $lookup_tbl (i32.const 0))))
    (local.set $i (i32.const 0))
    (local.set $found (i32.const 0))
    (loop $L
      (if (i32.lt_u (local.get $i) (local.get $count))
        (then
          (local.set $in_off (i64.add (local.get $coords_ptr) (i64.extend_i32_u (i32.mul (local.get $i) (i32.const 12)))))
          (local.set $out_off (i64.add (local.get $out_ptr) (i64.extend_i32_u (i32.mul (local.get $i) (i32.const 24)))))
          (local.set $bx (i32.load (local.get $in_off)))
          (local.set $by (i32.load (i64.add (local.get $in_off) (i64.const 4))))
          (local.set $bz (i32.load (i64.add (local.get $in_off) (i64.const 8))))

          ;; -X
          (local.set $nid (call_ref $lookup_fn (i32.sub (local.get $bx) (i32.const 1)) (local.get $by) (local.get $bz) (local.get $lfn)))
          (i32.store (local.get $out_off) (local.get $nid))
          (local.set $found (i32.add (local.get $found) (i32.ge_s (local.get $nid) (i32.const 0))))

          ;; +X
          (local.set $nid (call_ref $lookup_fn (i32.add (local.get $bx) (i32.const 1)) (local.get $by) (local.get $bz) (local.get $lfn)))
          (i32.store (i64.add (local.get $out_off) (i64.const 4)) (local.get $nid))
          (local.set $found (i32.add (local.get $found) (i32.ge_s (local.get $nid) (i32.const 0))))

          ;; -Y
          (local.set $nid (call_ref $lookup_fn (local.get $bx) (i32.sub (local.get $by) (i32.const 1)) (local.get $bz) (local.get $lfn)))
          (i32.store (i64.add (local.get $out_off) (i64.const 8)) (local.get $nid))
          (local.set $found (i32.add (local.get $found) (i32.ge_s (local.get $nid) (i32.const 0))))

          ;; +Y
          (local.set $nid (call_ref $lookup_fn (local.get $bx) (i32.add (local.get $by) (i32.const 1)) (local.get $bz) (local.get $lfn)))
          (i32.store (i64.add (local.get $out_off) (i64.const 12)) (local.get $nid))
          (local.set $found (i32.add (local.get $found) (i32.ge_s (local.get $nid) (i32.const 0))))

          ;; -Z
          (local.set $nid (call_ref $lookup_fn (local.get $bx) (local.get $by) (i32.sub (local.get $bz) (i32.const 1)) (local.get $lfn)))
          (i32.store (i64.add (local.get $out_off) (i64.const 16)) (local.get $nid))
          (local.set $found (i32.add (local.get $found) (i32.ge_s (local.get $nid) (i32.const 0))))

          ;; +Z
          (local.set $nid (call_ref $lookup_fn (local.get $bx) (local.get $by) (i32.add (local.get $bz) (i32.const 1)) (local.get $lfn)))
          (i32.store (i64.add (local.get $out_off) (i64.const 20)) (local.get $nid))
          (local.set $found (i32.add (local.get $found) (i32.ge_s (local.get $nid) (i32.const 0))))

          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $L)
        )
      )
    )
    (local.get $found)
  )

  ;; Typed-function-reference Leaf3 visitor: folds brick coords + 512-bit active mask into FNV-1a64
  (func $visit_leaf_hash (type $leaf_visit_fn) (param $leaf (ref $vdb_leaf)) (param $acc i64) (result i64)
    (local $m (ref $mask64))
    (local $w i32)
    (local $coords i64)
    (local.set $coords
      (i64.or
        (i64.shl (i64.extend_i32_u (struct.get $vdb_leaf $bz (local.get $leaf))) (i64.const 20))
        (i64.or
          (i64.shl (i64.extend_i32_u (struct.get $vdb_leaf $by (local.get $leaf))) (i64.const 10))
          (i64.extend_i32_u (struct.get $vdb_leaf $bx (local.get $leaf)))
        )
      )
    )
    (local.set $acc (i64.mul (i64.xor (local.get $acc) (local.get $coords)) (i64.const 1099511628211)))
    (local.set $m (struct.get $vdb_leaf $active_mask (local.get $leaf)))
    (local.set $w (i32.const 0))
    (loop $Lw
      (if (i32.lt_u (local.get $w) (i32.const 8))
        (then
          (local.set $acc
            (i64.mul
              (i64.xor (local.get $acc) (array.get $mask64 (local.get $m) (local.get $w)))
              (i64.const 1099511628211)
            )
          )
          (local.set $w (i32.add (local.get $w) (i32.const 1)))
          (br $Lw)
        )
      )
    )
    (local.get $acc)
  )

  ;; Tail-recursive bit-scan traversal over an Internal4 node's 64-word bitmask
  (func $scan_node4_tail
    (param $n4 (ref $vdb_node4))
    (param $word_idx i32)
    (param $acc i64)
    (param $vfn (ref $leaf_visit_fn))
    (result i64)
    (local $bits i64)
    (local $tz i32)
    (local $slot i32)
    (local $leaf (ref $vdb_leaf))

    (if (i32.ge_u (local.get $word_idx) (i32.const 64))
      (then (return (local.get $acc)))
    )
    (local.set $bits (array.get $mask64 (struct.get $vdb_node4 $child_mask (local.get $n4)) (local.get $word_idx)))
    (loop $L_bits
      (if (i64.ne (local.get $bits) (i64.const 0))
        (then
          (local.set $tz (i32.wrap_i64 (i64.ctz (local.get $bits))))
          (local.set $slot (i32.add (i32.shl (local.get $word_idx) (i32.const 6)) (local.get $tz)))
          (block $skip_l
            (local.set $leaf
              (br_on_null $skip_l (array.get $leaf_arr (struct.get $vdb_node4 $children (local.get $n4)) (local.get $slot)))
            )
            (local.set $acc (call_ref $leaf_visit_fn (local.get $leaf) (local.get $acc) (local.get $vfn)))
          )
          ;; Clear lowest set bit: bits &= (bits - 1)
          (local.set $bits (i64.and (local.get $bits) (i64.sub (local.get $bits) (i64.const 1))))
          (br $L_bits)
        )
      )
    )
    (return_call $scan_node4_tail
      (local.get $n4)
      (i32.add (local.get $word_idx) (i32.const 1))
      (local.get $acc)
      (local.get $vfn)
    )
  )

  ;; Export 5: Bit-scan the sparse WasmGC 5-4-3 tree (skips all empty air in O(active)!) and hash topology
  (func (export "vdb_visit_and_hash") (param $seed i32) (result i64)
    (local $r5 (ref $vdb_node5))
    (local $vfn (ref $leaf_visit_fn))
    (local $w5 i32)
    (local $bits i64)
    (local $tz i32)
    (local $slot5 i32)
    (local $n4 (ref $vdb_node4))
    (local $acc i64)

    (local.set $acc (i64.xor (i64.const 14695981039346656037) (i64.extend_i32_u (local.get $seed))))
    (block $no_root
      (local.set $r5 (br_on_null $no_root (global.get $g_root5)))
      (local.set $vfn (ref.as_non_null (table.get $visit_tbl (i32.const 0))))
      (local.set $w5 (i32.const 0))
      (loop $L5
        (if (i32.lt_u (local.get $w5) (i32.const 512))
          (then
            (local.set $bits (array.get $mask64 (struct.get $vdb_node5 $child_mask (local.get $r5)) (local.get $w5)))
            (loop $L5_bits
              (if (i64.ne (local.get $bits) (i64.const 0))
                (then
                  (local.set $tz (i32.wrap_i64 (i64.ctz (local.get $bits))))
                  (local.set $slot5 (i32.add (i32.shl (local.get $w5) (i32.const 6)) (local.get $tz)))
                  (block $skip_n4
                    (local.set $n4
                      (br_on_null $skip_n4 (array.get $node4_arr (struct.get $vdb_node5 $children (local.get $r5)) (local.get $slot5)))
                    )
                    (local.set $acc (call $scan_node4_tail (local.get $n4) (i32.const 0) (local.get $acc) (local.get $vfn)))
                  )
                  (local.set $bits (i64.and (local.get $bits) (i64.sub (local.get $bits) (i64.const 1))))
                  (br $L5_bits)
                )
              )
            )
            (local.set $w5 (i32.add (local.get $w5) (i32.const 1)))
            (br $L5)
          )
        )
      )
    )
    (local.get $acc)
  )

  (elem (table $visit_tbl) (i32.const 0) (ref $leaf_visit_fn) (ref.func $visit_leaf_hash))
  (elem (table $lookup_tbl) (i32.const 0) (ref $lookup_fn) (ref.func $lookup_impl))
)
