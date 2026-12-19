(module
  ;; Wasm 3.0 typed-function-references, exceptions, and branch-hinting module
  ;; for porous catalytic converter Langmuir-Hinshelwood regime dispatch & runaway guards.

  (type $regime_fn (func (param f64 f64 f64) (result f64)))
  (table $regime_tbl 3 (ref null $regime_fn))

  (tag $tag_thermal_runaway (param f64))
  (tag $tag_neg_species (param f64))

  (global $runaway_cuts (mut i32) (i32.const 0))
  (global $species_clamps (mut i32) (i32.const 0))
  (global $regime_calls (mut i32) (i32.const 0))

  ;; Regime 0: Cold-start surface-kinetic controlled rate modifier
  (func $regime_kinetic (type $regime_fn) (param $temp f64) (param $c_co f64) (param $c_o2 f64) (result f64)
    (f64.mul
      (f64.const 0.85)
      (f64.div (local.get $c_co) (f64.add (f64.const 1.0) (f64.mul (f64.const 12.0) (local.get $c_co)))))
  )

  ;; Regime 1: Light-off exothermic transition rate modifier
  (func $regime_lightoff (type $regime_fn) (param $temp f64) (param $c_co f64) (param $c_o2 f64) (result f64)
    (local $t_norm f64)
    (local.set $t_norm (f64.div (f64.sub (local.get $temp) (f64.const 450.0)) (f64.const 200.0)))
    (f64.mul (f64.add (f64.const 1.0) (f64.mul (f64.const 0.35) (local.get $t_norm)))
             (f64.min (local.get $c_co) (f64.mul (f64.const 2.0) (local.get $c_o2))))
  )

  ;; Regime 2: Pore-diffusion / mass-transfer limited regime
  (func $regime_diffusion (type $regime_fn) (param $temp f64) (param $c_co f64) (param $c_o2 f64) (result f64)
    (f64.mul
      (f64.sqrt (f64.div (local.get $temp) (f64.const 650.0)))
      (f64.min (local.get $c_co) (local.get $c_o2)))
  )

  (elem (table $regime_tbl) (i32.const 0) (ref $regime_fn)
    (ref.func $regime_kinetic)
    (ref.func $regime_lightoff)
    (ref.func $regime_diffusion)
  )

  (func (export "cat_rt_reset")
    (global.set $runaway_cuts (i32.const 0))
    (global.set $species_clamps (i32.const 0))
    (global.set $regime_calls (i32.const 0))
  )

  ;; Dispatches via Wasm 3.0 call_ref typed function reference
  (func (export "cat_eval_regime") (param $regime i32) (param $temp f64) (param $c_co f64) (param $c_o2 f64) (result f64)
    (local $fn (ref null $regime_fn))
    (global.set $regime_calls (i32.add (global.get $regime_calls) (i32.const 1)))
    (local.set $fn (table.get $regime_tbl (i32.and (local.get $regime) (i32.const 3))))
    (@metadata.code.branch_hint "\01")
    (if (result f64) (ref.is_null (local.get $fn))
      (then (f64.const 0.0))
      (else
        (call_ref $regime_fn (local.get $temp) (local.get $c_co) (local.get $c_o2) (ref.as_non_null (local.get $fn)))
      )
    )
  )

  ;; Inner guard checking species positivity and hotspot temperature limit (T_max = 1280 K)
  (func $guard_cell_inner (param $temp f64) (param $c_min f64) (result i32)
    (@metadata.code.branch_hint "\00")
    (if (f64.lt (local.get $c_min) (f64.const -1e-6))
      (then (throw $tag_neg_species (local.get $c_min)))
    )
    (@metadata.code.branch_hint "\00")
    (if (f64.gt (local.get $temp) (f64.const 1280.0))
      (then (throw $tag_thermal_runaway (local.get $temp)))
    )
    (i32.const 0)
  )

  ;; Returns 0 = OK, 1 = negative species clamped, 2 = thermal runaway step-cut triggered
  (func (export "cat_guard_step") (param $temp f64) (param $c_min f64) (result i32)
    (local $v f64)
    (block $on_runaway (result f64)
      (block $on_neg (result f64)
        (try_table (catch $tag_neg_species $on_neg) (catch $tag_thermal_runaway $on_runaway)
          (return (call $guard_cell_inner (local.get $temp) (local.get $c_min)))
        )
        (unreachable)
      )
      (local.set $v)
      (global.set $species_clamps (i32.add (global.get $species_clamps) (i32.const 1)))
      (return (i32.const 1))
    )
    (local.set $v)
    (global.set $runaway_cuts (i32.add (global.get $runaway_cuts) (i32.const 1)))
    (i32.const 2)
  )

  (func (export "cat_rt_digest") (result i64)
    (local $h i64)
    (local.set $h (i64.const 14695981039346656037))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $regime_calls))) (i64.const 1099511628211)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $species_clamps))) (i64.const 1099511628211)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $runaway_cuts))) (i64.const 1099511628211)))
    (local.get $h)
  )
)
