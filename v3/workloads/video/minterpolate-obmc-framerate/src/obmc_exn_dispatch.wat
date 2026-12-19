(module
  ;; Wasm 3.0 Exceptions (tag, try_table, throw) + Typed Function References (call_ref)
  ;; for OBMC interpolation kernel dispatch and scene-cut fallback recovery.
  (import "env" "obmc_interp_bidir_half" (func $c_half (param i32 i32 i32) (result i32)))
  (import "env" "obmc_interp_bidir_frac" (func $c_frac (param i32 i32 i32) (result i32)))
  (import "env" "obmc_scene_cut_blend" (func $c_cut (param i32 i32 i32) (result i32)))

  (type $interp_fn_t (func (param i32 i32 i32) (result i32)))
  (elem declare func $c_half $c_frac $c_cut)

  (tag $SceneCutDetected (param i32 i32)) ;; (pair_idx, mad_q)

  (func (export "obmc_throw_scenecut") (param $pair_idx i32) (param $mad_q i32)
    (throw $SceneCutDetected (local.get $pair_idx) (local.get $mad_q))
  )

  ;; Dispatch OBMC kernel via typed function reference (call_ref) inside Wasm 3.0 try_table
  (func (export "obmc_dispatch_pair")
    (param $mode i32) (param $pair_idx i32) (param $t_num i32) (param $t_den i32)
    (result i32)
    (local $fn (ref $interp_fn_t))
    (local $cut_pair i32)
    (local $cut_mad i32)

    (if (i32.eq (local.get $mode) (i32.const 0))
      (then (local.set $fn (ref.func $c_half)))
      (else (local.set $fn (ref.func $c_frac)))
    )

    (block $on_cut (result i32 i32)
      (try_table (catch $SceneCutDetected $on_cut)
        (return
          (call_ref $interp_fn_t
            (local.get $pair_idx)
            (local.get $t_num)
            (local.get $t_den)
            (local.get $fn)
          )
        )
      )
      (return (i32.const 0))
    )
    (local.set $cut_mad)
    (local.set $cut_pair)
    ;; Scene cut caught -> fall back to clean keyframe hold via call_ref
    (call_ref $interp_fn_t
      (local.get $cut_pair)
      (local.get $t_num)
      (local.get $t_den)
      (ref.func $c_cut)
    )
  )
)
