(module
  ;; Memory 0: primary Zig wasm64 linear memory
  (import "main" "memory" (memory $m0 i64 1))

  ;; Auxiliary Memory 1 ($sdf_mem): 2 MiB (32 pages) 64-bit SDF volume bank
  ;;   Slot 0 [0x000000 .. 0x080000): Grid 0 (up to 40x40x40 f32 SDF = 256000 B)
  ;;   Slot 1 [0x080000 .. 0x100000): Grid 1 (up to 40x40x40 f32 SDF = 256000 B)
  ;;   Metadata [0x100000 .. 0x100100): Grid parameters & contact telemetry counters
  (memory $sdf_mem i64 32)

  (global $SLOT_STRIDE i64 (i64.const 0x80000))
  (global $META_BASE i64 (i64.const 0x100000))

  (func (export "sdf_bank_reset")
    (memory.fill $sdf_mem (i64.const 0) (i32.const 0) (i64.const 0x100100))
  )

  ;; Upload a prebaked 3D float32 SDF grid slice/volume from Memory 0 into $sdf_mem[slot]
  (func (export "sdf_bank_upload")
    (param $slot i32)
    (param $src_ptr i64)
    (param $byte_len i64)
    (local $dst i64)
    (local.set $dst (i64.mul (i64.extend_i32_u (local.get $slot)) (global.get $SLOT_STRIDE)))
    (if (i64.le_u (local.get $byte_len) (global.get $SLOT_STRIDE))
      (then
        (memory.copy $sdf_mem $m0 (local.get $dst) (local.get $src_ptr) (local.get $byte_len))
      )
    )
  )

  ;; Read single scalar SDF voxel from $sdf_mem
  (func $load_voxel (param $base i64) (param $nx i32) (param $nxy i32) (param $ix i32) (param $iy i32) (param $iz i32) (result f32)
    (local $idx i64)
    (local.set $idx
      (i64.extend_i32_u
        (i32.add
          (i32.mul (local.get $iz) (local.get $nxy))
          (i32.add (i32.mul (local.get $iy) (local.get $nx)) (local.get $ix)))))
    (f32.load $sdf_mem (i64.add (local.get $base) (i64.shl (local.get $idx) (i64.const 2))))
  )

  ;; Trilinear interpolation + central-difference gradient in $sdf_mem at continuous grid coords (gx, gy, gz)
  ;; Writes (dist, grad_x, grad_y, grad_z) as 4 f32 values to out_ptr in Memory 0.
  ;; Returns 1 if inside SDF bounds and penetrating (dist < margin), else 0.
  (func (export "sdf_sample_trilinear")
    (param $slot i32)
    (param $nx i32)
    (param $ny i32)
    (param $nz i32)
    (param $gx f32)
    (param $gy f32)
    (param $gz f32)
    (param $margin f32)
    (param $out_ptr i64)
    (result i32)
    (local $base i64)
    (local $nxy i32)
    (local $max_x f32)
    (local $max_y f32)
    (local $max_z f32)
    (local $cx f32)
    (local $cy f32)
    (local $cz f32)
    (local $ix i32)
    (local $iy i32)
    (local $iz i32)
    (local $fx f32)
    (local $fy f32)
    (local $fz f32)
    (local $c000 f32) (local $c100 f32) (local $c010 f32) (local $c110 f32)
    (local $c001 f32) (local $c101 f32) (local $c011 f32) (local $c111 f32)
    (local $c00 f32) (local $c10 f32) (local $c01 f32) (local $c11 f32)
    (local $c0 f32) (local $c1 f32)
    (local $dist f32)
    (local $dx f32) (local $dy f32) (local $dz f32)
    (local $ix1 i32) (local $iy1 i32) (local $iz1 i32)

    ;; Bounds check against [0, nx-1.001]
    (local.set $max_x (f32.sub (f32.convert_i32_s (local.get $nx)) (f32.const 1.001)))
    (local.set $max_y (f32.sub (f32.convert_i32_s (local.get $ny)) (f32.const 1.001)))
    (local.set $max_z (f32.sub (f32.convert_i32_s (local.get $nz)) (f32.const 1.001)))

    (if (i32.or
          (i32.or (f32.lt (local.get $gx) (f32.const 0.0)) (f32.gt (local.get $gx) (local.get $max_x)))
          (i32.or
            (i32.or (f32.lt (local.get $gy) (f32.const 0.0)) (f32.gt (local.get $gy) (local.get $max_y)))
            (i32.or (f32.lt (local.get $gz) (f32.const 0.0)) (f32.gt (local.get $gz) (local.get $max_z)))))
      (then (return (i32.const 0)))
    )

    (local.set $base (i64.mul (i64.extend_i32_u (local.get $slot)) (global.get $SLOT_STRIDE)))
    (local.set $nxy (i32.mul (local.get $nx) (local.get $ny)))

    (local.set $cx (f32.floor (local.get $gx)))
    (local.set $cy (f32.floor (local.get $gy)))
    (local.set $cz (f32.floor (local.get $gz)))
    (local.set $ix (i32.trunc_sat_f32_s (local.get $cx)))
    (local.set $iy (i32.trunc_sat_f32_s (local.get $cy)))
    (local.set $iz (i32.trunc_sat_f32_s (local.get $cz)))
    (local.set $ix1 (i32.add (local.get $ix) (i32.const 1)))
    (local.set $iy1 (i32.add (local.get $iy) (i32.const 1)))
    (local.set $iz1 (i32.add (local.get $iz) (i32.const 1)))

    (local.set $fx (f32.sub (local.get $gx) (local.get $cx)))
    (local.set $fy (f32.sub (local.get $gy) (local.get $cy)))
    (local.set $fz (f32.sub (local.get $gz) (local.get $cz)))

    (local.set $c000 (call $load_voxel (local.get $base) (local.get $nx) (local.get $nxy) (local.get $ix)  (local.get $iy)  (local.get $iz)))
    (local.set $c100 (call $load_voxel (local.get $base) (local.get $nx) (local.get $nxy) (local.get $ix1) (local.get $iy)  (local.get $iz)))
    (local.set $c010 (call $load_voxel (local.get $base) (local.get $nx) (local.get $nxy) (local.get $ix)  (local.get $iy1) (local.get $iz)))
    (local.set $c110 (call $load_voxel (local.get $base) (local.get $nx) (local.get $nxy) (local.get $ix1) (local.get $iy1) (local.get $iz)))
    (local.set $c001 (call $load_voxel (local.get $base) (local.get $nx) (local.get $nxy) (local.get $ix)  (local.get $iy)  (local.get $iz1)))
    (local.set $c101 (call $load_voxel (local.get $base) (local.get $nx) (local.get $nxy) (local.get $ix1) (local.get $iy)  (local.get $iz1)))
    (local.set $c011 (call $load_voxel (local.get $base) (local.get $nx) (local.get $nxy) (local.get $ix)  (local.get $iy1) (local.get $iz1)))
    (local.set $c111 (call $load_voxel (local.get $base) (local.get $nx) (local.get $nxy) (local.get $ix1) (local.get $iy1) (local.get $iz1)))

    ;; Trilinear interpolation
    (local.set $c00 (f32.add (local.get $c000) (f32.mul (local.get $fx) (f32.sub (local.get $c100) (local.get $c000)))))
    (local.set $c10 (f32.add (local.get $c010) (f32.mul (local.get $fx) (f32.sub (local.get $c110) (local.get $c010)))))
    (local.set $c01 (f32.add (local.get $c001) (f32.mul (local.get $fx) (f32.sub (local.get $c101) (local.get $c001)))))
    (local.set $c11 (f32.add (local.get $c011) (f32.mul (local.get $fx) (f32.sub (local.get $c111) (local.get $c011)))))

    (local.set $c0 (f32.add (local.get $c00) (f32.mul (local.get $fy) (f32.sub (local.get $c10) (local.get $c00)))))
    (local.set $c1 (f32.add (local.get $c01) (f32.mul (local.get $fy) (f32.sub (local.get $c11) (local.get $c01)))))
    (local.set $dist (f32.add (local.get $c0) (f32.mul (local.get $fz) (f32.sub (local.get $c1) (local.get $c0)))))

    (if (f32.ge (local.get $dist) (local.get $margin))
      (then (return (i32.const 0)))
    )

    ;; Analytical trilinear gradient (d/dx, d/dy, d/dz in voxel units)
    (local.set $dx
      (f32.add
        (f32.mul (f32.sub (f32.const 1.0) (local.get $fz))
          (f32.add
            (f32.mul (f32.sub (f32.const 1.0) (local.get $fy)) (f32.sub (local.get $c100) (local.get $c000)))
            (f32.mul (local.get $fy) (f32.sub (local.get $c110) (local.get $c010)))))
        (f32.mul (local.get $fz)
          (f32.add
            (f32.mul (f32.sub (f32.const 1.0) (local.get $fy)) (f32.sub (local.get $c101) (local.get $c001)))
            (f32.mul (local.get $fy) (f32.sub (local.get $c111) (local.get $c011)))))))
    (local.set $dy
      (f32.add
        (f32.mul (f32.sub (f32.const 1.0) (local.get $fz)) (f32.sub (local.get $c10) (local.get $c00)))
        (f32.mul (local.get $fz) (f32.sub (local.get $c11) (local.get $c01)))))
    (local.set $dz (f32.sub (local.get $c1) (local.get $c0)))

    (f32.store $m0 (local.get $out_ptr) (local.get $dist))
    (f32.store $m0 (i64.add (local.get $out_ptr) (i64.const 4)) (local.get $dx))
    (f32.store $m0 (i64.add (local.get $out_ptr) (i64.const 8)) (local.get $dy))
    (f32.store $m0 (i64.add (local.get $out_ptr) (i64.const 12)) (local.get $dz))

    ;; Increment contact query hit counter in auxiliary memory metadata
    (i64.store $sdf_mem (global.get $META_BASE)
      (i64.add (i64.load $sdf_mem (global.get $META_BASE)) (i64.const 1)))
    (i32.const 1)
  )

  ;; Relaxed-SIMD 4-lane batch SDF distance filter & penetration clamp:
  ;; Computes penetration = max(0, margin - dist) across 4 sample points simultaneously
  ;; using Wasm 3.0 f32x4.relaxed_laneselect + i32x4.relaxed_laneselect.
  (func (export "sdf_relaxed_filter_pen4")
    (param $dists_ptr i64)
    (param $margin f32)
    (param $out_pen_ptr i64)
    (result i32)
    (local $vd v128)
    (local $vm v128)
    (local $vzero v128)
    (local $diff v128)
    (local $mask v128)
    (local $pen v128)

    (local.set $vd (v128.load $m0 (local.get $dists_ptr)))
    (local.set $vm (f32x4.splat (local.get $margin)))
    (local.set $vzero (f32x4.splat (f32.const 0.0)))
    (local.set $diff (f32x4.sub (local.get $vm) (local.get $vd)))
    (local.set $mask (f32x4.gt (local.get $diff) (local.get $vzero)))
    (local.set $pen (i32x4.relaxed_laneselect (local.get $diff) (local.get $vzero) (local.get $mask)))
    (v128.store $m0 (local.get $out_pen_ptr) (local.get $pen))

    ;; Return bitmask of lanes with active contact
    (i32x4.bitmask (local.get $mask))
  )

  (func (export "sdf_bank_query_count") (result i64)
    (i64.load $sdf_mem (global.get $META_BASE))
  )
)
