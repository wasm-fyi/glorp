(module
  ;; Branch-hinting Wasm 3.0 predicates for multiphase drift-flux SPH

  ;; Most particle pairs lie inside the spatial hash kernel cutoff only ~35% of tests
  (func (export "mp_bh_in_kernel") (param $r2 f32) (param $h2 f32) (result i32)
    (@metadata.code.branch_hint "\00")
    (if (result i32) (f32.lt (local.get $r2) (local.get $h2))
      (then (i32.const 1))
      (else (i32.const 0))
    )
  )

  ;; Immiscible oil-water interface pair check (phase 1 fraction difference)
  (func (export "mp_bh_is_immiscible_pair") (param $a1_i f32) (param $a1_j f32) (result i32)
    (local $prod f32)
    (local.set $prod (f32.mul (local.get $a1_i) (f32.sub (f32.const 1.0) (local.get $a1_j))))
    (@metadata.code.branch_hint "\00")
    (if (result i32) (f32.gt (local.get $prod) (f32.const 0.08))
      (then (i32.const 1))
      (else (i32.const 0))
    )
  )

  ;; Fast-path check for volume fraction simplex [0, 1]^3 invariance
  (func (export "mp_bh_needs_simplex_clamp") (param $a0 f32) (param $a1 f32) (param $a2 f32) (result i32)
    (local $neg i32)
    (local.set $neg
      (i32.or
        (f32.lt (local.get $a0) (f32.const 0.0))
        (i32.or (f32.lt (local.get $a1) (f32.const 0.0)) (f32.lt (local.get $a2) (f32.const 0.0)))))
    (@metadata.code.branch_hint "\00")
    (if (result i32) (local.get $neg)
      (then (i32.const 1))
      (else (i32.const 0))
    )
  )
)
