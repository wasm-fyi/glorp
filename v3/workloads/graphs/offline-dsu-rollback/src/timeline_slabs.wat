(module
  ;; Wasm 3.0 multi-memory + try_table exception guard for offline DSU timeline slabs
  (import "main" "memory" (memory $m0 1))
  (memory $slab 8)

  (tag $tag_invalid_vertex (param i32))
  (tag $tag_invalid_range  (param i32))

  (global $guard_checks (mut i32) (i32.const 0))
  (global $guard_caught (mut i32) (i32.const 0))
  (global $slab_writes  (mut i32) (i32.const 0))

  (func (export "slab_reset")
    (global.set $guard_checks (i32.const 0))
    (global.set $guard_caught (i32.const 0))
    (global.set $slab_writes  (i32.const 0))
    (memory.fill $slab (i32.const 0) (i32.const 0) (i32.const 524288))
  )

  (func $check_event (param $u i32) (param $v i32) (param $n i32) (param $l i32) (param $r i32)
    (if (i32.or (i32.lt_s (local.get $u) (i32.const 0)) (i32.ge_s (local.get $u) (local.get $n)))
      (then (throw $tag_invalid_vertex (local.get $u)))
    )
    (if (i32.or (i32.lt_s (local.get $v) (i32.const 0)) (i32.ge_s (local.get $v) (local.get $n)))
      (then (throw $tag_invalid_vertex (local.get $v)))
    )
    (if (i32.gt_s (local.get $l) (local.get $r))
      (then (throw $tag_invalid_range (local.get $l)))
    )
  )

  ;; Validates timeline event using Wasm 3.0 try_table; returns 0 if valid, 1/2 if caught
  (func (export "guard_timeline_event")
    (param $u i32) (param $v i32) (param $n i32) (param $l i32) (param $r i32) (result i32)
    (local $err i32)
    (global.set $guard_checks (i32.add (global.get $guard_checks) (i32.const 1)))
    (block $on_v (result i32)
      (block $on_r (result i32)
        (try_table
          (catch $tag_invalid_vertex $on_v)
          (catch $tag_invalid_range $on_r)
          (call $check_event (local.get $u) (local.get $v) (local.get $n) (local.get $l) (local.get $r))
          (return (i32.const 0))
        )
        (return (i32.const 0))
      )
      (local.set $err)
      (global.set $guard_caught (i32.add (global.get $guard_caught) (i32.const 1)))
      (return (i32.add (i32.const 2) (i32.and (local.get $err) (i32.const 0))))
    )
    (local.set $err)
    (global.set $guard_caught (i32.add (global.get $guard_caught) (i32.const 1)))
    (i32.add (i32.const 1) (i32.and (local.get $err) (i32.const 0)))
  )

  ;; Copy query result records from $m0 -> dedicated $slab memory (Memory 1)
  (func (export "slab_store_results") (param $dst_off i32) (param $src_m0 i32) (param $bytes i32)
    (memory.copy $slab $m0 (local.get $dst_off) (local.get $src_m0) (local.get $bytes))
    (global.set $slab_writes (i32.add (global.get $slab_writes) (i32.const 1)))
  )

  ;; Compute FNV-1a digest over $slab written region + guard counters
  (func (export "slab_digest") (param $used_bytes i32) (result i64)
    (local $h i64)
    (local $off i32)
    (local.set $h (i64.const 0xcbf29ce484222325))
    (local.set $off (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $off) (local.get $used_bytes)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.load $slab (local.get $off)))
            (i64.const 0x100000001b3)))
        (local.set $off (i32.add (local.get $off) (i32.const 8)))
        (br $lp)
      )
    )
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $guard_checks))) (i64.const 0x100000001b3)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $guard_caught))) (i64.const 0x100000001b3)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $slab_writes)))  (i64.const 0x100000001b3)))
    (local.get $h)
  )
)
