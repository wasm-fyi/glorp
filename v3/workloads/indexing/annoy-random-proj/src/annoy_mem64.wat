(module
  ;; Wasm 3.0 Memory64 Slab for Annoy Random-Projection Forest:
  ;;   0x000000 .. 0x3FFFFF (4 MB): 16,384 vector/hyperplane slots x 256 bytes (64 f32)
  ;;   0x400000 .. 0x5FFFFF (2 MB): 32,768 tree nodes x 64 bytes
  ;;     +0:  i64 left_child
  ;;     +8:  i64 right_child
  ;;     +16: i64 leaf_off (byte offset in leaf region)
  ;;     +24: i32 hp_slot
  ;;     +28: i32 leaf_len
  ;;     +32: i32 is_leaf
  ;;     +36: f32 bias
  ;;   0x600000 .. 0x7FFFFF (2 MB): contiguous i32 leaf item IDs
  (memory $slab64 i64 256 512)

  (global $next_hp_slot (mut i32) (i32.const 4128))
  (global $next_node_id (mut i64) (i64.const 0))
  (global $leaf_cursor (mut i64) (i64.const 0xC00000))

  (func (export "slab64_reset")
    (global.set $next_hp_slot (i32.const 4128))
    (global.set $next_node_id (i64.const 0))
    (global.set $leaf_cursor (i64.const 0xC00000))
  )

  (func (export "slab64_write_vec_f32") (param $slot i32) (param $dim i32) (param $val f32)
    (local $addr i64)
    (local.set $addr
      (i64.add
        (i64.shl (i64.extend_i32_u (local.get $slot)) (i64.const 8))
        (i64.shl (i64.extend_i32_u (local.get $dim)) (i64.const 2))))
    (f32.store $slab64 (local.get $addr) (local.get $val))
  )

  (func (export "slab64_read_vec_f32") (param $slot i32) (param $dim i32) (result f32)
    (local $addr i64)
    (local.set $addr
      (i64.add
        (i64.shl (i64.extend_i32_u (local.get $slot)) (i64.const 8))
        (i64.shl (i64.extend_i32_u (local.get $dim)) (i64.const 2))))
    (f32.load $slab64 (local.get $addr))
  )

  ;; Compute squared Euclidean distance between two 64-D vectors in memory64 using relaxed FMA
  (func (export "slab64_sqdist64") (param $slot_a i32) (param $slot_b i32) (result f32)
    (local $pa i64)
    (local $pb i64)
    (local $k i32)
    (local $acc v128)
    (local $diff v128)
    (local $s1 v128)
    (local.set $pa (i64.shl (i64.extend_i32_u (local.get $slot_a)) (i64.const 8)))
    (local.set $pb (i64.shl (i64.extend_i32_u (local.get $slot_b)) (i64.const 8)))
    (local.set $acc (f32x4.splat (f32.const 0)))
    (local.set $k (i32.const 0))
    (loop $L
      (local.set $diff
        (f32x4.sub
          (v128.load $slab64 (local.get $pa))
          (v128.load $slab64 (local.get $pb))))
      (local.set $acc
        (f32x4.relaxed_madd (local.get $diff) (local.get $diff) (local.get $acc)))
      (local.set $pa (i64.add (local.get $pa) (i64.const 16)))
      (local.set $pb (i64.add (local.get $pb) (i64.const 16)))
      (local.set $k (i32.add (local.get $k) (i32.const 1)))
      (br_if $L (i32.lt_u (local.get $k) (i32.const 16)))
    )
    (f32.add
      (f32.add (f32x4.extract_lane 0 (local.get $acc)) (f32x4.extract_lane 1 (local.get $acc)))
      (f32.add (f32x4.extract_lane 2 (local.get $acc)) (f32x4.extract_lane 3 (local.get $acc))))
  )

  ;; Compute dot product between two 64-D vectors in memory64 using relaxed FMA
  (func (export "slab64_dot64") (param $slot_a i32) (param $slot_b i32) (result f32)
    (local $pa i64)
    (local $pb i64)
    (local $k i32)
    (local $acc v128)
    (local $s1 v128)
    (local.set $pa (i64.shl (i64.extend_i32_u (local.get $slot_a)) (i64.const 8)))
    (local.set $pb (i64.shl (i64.extend_i32_u (local.get $slot_b)) (i64.const 8)))
    (local.set $acc (f32x4.splat (f32.const 0)))
    (local.set $k (i32.const 0))
    (loop $L
      (local.set $acc
        (f32x4.relaxed_madd
          (v128.load $slab64 (local.get $pa))
          (v128.load $slab64 (local.get $pb))
          (local.get $acc)))
      (local.set $pa (i64.add (local.get $pa) (i64.const 16)))
      (local.set $pb (i64.add (local.get $pb) (i64.const 16)))
      (local.set $k (i32.add (local.get $k) (i32.const 1)))
      (br_if $L (i32.lt_u (local.get $k) (i32.const 16)))
    )
    (f32.add
      (f32.add (f32x4.extract_lane 0 (local.get $acc)) (f32x4.extract_lane 1 (local.get $acc)))
      (f32.add (f32x4.extract_lane 2 (local.get $acc)) (f32x4.extract_lane 3 (local.get $acc))))
  )

  (func (export "slab64_alloc_hp_slot") (result i32)
    (local $s i32)
    (local.set $s (global.get $next_hp_slot))
    (global.set $next_hp_slot (i32.add (local.get $s) (i32.const 1)))
    (local.get $s)
  )

  (func (export "slab64_alloc_node") (result i64)
    (local $id i64)
    (local.set $id (global.get $next_node_id))
    (global.set $next_node_id (i64.add (local.get $id) (i64.const 1)))
    (local.get $id)
  )

  (func $node_addr (param $node_id i64) (result i64)
    (i64.add (i64.const 0x800000) (i64.shl (local.get $node_id) (i64.const 6)))
  )

  (func (export "slab64_set_split_node")
    (param $node_id i64) (param $left i64) (param $right i64) (param $hp_slot i32) (param $bias f32)
    (local $addr i64)
    (local.set $addr (call $node_addr (local.get $node_id)))
    (i64.store $slab64 (local.get $addr) (local.get $left))
    (i64.store $slab64 (i64.add (local.get $addr) (i64.const 8)) (local.get $right))
    (i64.store $slab64 (i64.add (local.get $addr) (i64.const 16)) (i64.const 0))
    (i32.store $slab64 (i64.add (local.get $addr) (i64.const 24)) (local.get $hp_slot))
    (i32.store $slab64 (i64.add (local.get $addr) (i64.const 28)) (i32.const 0))
    (i32.store $slab64 (i64.add (local.get $addr) (i64.const 32)) (i32.const 0))
    (f32.store $slab64 (i64.add (local.get $addr) (i64.const 36)) (local.get $bias))
  )

  (func (export "slab64_set_leaf_node")
    (param $node_id i64) (param $leaf_off i64) (param $leaf_len i32)
    (local $addr i64)
    (local.set $addr (call $node_addr (local.get $node_id)))
    (i64.store $slab64 (local.get $addr) (i64.const -1))
    (i64.store $slab64 (i64.add (local.get $addr) (i64.const 8)) (i64.const -1))
    (i64.store $slab64 (i64.add (local.get $addr) (i64.const 16)) (local.get $leaf_off))
    (i32.store $slab64 (i64.add (local.get $addr) (i64.const 24)) (i32.const -1))
    (i32.store $slab64 (i64.add (local.get $addr) (i64.const 28)) (local.get $leaf_len))
    (i32.store $slab64 (i64.add (local.get $addr) (i64.const 32)) (i32.const 1))
    (f32.store $slab64 (i64.add (local.get $addr) (i64.const 36)) (f32.const 0))
  )

  (func (export "slab64_leaf_cursor") (result i64)
    (global.get $leaf_cursor)
  )

  (func (export "slab64_append_leaf_item") (param $item_id i32)
    (local $cur i64)
    (local.set $cur (global.get $leaf_cursor))
    (i32.store $slab64 (local.get $cur) (local.get $item_id))
    (global.set $leaf_cursor (i64.add (local.get $cur) (i64.const 4)))
  )

  (func (export "slab64_get_node_is_leaf") (param $node_id i64) (result i32)
    (i32.load $slab64 (i64.add (call $node_addr (local.get $node_id)) (i64.const 32)))
  )

  (func (export "slab64_get_node_left") (param $node_id i64) (result i64)
    (i64.load $slab64 (call $node_addr (local.get $node_id)))
  )

  (func (export "slab64_get_node_right") (param $node_id i64) (result i64)
    (i64.load $slab64 (i64.add (call $node_addr (local.get $node_id)) (i64.const 8)))
  )

  (func (export "slab64_get_node_leaf_off") (param $node_id i64) (result i64)
    (i64.load $slab64 (i64.add (call $node_addr (local.get $node_id)) (i64.const 16)))
  )

  (func (export "slab64_get_node_hp_slot") (param $node_id i64) (result i32)
    (i32.load $slab64 (i64.add (call $node_addr (local.get $node_id)) (i64.const 24)))
  )

  (func (export "slab64_get_node_leaf_len") (param $node_id i64) (result i32)
    (i32.load $slab64 (i64.add (call $node_addr (local.get $node_id)) (i64.const 28)))
  )

  (func (export "slab64_get_node_bias") (param $node_id i64) (result f32)
    (f32.load $slab64 (i64.add (call $node_addr (local.get $node_id)) (i64.const 36)))
  )

  (func (export "slab64_get_leaf_item") (param $leaf_off i64) (param $idx i32) (result i32)
    (i32.load $slab64
      (i64.add (local.get $leaf_off) (i64.shl (i64.extend_i32_u (local.get $idx)) (i64.const 2))))
  )

  (func (export "slab64_node_count") (result i64)
    (global.get $next_node_id)
  )
)
