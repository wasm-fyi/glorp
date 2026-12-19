(module
  (import "env" "memory" (memory $mem0 i64 1))
  ;; Auxiliary memory64 bank 1 ($chunk_mem): 16 pages = 1 MiB dedicated HDF5 chunk cache & filter arena
  (memory $chunk_mem i64 16)

  (func (export "hdf5_mem_reset")
    (memory.fill $chunk_mem (i64.const 0) (i32.const 0) (i64.const 1048576))
  )

  ;; Stage chunk bytes from $mem0[src_ptr..src_ptr+len] into $chunk_mem[cache_off..cache_off+len]
  (func (export "hdf5_cache_write") (param $cache_off i64) (param $src_ptr i64) (param $len i64)
    (if (i64.gt_u (local.get $len) (i64.const 0))
      (then
        (memory.copy $chunk_mem $mem0 (local.get $cache_off) (local.get $src_ptr) (local.get $len))
      )
    )
  )

  ;; Read staged chunk bytes from $chunk_mem[cache_off..cache_off+len] into $mem0[dst_ptr..dst_ptr+len]
  (func (export "hdf5_cache_read") (param $dst_ptr i64) (param $cache_off i64) (param $len i64)
    (if (i64.gt_u (local.get $len) (i64.const 0))
      (then
        (memory.copy $mem0 $chunk_mem (local.get $dst_ptr) (local.get $cache_off) (local.get $len))
      )
    )
  )

  ;; Compute Fletcher-32 checksum directly inside auxiliary memory64 $chunk_mem
  (func (export "hdf5_cache_fletcher32") (param $cache_off i64) (param $len i64) (result i32)
    (local $pos i64)
    (local $end i64)
    (local $sum1 i32)
    (local $sum2 i32)
    (local $word i32)
    (local $hi i32)
    (local $lo i32)

    (local.set $sum1 (i32.const 0))
    (local.set $sum2 (i32.const 0))
    (local.set $pos (local.get $cache_off))
    (local.set $end (i64.add (local.get $cache_off) (local.get $len)))

    (block $done
      (loop $lp
        (br_if $done (i64.ge_u (local.get $pos) (local.get $end)))
        (local.set $hi (i32.load8_u $chunk_mem (local.get $pos)))
        (local.set $lo
          (if (result i32) (i64.lt_u (i64.add (local.get $pos) (i64.const 1)) (local.get $end))
            (then (i32.load8_u $chunk_mem (i64.add (local.get $pos) (i64.const 1))))
            (else (i32.const 0))
          ))
        (local.set $word (i32.or (i32.shl (local.get $hi) (i32.const 8)) (local.get $lo)))
        (local.set $sum1 (i32.rem_u (i32.add (local.get $sum1) (local.get $word)) (i32.const 65535)))
        (local.set $sum2 (i32.rem_u (i32.add (local.get $sum2) (local.get $sum1)) (i32.const 65535)))
        (local.set $pos (i64.add (local.get $pos) (i64.const 2)))
        (br $lp)
      )
    )
    (i32.or (i32.shl (local.get $sum2) (i32.const 16)) (local.get $sum1))
  )

  ;; Mix FNV-1a 64-bit over $chunk_mem region
  (func (export "hdf5_cache_hash64") (param $cache_off i64) (param $len i64) (result i64)
    (local $pos i64)
    (local $end i64)
    (local $h i64)
    (local.set $h (i64.const -3750763034362895579))
    (local.set $pos (local.get $cache_off))
    (local.set $end (i64.add (local.get $cache_off) (local.get $len)))
    (block $done
      (loop $lp
        (br_if $done (i64.ge_u (local.get $pos) (local.get $end)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.load8_u $chunk_mem (local.get $pos)))
            (i64.const 1099511628211)))
        (local.set $pos (i64.add (local.get $pos) (i64.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )
)
