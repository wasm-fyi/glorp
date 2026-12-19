(module
  (import "main" "memory" (memory $m0 1))

  ;; Wasm 3.0 extended-const global: biome table stride (7 biome thresholds)
  (global $BIOME_COUNT i32 (i32.add (i32.const 3) (i32.mul (i32.const 2) (i32.const 2))))

  ;; Tail-recursive 4-wide fBm octave accumulator with Wasm 3.0 branch-hinting & relaxed-simd FMA.
  ;; `oct_ptr` stores `num_oct` x [f32; 4] noise samples (stride 16 bytes).
  ;; `amp_ptr` stores `num_oct` f32 amplitudes (stride 4 bytes).
  (func $fbm_accum_tail
    (param $oct_ptr i32)
    (param $amp_ptr i32)
    (param $idx i32)
    (param $num_oct i32)
    (param $acc v128)
    (result v128)
    (local $n4 v128)
    (local $a4 v128)
    (@metadata.code.branch_hint "\00")
    (if (i32.ge_u (local.get $idx) (local.get $num_oct))
      (then (return (local.get $acc)))
    )
    (local.set $n4 (v128.load $m0 (i32.add (local.get $oct_ptr) (i32.shl (local.get $idx) (i32.const 4)))))
    (local.set $a4 (f32x4.splat (f32.load $m0 (i32.add (local.get $amp_ptr) (i32.shl (local.get $idx) (i32.const 2))))))
    (return_call $fbm_accum_tail
      (local.get $oct_ptr)
      (local.get $amp_ptr)
      (i32.add (local.get $idx) (i32.const 1))
      (local.get $num_oct)
      (f32x4.relaxed_madd (local.get $n4) (local.get $a4) (local.get $acc)))
  )

  (func (export "terrain_fbm_combine4")
    (param $oct_ptr i32)
    (param $amp_ptr i32)
    (param $num_oct i32)
    (param $out_ptr i32)
    (local $res v128)
    (local.set $res
      (call $fbm_accum_tail
        (local.get $oct_ptr)
        (local.get $amp_ptr)
        (i32.const 0)
        (local.get $num_oct)
        (v128.const f32x4 0.0 0.0 0.0 0.0)))
    (v128.store $m0 (local.get $out_ptr) (local.get $res))
  )

  ;; Tail-recursive biome & cave classifier with Wasm 3.0 branch hints
  (func (export "terrain_classify_biome")
    (param $elev f32)
    (param $moist f32)
    (param $slope f32)
    (result i32)
    ;; Deep water / ocean
    (@metadata.code.branch_hint "\00")
    (if (f32.lt (local.get $elev) (f32.const -0.18))
      (then (return (i32.const 0)))
    )
    ;; River / beach margin
    (@metadata.code.branch_hint "\00")
    (if (f32.lt (local.get $elev) (f32.const -0.02))
      (then (return (i32.const 1)))
    )
    ;; Alpine rock / snow peak
    (@metadata.code.branch_hint "\00")
    (if (f32.gt (local.get $elev) (f32.const 0.56))
      (then
        (@metadata.code.branch_hint "\01")
        (if (f32.lt (local.get $slope) (f32.const 0.45))
          (then (return (i32.sub (global.get $BIOME_COUNT) (i32.const 1))))
        )
        (return (i32.const 5))
      )
    )
    ;; River channel in humid lowlands
    (@metadata.code.branch_hint "\00")
    (if (i32.and (f32.gt (local.get $moist) (f32.const 0.62)) (f32.lt (local.get $elev) (f32.const 0.25)))
      (then (return (i32.const 2)))
    )
    ;; Forest vs Plains/Steppe
    (@metadata.code.branch_hint "\01")
    (if (f32.gt (local.get $moist) (f32.const 0.22))
      (then (return (i32.const 4)))
    )
    (i32.const 3)
  )
)
