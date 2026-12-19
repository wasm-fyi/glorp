(module
  ;; Wasm 3.0 memory64 archive & histogram store merged alongside AssemblyScript wasm32 memory
  (import "env" "memory" (memory $m0 1))
  (memory $mem64 i64 4)

  ;; Archive `count` i32 elements from wasm32 $m0[src_ptr] into memory64 $mem64[dst_off64]
  (func (export "mem64_archive_i32") (param $dst_off64 i64) (param $src_ptr i32) (param $count i32)
    (local $i i32)
    (local $v i32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $i) (local.get $count)))
        (local.set $v (i32.load $m0 (i32.add (local.get $src_ptr) (i32.shl (local.get $i) (i32.const 2)))))
        (i32.store $mem64
          (i64.add (local.get $dst_off64) (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 2)))
          (local.get $v))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Hash `count` i32 elements directly out of memory64 $mem64[off64] via FNV-1a
  (func (export "mem64_hash_i32") (param $off64 i64) (param $count i32) (param $seed i64) (result i64)
    (local $i i32)
    (local $h i64)
    (local $v i32)
    (local.set $h (local.get $seed))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $i) (local.get $count)))
        (local.set $v
          (i32.load $mem64
            (i64.add (local.get $off64) (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 2)))))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.extend_i32_u (local.get $v)))
            (i64.const 1099511628211)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )
)
