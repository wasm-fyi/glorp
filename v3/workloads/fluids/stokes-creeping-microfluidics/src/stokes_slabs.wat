(module
  ;; ==========================================================================
  ;; Wasm 3.0 multi-memory slabs for Stokes microfluidic T-junction solver
  ;;
  ;;   Memory 0 ($m0)        : imported C++ linear memory (MAC grid & Uzawa buffers)
  ;;   Memory 1 ($slab_geom) : 256 KiB channel geometry, wall roughness & BC slab
  ;;   Memory 2 ($slab_hist) : 256 KiB multi-phase velocity/pressure snapshot slab
  ;; ==========================================================================

  (import "main" "memory" (memory $m0 1))
  (memory $slab_geom 4)
  (memory $slab_hist 4)

  (global $geom_writes (mut i32) (i32.const 0))
  (global $geom_reads  (mut i32) (i32.const 0))
  (global $hist_writes (mut i32) (i32.const 0))
  (global $hist_reads  (mut i32) (i32.const 0))

  (func (export "slab_reset")
    (global.set $geom_writes (i32.const 0))
    (global.set $geom_reads  (i32.const 0))
    (global.set $hist_writes (i32.const 0))
    (global.set $hist_reads  (i32.const 0))
    (memory.fill $slab_geom (i32.const 0) (i32.const 0) (i32.const 262144))
    (memory.fill $slab_hist (i32.const 0) (i32.const 0) (i32.const 262144))
  )

  (func (export "geom_upload") (param $dst_off i32) (param $src_m0 i32) (param $len i32)
    (memory.copy $slab_geom $m0 (local.get $dst_off) (local.get $src_m0) (local.get $len))
    (global.set $geom_writes (i32.add (global.get $geom_writes) (i32.const 1)))
  )

  (func (export "geom_fetch") (param $dst_m0 i32) (param $src_off i32) (param $len i32)
    (memory.copy $m0 $slab_geom (local.get $dst_m0) (local.get $src_off) (local.get $len))
    (global.set $geom_reads (i32.add (global.get $geom_reads) (i32.const 1)))
  )

  (func (export "geom_read_f32") (param $byte_off i32) (result f32)
    (f32.load $slab_geom (local.get $byte_off))
  )

  (func (export "hist_upload") (param $dst_off i32) (param $src_m0 i32) (param $len i32)
    (memory.copy $slab_hist $m0 (local.get $dst_off) (local.get $src_m0) (local.get $len))
    (global.set $hist_writes (i32.add (global.get $hist_writes) (i32.const 1)))
  )

  (func (export "hist_fetch") (param $dst_m0 i32) (param $src_off i32) (param $len i32)
    (memory.copy $m0 $slab_hist (local.get $dst_m0) (local.get $src_off) (local.get $len))
    (global.set $hist_reads (i32.add (global.get $hist_reads) (i32.const 1)))
  )

  (func (export "slabs_digest") (result i64)
    (local $h i64)
    (local $off i32)
    (local.set $h (i64.const 0xcbf29ce484222325))

    (local.set $off (i32.const 0))
    (block $d1
      (loop $l1
        (br_if $d1 (i32.ge_u (local.get $off) (i32.const 131072)))
        (local.set $h (i64.mul (i64.xor (local.get $h) (i64.load $slab_geom (local.get $off))) (i64.const 0x100000001b3)))
        (local.set $off (i32.add (local.get $off) (i32.const 16)))
        (br $l1)
      )
    )

    (local.set $off (i32.const 0))
    (block $d2
      (loop $l2
        (br_if $d2 (i32.ge_u (local.get $off) (i32.const 131072)))
        (local.set $h (i64.mul (i64.xor (local.get $h) (i64.load $slab_hist (local.get $off))) (i64.const 0x100000001b3)))
        (local.set $off (i32.add (local.get $off) (i32.const 16)))
        (br $l2)
      )
    )

    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $geom_writes))) (i64.const 0x100000001b3)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $geom_reads)))  (i64.const 0x100000001b3)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $hist_writes))) (i64.const 0x100000001b3)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $hist_reads)))  (i64.const 0x100000001b3)))
    (local.get $h)
  )
)
