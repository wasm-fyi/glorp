(module
  ;; Wasm 3.0 multi-memory + memory64 + extended-const reference frame & temporal MV store
  (import "env" "memory" (memory $m0 i64 1))
  (memory $ref_mem i64 8)

  ;; Extended-const offsets in $ref_mem
  (global $REF_SLOT_STRIDE i64 (i64.mul (i64.const 32768) (i64.const 1)))
  (global $MV_BASE i64 (i64.mul (i64.const 65536) (i64.const 4)))
  (global $MV_SLOT_STRIDE i64 (i64.mul (i64.const 4096) (i64.const 1)))

  (func (export "epzs_mm_reset")
    (memory.fill $ref_mem (i64.const 0) (i32.const 0) (i64.const 524288))
  )

  ;; Store reference frame bytes from $m0[src] into $ref_mem[slot * REF_SLOT_STRIDE]
  (func (export "epzs_mm_store_ref") (param $slot i64) (param $src i64) (param $nbytes i32)
    (local $dst i64)
    (local.set $dst (i64.mul (local.get $slot) (global.get $REF_SLOT_STRIDE)))
    (memory.copy $ref_mem $m0
      (local.get $dst)
      (local.get $src)
      (i64.extend_i32_u (local.get $nbytes)))
  )

  ;; Load reference frame bytes from $ref_mem into $m0[dst]
  (func (export "epzs_mm_load_ref") (param $slot i64) (param $dst i64) (param $nbytes i32)
    (local $src i64)
    (local.set $src (i64.mul (local.get $slot) (global.get $REF_SLOT_STRIDE)))
    (memory.copy $m0 $ref_mem
      (local.get $dst)
      (local.get $src)
      (i64.extend_i32_u (local.get $nbytes)))
  )

  ;; Store EpzsResult array (16 bytes each) into $ref_mem MV cache
  (func (export "epzs_mm_store_mvs") (param $slot i64) (param $src i64) (param $count i32)
    (local $dst i64)
    (local.set $dst
      (i64.add (global.get $MV_BASE) (i64.mul (local.get $slot) (global.get $MV_SLOT_STRIDE))))
    (memory.copy $ref_mem $m0
      (local.get $dst)
      (local.get $src)
      (i64.mul (i64.extend_i32_u (local.get $count)) (i64.const 16)))
  )

  ;; Hash stored EpzsResult fields directly from $ref_mem
  (func (export "epzs_mm_hash_mvs") (param $slot i64) (param $count i32) (param $seed i64) (result i64)
    (local $base i64)
    (local $i i32)
    (local $h i64)
    (local $off i64)
    (local.set $base
      (i64.add (global.get $MV_BASE) (i64.mul (local.get $slot) (global.get $MV_SLOT_STRIDE))))
    (local.set $h (local.get $seed))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $count)))
        (local.set $off (i64.add (local.get $base) (i64.mul (i64.extend_i32_u (local.get $i)) (i64.const 16))))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.load $ref_mem (local.get $off)))
            (i64.const 1099511628211)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.load $ref_mem (i64.add (local.get $off) (i64.const 8))))
            (i64.const 1099511628211)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )
)
