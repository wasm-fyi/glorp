(module
  (import "main" "memory" (memory $m0 i64 1))
  ;; Auxiliary memory64 backing arena (16 pages = 1 MiB) for physical 4 KiB slab pages
  (memory $arena64 i64 16)

  (func (export "arena64_reset")
    (memory.fill $arena64 (i64.const 0) (i32.const 0) (i64.const 1048576))
  )

  ;; Branch-hinted bulk-memory zero-fill of a 4 KiB slab page in memory64
  (func (export "arena64_zero_page") (param $page_idx i32) (param $poison i32)
    (local $addr i64)
    (local.set $addr (i64.shl (i64.extend_i32_u (local.get $page_idx)) (i64.const 12)))
    (@metadata.code.branch_hint "\01")
    (if (i64.lt_u (local.get $addr) (i64.const 1044480))
      (then
        (memory.fill $arena64 (local.get $addr) (local.get $poison) (i64.const 4096))
      )
    )
  )

  ;; Branch-hinted bulk-memory copy between two slab objects inside memory64
  (func (export "arena64_copy_obj") (param $dst64 i64) (param $src64 i64) (param $len i32)
    (@metadata.code.branch_hint "\01")
    (if (i32.gt_u (local.get $len) (i32.const 0))
      (then
        (memory.copy $arena64 $arena64
          (local.get $dst64)
          (local.get $src64)
          (i64.extend_i32_u (local.get $len)))
      )
    )
  )

  ;; Write deterministic 64-bit tag & read back from memory64 arena
  (func (export "arena64_stamp_obj") (param $addr64 i64) (param $size i32) (param $tag i64) (result i64)
    (local $prev i64)
    (@metadata.code.branch_hint "\00")
    (if (i64.ge_u (i64.add (local.get $addr64) (i64.extend_i32_u (local.get $size))) (i64.const 1048576))
      (then (return (i64.const 0))))
    (local.set $prev (i64.load $arena64 (local.get $addr64)))
    (i64.store $arena64 (local.get $addr64) (local.get $tag))
    (if (i32.ge_u (local.get $size) (i32.const 16))
      (then
        (i64.store $arena64 (i64.add (local.get $addr64) (i64.const 8))
          (i64.xor (local.get $tag) (local.get $addr64)))))
    (i64.xor (local.get $prev) (local.get $tag))
  )

  (func (export "arena64_digest") (param $pages i32) (result i64)
    (local $i i32)
    (local $lim i64)
    (local $p i64)
    (local $acc i64)
    (local.set $acc (i64.const 0xcbf29ce484222325))
    (local.set $lim (i64.shl (i64.extend_i32_u (local.get $pages)) (i64.const 12)))
    (if (i64.gt_u (local.get $lim) (i64.const 1048576))
      (then (local.set $lim (i64.const 1048576))))
    (local.set $p (i64.const 0))
    (block $done
      (loop $lp
        (br_if $done (i64.ge_u (local.get $p) (local.get $lim)))
        (local.set $acc (i64.mul (i64.xor (local.get $acc) (i64.load $arena64 (local.get $p))) (i64.const 1099511628211)))
        (local.set $p (i64.add (local.get $p) (i64.const 64)))
        (br $lp)
      )
    )
    (local.get $acc)
  )
)
