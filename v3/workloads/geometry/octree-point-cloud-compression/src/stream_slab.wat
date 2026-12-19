(module
  ;; Memory 0 ($m0): imported Memory64 main D/C linear memory
  (import "main" "memory" (memory $m0 i64 1))
  ;; Memory 1 ($bitstream): dedicated Memory64 secondary slab (4 MiB = 64 pages) for rANS compressed octree streams
  (memory $bitstream i64 64)

  (global $bytes_written (mut i64) (i64.const 0))

  (func (export "slab_reset")
    (global.set $bytes_written (i64.const 0))
    (memory.fill $bitstream (i64.const 0) (i32.const 0) (i64.const 4194304))
  )

  (func (export "slab_upload") (param $dst i64) (param $src_m0 i64) (param $len i64)
    (memory.copy $bitstream $m0 (local.get $dst) (local.get $src_m0) (local.get $len))
    (global.set $bytes_written (i64.add (global.get $bytes_written) (local.get $len)))
  )

  (func (export "slab_download") (param $dst_m0 i64) (param $src i64) (param $len i64)
    (memory.copy $m0 $bitstream (local.get $dst_m0) (local.get $src) (local.get $len))
  )

  (func (export "slab_digest") (param $byte_len i64) (result i64)
    (local $i i64)
    (local $h i64)
    (local.set $i (i64.const 0))
    (local.set $h (i64.const 0xcbf29ce484222325))
    (block $done
      (loop $lp
        (br_if $done (i64.ge_u (local.get $i) (local.get $byte_len)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.load8_u $bitstream (local.get $i)))
            (i64.const 0x100000001b3)))
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $lp)
      )
    )
    (i64.xor (local.get $h) (global.get $bytes_written))
  )
)
