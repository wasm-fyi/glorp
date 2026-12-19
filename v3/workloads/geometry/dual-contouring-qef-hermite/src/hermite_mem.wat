(module
  ;; Primary 64-bit linear memory from Zig main module
  (import "main" "memory" (memory $m0 i64 1))

  ;; Secondary 64-bit linear memory (32 pages = 2 MiB) isolating dense Hermite
  ;; surface-crossing records (px, py, pz, nx, ny, nz, ndot, pad) = 32 bytes each.
  (memory $hermite_mem i64 32)

  (global $HERMITE_STRIDE i64 (i64.const 32))

  (func (export "hermite_mem_reset")
    (memory.fill $hermite_mem (i64.const 0) (i32.const 0) (i64.const 0x200000))
  )

  ;; Store a Hermite sample record at `slot` inside isolated 64-bit memory $hermite_mem
  (func (export "hermite_store_sample")
    (param $slot i64)
    (param $px f32) (param $py f32) (param $pz f32)
    (param $nx f32) (param $ny f32) (param $nz f32)
    (local $base i64)
    (local $ndot f32)
    (local.set $base (i64.mul (local.get $slot) (global.get $HERMITE_STRIDE)))
    (local.set $ndot
      (f32.add
        (f32.mul (local.get $px) (local.get $nx))
        (f32.add
          (f32.mul (local.get $py) (local.get $ny))
          (f32.mul (local.get $pz) (local.get $nz)))))
    (f32.store $hermite_mem (local.get $base) (local.get $px))
    (f32.store $hermite_mem (i64.add (local.get $base) (i64.const 4)) (local.get $py))
    (f32.store $hermite_mem (i64.add (local.get $base) (i64.const 8)) (local.get $pz))
    (f32.store $hermite_mem (i64.add (local.get $base) (i64.const 12)) (local.get $ndot))
    (f32.store $hermite_mem (i64.add (local.get $base) (i64.const 16)) (local.get $nx))
    (f32.store $hermite_mem (i64.add (local.get $base) (i64.const 20)) (local.get $ny))
    (f32.store $hermite_mem (i64.add (local.get $base) (i64.const 24)) (local.get $nz))
    (f32.store $hermite_mem (i64.add (local.get $base) (i64.const 28)) (f32.const 1.0))
  )

  ;; Accumulate QEF normal equations over [start_slot, start_slot + count) from $hermite_mem
  ;; into out_ptr (13 x f32 in $m0):
  ;;   [0..5]: ata = (xx, xy, xz, yy, yz, zz)
  ;;   [6..8]: atb = (nx*ndot, ny*ndot, nz*ndot)
  ;;   [9]:    btb = sum(ndot^2)
  ;;   [10..12]: mass_sum = (sum px, sum py, sum pz)
  ;; Uses Relaxed-SIMD FMA (f32x4.relaxed_madd) across 4-lane normal & position vectors.
  (func (export "hermite_accum_qef")
    (param $start_slot i64)
    (param $count i64)
    (param $out_ptr i64)
    (local $i i64)
    (local $base i64)
    (local $p_vec v128)
    (local $n_vec v128)
    (local $mass v128)
    (local $atb_btb v128)
    (local $row0 v128)
    (local $row1 v128)
    (local $row2 v128)
    (local $nx_s v128)
    (local $ny_s v128)
    (local $nz_s v128)
    (local $ndot_s v128)

    (local.set $mass (v128.const f32x4 0.0 0.0 0.0 0.0))
    (local.set $atb_btb (v128.const f32x4 0.0 0.0 0.0 0.0))
    (local.set $row0 (v128.const f32x4 0.0 0.0 0.0 0.0))
    (local.set $row1 (v128.const f32x4 0.0 0.0 0.0 0.0))
    (local.set $row2 (v128.const f32x4 0.0 0.0 0.0 0.0))

    (local.set $i (i64.const 0))
    (block $done
      (loop $lp
        (br_if $done (i64.ge_u (local.get $i) (local.get $count)))
        (local.set $base
          (i64.mul (i64.add (local.get $start_slot) (local.get $i)) (global.get $HERMITE_STRIDE)))

        ;; p_vec = [px, py, pz, ndot]
        (local.set $p_vec (v128.load $hermite_mem (local.get $base)))
        ;; n_vec = [nx, ny, nz, 1.0]
        (local.set $n_vec (v128.load $hermite_mem (i64.add (local.get $base) (i64.const 16))))

        ;; mass += p_vec
        (local.set $mass (f32x4.add (local.get $mass) (local.get $p_vec)))

        ;; ndot_s = [ndot, ndot, ndot, ndot]
        (local.set $ndot_s (f32x4.splat (f32x4.extract_lane 3 (local.get $p_vec))))
        ;; atb_btb += [nx*ndot, ny*ndot, nz*ndot, ndot*ndot]
        (local.set $atb_btb
          (f32x4.relaxed_madd
            (i8x16.shuffle 0 1 2 3 4 5 6 7 8 9 10 11 28 29 30 31 (local.get $n_vec) (local.get $p_vec))
            (local.get $ndot_s)
            (local.get $atb_btb)))

        ;; row0 += nx * [nx, ny, nz, 1.0]
        (local.set $nx_s (f32x4.splat (f32x4.extract_lane 0 (local.get $n_vec))))
        (local.set $ny_s (f32x4.splat (f32x4.extract_lane 1 (local.get $n_vec))))
        (local.set $nz_s (f32x4.splat (f32x4.extract_lane 2 (local.get $n_vec))))
        (local.set $row0 (f32x4.relaxed_madd (local.get $nx_s) (local.get $n_vec) (local.get $row0)))
        (local.set $row1 (f32x4.relaxed_madd (local.get $ny_s) (local.get $n_vec) (local.get $row1)))
        (local.set $row2 (f32x4.relaxed_madd (local.get $nz_s) (local.get $n_vec) (local.get $row2)))

        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $lp)
      )
    )

    ;; Store ata[6], atb[3], btb, mass[3] into $m0
    (f32.store $m0 (local.get $out_ptr) (f32x4.extract_lane 0 (local.get $row0)))
    (f32.store $m0 (i64.add (local.get $out_ptr) (i64.const 4)) (f32x4.extract_lane 1 (local.get $row0)))
    (f32.store $m0 (i64.add (local.get $out_ptr) (i64.const 8)) (f32x4.extract_lane 2 (local.get $row0)))
    (f32.store $m0 (i64.add (local.get $out_ptr) (i64.const 12)) (f32x4.extract_lane 1 (local.get $row1)))
    (f32.store $m0 (i64.add (local.get $out_ptr) (i64.const 16)) (f32x4.extract_lane 2 (local.get $row1)))
    (f32.store $m0 (i64.add (local.get $out_ptr) (i64.const 20)) (f32x4.extract_lane 2 (local.get $row2)))

    (v128.store $m0 (i64.add (local.get $out_ptr) (i64.const 24)) (local.get $atb_btb))

    (f32.store $m0 (i64.add (local.get $out_ptr) (i64.const 40)) (f32x4.extract_lane 0 (local.get $mass)))
    (f32.store $m0 (i64.add (local.get $out_ptr) (i64.const 44)) (f32x4.extract_lane 1 (local.get $mass)))
    (f32.store $m0 (i64.add (local.get $out_ptr) (i64.const 48)) (f32x4.extract_lane 2 (local.get $mass)))
  )
)
