(module
  ;; Secondary linear memory ($field_mem) for the 3D 24x24x24 anisotropic scalar density
  ;; surface field (13,824 f32 values = 55,296 bytes) + surface-cell mask.
  ;; Uses Wasm 3.0 multi-memory, extended-const, and branch-hinting.
  (memory $field_mem 3)

  (global $splat_hits (mut i32) (i32.const 0))
  (global $surface_cells (mut i32) (i32.const 0))

  (func (export "skin_mm_reset") (param $nvoxels i32)
    (memory.fill $field_mem (i32.const 0) (i32.const 0) (i32.shl (local.get $nvoxels) (i32.const 2)))
    (global.set $splat_hits (i32.const 0))
    (global.set $surface_cells (i32.const 0))
  )

  ;; Branch-hinted isolated particle predicate (unlikely: most particles in liquid sheet have >= 6 neighbors)
  (func (export "skin_bh_is_isolated") (param $nbr_cnt i32) (param $min_cnt i32) (result i32)
    (@metadata.code.branch_hint "\00")
    (if (result i32) (i32.lt_s (local.get $nbr_cnt) (local.get $min_cnt))
      (then (i32.const 1))
      (else (i32.const 0))
    )
  )

  ;; Accumulates anisotropic W_poly6 kernel contribution into $field_mem if q2 < 1.0
  ;; Returns 1 if inside ellipsoid support, 0 otherwise (branch-hinted: most AABB voxels hit support)
  (func (export "skin_mm_splat") (param $voxel_idx i32) (param $q2 f32) (param $weight_scale f32) (result i32)
    (local $off i32)
    (local $one_m_q2 f32)
    (local $contrib f32)
    (@metadata.code.branch_hint "\01")
    (if (f32.lt (local.get $q2) (f32.const 1.0))
      (then
        (local.set $off (i32.shl (local.get $voxel_idx) (i32.const 2)))
        (local.set $one_m_q2 (f32.sub (f32.const 1.0) (local.get $q2)))
        (local.set $contrib
          (f32.mul (local.get $weight_scale)
            (f32.mul (local.get $one_m_q2) (f32.mul (local.get $one_m_q2) (local.get $one_m_q2)))))
        (f32.store $field_mem (local.get $off)
          (f32.add (f32.load $field_mem (local.get $off)) (local.get $contrib)))
        (global.set $splat_hits (i32.add (global.get $splat_hits) (i32.const 1)))
        (return (i32.const 1))
      )
    )
    (i32.const 0)
  )

  (func (export "skin_mm_load_voxel") (param $voxel_idx i32) (result f32)
    (f32.load $field_mem (i32.shl (local.get $voxel_idx) (i32.const 2)))
  )

  ;; Classifies a marching-cubes cell from its 8 corner field values against iso threshold
  (func (export "skin_mm_classify_cell") (param $mask i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.and (i32.ne (local.get $mask) (i32.const 0)) (i32.ne (local.get $mask) (i32.const 255)))
      (then
        (global.set $surface_cells (i32.add (global.get $surface_cells) (i32.const 1)))
      )
    )
  )

  (func (export "skin_mm_digest") (param $nvoxels i32) (result i64)
    (local $h i64)
    (local $i i32)
    (local $q i32)
    (local.set $h (i64.const 14695981039346656037))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $nvoxels)))
        (local.set $q
          (i32.trunc_sat_f32_s
            (f32.mul (f32.load $field_mem (i32.shl (local.get $i) (i32.const 2))) (f32.const 2048.0))))
        (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (local.get $q))) (i64.const 1099511628211)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $splat_hits))) (i64.const 1099511628211)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $surface_cells))) (i64.const 1099511628211)))
    (local.get $h)
  )
)
