(module
  (import "env" "memory" (memory $m0 1))

  ;; Typed function reference for grasp quality metrics: (mu_margin1, mu_margin2, width, clearance) -> score
  (type $quality_fn (func (param f32 f32 f32 f32) (result f32)))

  (elem declare func $score_force_closure $score_centering)

  ;; Wasm 3.0 exception tags for kinematic / contact rejection reasons
  (tag $tag_thickness_fail (param i32))
  (tag $tag_friction_slip (param i32))
  (tag $tag_jaw_collision (param i32))

  (func $score_force_closure (type $quality_fn)
    (param $c1 f32) (param $c2 f32) (param $width f32) (param $clear f32) (result f32)
    ;; Combines minimum friction margin + jaw clearance + optimal mid-aperture bonus
    (local $min_c f32)
    (local $w_pen f32)
    (local.set $min_c (f32.min (local.get $c1) (local.get $c2)))
    (local.set $w_pen (f32.abs (f32.sub (local.get $width) (f32.const 0.048))))
    (f32.add
      (f32.mul (local.get $min_c) (f32.const 2.2))
      (f32.sub (f32.mul (local.get $clear) (f32.const 0.8)) (f32.mul (local.get $w_pen) (f32.const 4.0))))
  )

  (func $score_centering (type $quality_fn)
    (param $c1 f32) (param $c2 f32) (param $width f32) (param $clear f32) (result f32)
    (f32.add
      (f32.mul (f32.add (local.get $c1) (local.get $c2)) (f32.const 1.15))
      (f32.sub (local.get $clear) (f32.mul (local.get $width) (f32.const 1.5))))
  )

  (func $validate_inner
    (param $width f32) (param $min_w f32) (param $max_w f32)
    (param $c1 f32) (param $c2 f32) (param $cos_mu f32)
    (param $collides i32) (param $cand_id i32) (param $mode i32)
    (result f32)
    (local $fn_ref (ref $quality_fn))
    (local $clear f32)

    (if (i32.or (f32.lt (local.get $width) (local.get $min_w))
                (f32.gt (local.get $width) (local.get $max_w)))
      (then (throw $tag_thickness_fail (local.get $cand_id)))
    )
    (if (i32.or (f32.lt (local.get $c1) (local.get $cos_mu))
                (f32.lt (local.get $c2) (local.get $cos_mu)))
      (then (throw $tag_friction_slip (local.get $cand_id)))
    )
    (if (i32.ne (local.get $collides) (i32.const 0))
      (then (throw $tag_jaw_collision (local.get $cand_id)))
    )

    (local.set $clear (f32.sub (local.get $max_w) (local.get $width)))
    (if (result (ref $quality_fn)) (i32.eq (local.get $mode) (i32.const 0))
      (then (ref.func $score_force_closure))
      (else (ref.func $score_centering))
    )
    (local.set $fn_ref)
    (call_ref $quality_fn
      (local.get $c1) (local.get $c2) (local.get $width) (local.get $clear)
      (local.get $fn_ref))
  )

  ;; Guarded Wasm 3.0 try_table grasp evaluation:
  ;; Writes status (0=ok, 1=thickness, 2=friction, 3=collision) to *out_status and returns quality score (or -1.0)
  (func (export "grasp_validate_guarded")
    (param $width f32) (param $min_w f32) (param $max_w f32)
    (param $c1 f32) (param $c2 f32) (param $cos_mu f32)
    (param $collides i32) (param $cand_id i32) (param $mode i32)
    (param $out_status_ptr i32)
    (result f32)
    (block $on_coll (result i32)
      (block $on_fric (result i32)
        (block $on_thick (result i32)
          (try_table (result f32)
            (catch $tag_thickness_fail $on_thick)
            (catch $tag_friction_slip $on_fric)
            (catch $tag_jaw_collision $on_coll)
            (call $validate_inner
              (local.get $width) (local.get $min_w) (local.get $max_w)
              (local.get $c1) (local.get $c2) (local.get $cos_mu)
              (local.get $collides) (local.get $cand_id) (local.get $mode))
          )
          (i32.store $m0 (local.get $out_status_ptr) (i32.const 0))
          (return)
        )
        (drop)
        (i32.store $m0 (local.get $out_status_ptr) (i32.const 1))
        (return (f32.const -1.0))
      )
      (drop)
      (i32.store $m0 (local.get $out_status_ptr) (i32.const 2))
      (return (f32.const -1.0))
    )
    (drop)
    (i32.store $m0 (local.get $out_status_ptr) (i32.const 3))
    (return (f32.const -1.0))
  )
)
