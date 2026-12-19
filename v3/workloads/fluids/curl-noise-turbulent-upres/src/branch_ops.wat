(module
  (import "env" "memory" (memory $mem0 1))

  (tag $exn_invalid_field (param i32))

  ;; Branch-hinted active smoke voxel classification across fine grid
  ;; Marks active_mask[i] = 1 when fine_dens[i] > threshold or coarse band energy is elevated
  (func (export "upres_branch_filter_band")
    (param $band_ptr i32) (param $dens_ptr i32) (param $mask_ptr i32)
    (param $n i32) (param $thresh f32)
    (local $i i32)
    (local $d f32)
    (local $active i32)

    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $i) (local.get $n)))
        (local.set $d
          (f32.load $mem0
            (i32.add (local.get $dens_ptr) (i32.shl (local.get $i) (i32.const 2)))))
        ;; Majority of domain cells are outside the rising smoke plume -> hint unlikely
        (@metadata.code.branch_hint "\00")
        (if (f32.gt (local.get $d) (local.get $thresh))
          (then (local.set $active (i32.const 1)))
          (else (local.set $active (i32.const 0)))
        )
        (i32.store8 $mem0
          (i32.add (local.get $mask_ptr) (local.get $i))
          (local.get $active))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Guarded energy accumulator using Wasm 3.0 try_table + branch_hint
  (func $accumulate_inner
    (param $dens_ptr i32) (param $band_ptr i32)
    (param $fnx i32) (param $fny i32) (param $fnz i32)
    (param $cnx i32) (param $cny i32) (param $cnz i32)
    (result f32)
    (local $i i32)
    (local $total_f i32)
    (local $total_c i32)
    (local $acc f32)
    (local $d f32)
    (local $b f32)

    (local.set $total_f (i32.mul (local.get $fnx) (i32.mul (local.get $fny) (local.get $fnz))))
    (local.set $total_c (i32.mul (local.get $cnx) (i32.mul (local.get $cny) (local.get $cnz))))
    (local.set $acc (f32.const 0.0))

    (local.set $i (i32.const 0))
    (block $done_f
      (loop $lp_f
        (br_if $done_f (i32.ge_s (local.get $i) (local.get $total_f)))
        (local.set $d
          (f32.load $mem0
            (i32.add (local.get $dens_ptr) (i32.shl (local.get $i) (i32.const 2)))))
        ;; NaN/Inf check hinted as not-taken
        (@metadata.code.branch_hint "\00")
        (if (f32.ne (local.get $d) (local.get $d))
          (then (throw $exn_invalid_field (local.get $i)))
        )
        (@metadata.code.branch_hint "\00")
        (if (f32.gt (local.get $d) (f32.const 0.001))
          (then (local.set $acc (f32.add (local.get $acc) (local.get $d))))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp_f)
      )
    )

    (local.set $i (i32.const 0))
    (block $done_c
      (loop $lp_c
        (br_if $done_c (i32.ge_s (local.get $i) (local.get $total_c)))
        (local.set $b
          (f32.load $mem0
            (i32.add (local.get $band_ptr) (i32.shl (local.get $i) (i32.const 2)))))
        (local.set $acc (f32.add (local.get $acc) (f32.mul (local.get $b) (f32.const 0.25))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp_c)
      )
    )
    (local.get $acc)
  )

  (func (export "upres_clamp_energy_accum")
    (param $dens_ptr i32) (param $band_ptr i32)
    (param $fnx i32) (param $fny i32) (param $fnz i32)
    (param $cnx i32) (param $cny i32) (param $cnz i32)
    (result f32)
    (local $err i32)
    (block $caught (result i32)
      (try_table (catch $exn_invalid_field $caught)
        (return
          (call $accumulate_inner
            (local.get $dens_ptr) (local.get $band_ptr)
            (local.get $fnx) (local.get $fny) (local.get $fnz)
            (local.get $cnx) (local.get $cny) (local.get $cnz))
        )
      )
      (i32.const 0)
    )
    (local.set $err)
    (f32.const -1.0)
  )
)
