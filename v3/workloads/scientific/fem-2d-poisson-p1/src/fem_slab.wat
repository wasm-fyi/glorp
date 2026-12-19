(module
  (import "main" "memory" (memory $m0 i64 1))

  ;; Dedicated 64-bit secondary linear memory slab (16 pages = 1 MiB) for unstructured FEM mesh storage:
  ;;   0x00000 .. 0x3FFFF : Node records (32 bytes each: x(f64), y(f64), bc_val(f64), is_bc(i32), pad(i32))
  ;;   0x40000 .. 0x7FFFF : Triangle records (16 bytes each: v0(i32), v1(i32), v2(i32), mat(i32))
  (memory $mesh_slab i64 16)

  (func (export "fem_slab_reset")
    (memory.fill $mesh_slab (i64.const 0) (i32.const 0) (i64.const 0x80000))
  )

  (func (export "fem_slab_store_node")
    (param $idx i32) (param $x f64) (param $y f64) (param $bc_val f64) (param $is_bc i32)
    (local $off i64)
    (local.set $off (i64.shl (i64.extend_i32_u (local.get $idx)) (i64.const 5)))
    (f64.store $mesh_slab (local.get $off) (local.get $x))
    (f64.store $mesh_slab (i64.add (local.get $off) (i64.const 8)) (local.get $y))
    (f64.store $mesh_slab (i64.add (local.get $off) (i64.const 16)) (local.get $bc_val))
    (i32.store $mesh_slab (i64.add (local.get $off) (i64.const 24)) (local.get $is_bc))
  )

  ;; Multi-value load of node (x, y, bc_val, is_bc) from secondary memory $mesh_slab
  (func (export "fem_slab_load_node") (param $idx i32) (param $out_ptr i64) (result i32)
    (local $off i64)
    (local.set $off (i64.shl (i64.extend_i32_u (local.get $idx)) (i64.const 5)))
    (memory.copy $m0 $mesh_slab (local.get $out_ptr) (local.get $off) (i64.const 24))
    (i32.load $mesh_slab (i64.add (local.get $off) (i64.const 24)))
  )

  (func (export "fem_slab_store_tri")
    (param $idx i32) (param $v0 i32) (param $v1 i32) (param $v2 i32) (param $mat i32)
    (local $off i64)
    (local.set $off (i64.add (i64.const 0x40000) (i64.shl (i64.extend_i32_u (local.get $idx)) (i64.const 4))))
    (i32.store $mesh_slab (local.get $off) (local.get $v0))
    (i32.store $mesh_slab (i64.add (local.get $off) (i64.const 4)) (local.get $v1))
    (i32.store $mesh_slab (i64.add (local.get $off) (i64.const 8)) (local.get $v2))
    (i32.store $mesh_slab (i64.add (local.get $off) (i64.const 12)) (local.get $mat))
  )

  (func (export "fem_slab_load_tri") (param $idx i32) (param $out_ptr i64)
    (local $off i64)
    (local.set $off (i64.add (i64.const 0x40000) (i64.shl (i64.extend_i32_u (local.get $idx)) (i64.const 4))))
    (memory.copy $m0 $mesh_slab (local.get $out_ptr) (local.get $off) (i64.const 16))
  )
)
