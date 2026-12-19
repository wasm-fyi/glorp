(module
  (import "main" "memory" (memory $m0 1))

  ;; Wasm 3.0 extended-const global: stride in bytes of a 4-lane f32 pattern activation vector (16 bytes)
  (global $VEC4_STRIDE i32 (i32.add (i32.const 8) (i32.mul (i32.const 2) (i32.const 4))))

  ;; Tail-recursive edge accumulator for 4 patterns simultaneously in v128 f32x4 lanes.
  ;; Each edge entry at `edges_ptr + idx * 8` is (src_slot: u32, weight: f32).
  ;; `acts_ptr + src_slot * 16` holds 4 pattern activations (v128 f32x4).
  (func $accum_edges_tail
    (param $edges_ptr i32)
    (param $acts_ptr i32)
    (param $idx i32)
    (param $end i32)
    (param $acc v128)
    (result v128)
    (local $eoff i32)
    (local $src i32)
    (local $w v128)
    (local $a v128)
    (if (i32.ge_u (local.get $idx) (local.get $end))
      (then (return (local.get $acc)))
    )
    (local.set $eoff (i32.add (local.get $edges_ptr) (i32.shl (local.get $idx) (i32.const 3))))
    (local.set $src (i32.load $m0 (local.get $eoff)))
    (local.set $w (f32x4.splat (f32.load $m0 (i32.add (local.get $eoff) (i32.const 4)))))
    (local.set $a (v128.load $m0 (i32.add (local.get $acts_ptr) (i32.mul (local.get $src) (global.get $VEC4_STRIDE)))))
    (return_call $accum_edges_tail
      (local.get $edges_ptr)
      (local.get $acts_ptr)
      (i32.add (local.get $idx) (i32.const 1))
      (local.get $end)
      (f32x4.relaxed_madd (local.get $w) (local.get $a) (local.get $acc)))
  )

  ;; Accumulates incoming edges + bias into `out4_ptr` (4 f32 lanes).
  (func (export "neat_accum_node_batch4")
    (param $edges_ptr i32)
    (param $acts_ptr i32)
    (param $start i32)
    (param $len i32)
    (param $bias f32)
    (param $out4_ptr i32)
    (local $acc v128)
    (local.set $acc
      (call $accum_edges_tail
        (local.get $edges_ptr)
        (local.get $acts_ptr)
        (local.get $start)
        (i32.add (local.get $start) (local.get $len))
        (f32x4.splat (local.get $bias))))
    (v128.store $m0 (local.get $out4_ptr) (local.get $acc))
  )
)
