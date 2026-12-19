(module
  ;; Wasm 3.0 Memory64 Hashed 8x8x8 TSDF Voxel Volume Slab (16 MB initial, 32 MB max)
  ;; Memory layout in $tsdf64 (64-bit addressing):
  ;;   0x000000 .. 0x03FFFF (256 KB): Open-addressed spatial hash table (16,384 slots x 16 bytes)
  ;;       +0: i64 packed_key (non-zero when occupied)
  ;;       +8: i32 chunk_id
  ;;      +12: i32 occupied (0 or 1)
  ;;   0x040000 .. 0x05FFFF (128 KB): Active chunk coordinate directory (4,096 x 16 bytes)
  ;;       +0: i32 cx, +4: i32 cy, +8: i32 cz, +12: i32 chunk_id
  ;;   0x100000 .. 0xEFFFFF (14 MB): 3,584 voxel chunks x 4,096 bytes (8x8x8 = 512 voxels x 8 bytes)
  ;;       Per voxel (8 bytes):
  ;;         +0: f32 tsdf    (truncated signed distance in [-1.0, +1.0])
  ;;         +4: f32 weight_color (low 16 bits of weight as f32? No: +4 u16 weight, +6 u8 luma, +7 u8 chroma)
  (memory $tsdf64 i64 256 512)

  (global $chunk_count (mut i32) (i32.const 0))

  ;; Pack signed 3D chunk coords (cx, cy, cz) into a unique non-zero i64 key
  (func $pack_coord (param $cx i32) (param $cy i32) (param $cz i32) (result i64)
    (local $ux i64)
    (local $uy i64)
    (local $uz i64)
    (local.set $ux (i64.and (i64.extend_i32_u (i32.add (local.get $cx) (i32.const 0x80000))) (i64.const 0xFFFFF)))
    (local.set $uy (i64.and (i64.extend_i32_u (i32.add (local.get $cy) (i32.const 0x80000))) (i64.const 0xFFFFF)))
    (local.set $uz (i64.and (i64.extend_i32_u (i32.add (local.get $cz) (i32.const 0x80000))) (i64.const 0xFFFFF)))
    (i64.or
      (i64.const 0x4000000000000000)
      (i64.or
        (local.get $ux)
        (i64.or
          (i64.shl (local.get $uy) (i64.const 20))
          (i64.shl (local.get $uz) (i64.const 40)))))
  )

  ;; Fast 64-bit spatial hash mix (SplitMix64 finalizer)
  (func $hash_key (param $k i64) (result i32)
    (local $h i64)
    (local.set $h (i64.mul (i64.xor (local.get $k) (i64.shr_u (local.get $k) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.shr_u (local.get $h) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i32.and (i32.wrap_i64 (i64.xor (local.get $h) (i64.shr_u (local.get $h) (i64.const 31)))) (i32.const 16383))
  )

  ;; Reset entire hash table and chunk count for 100% idempotent benchmark runs
  (func (export "tsdf64_reset")
    (memory.fill $tsdf64 (i64.const 0) (i32.const 0) (i64.const 0x60000))
    (global.set $chunk_count (i32.const 0))
  )

  ;; Initialize a newly allocated 8x8x8 chunk (512 voxels: tsdf=1.0f, weight=0, luma=128, chroma=128)
  (func $init_chunk (param $cid i32)
    (local $base i64)
    (local $i i32)
    (local $off i64)
    (local.set $base
      (i64.add (i64.const 0x100000)
        (i64.shl (i64.extend_i32_u (local.get $cid)) (i64.const 12))))
    (local.set $i (i32.const 0))
    (loop $L
      (local.set $off (i64.add (local.get $base) (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 3))))
      (f32.store $tsdf64 (local.get $off) (f32.const 1.0))
      (i32.store $tsdf64 (i64.add (local.get $off) (i64.const 4)) (i32.const 0x80800000))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $L (i32.lt_u (local.get $i) (i32.const 512)))
    )
  )

  ;; Find chunk_id for (cx, cy, cz), or -1 if unallocated
  (func (export "tsdf64_find_chunk") (param $cx i32) (param $cy i32) (param $cz i32) (result i32)
    (local $key i64)
    (local $slot i32)
    (local $probe i32)
    (local $addr i64)
    (local $occ i32)
    (local.set $key (call $pack_coord (local.get $cx) (local.get $cy) (local.get $cz)))
    (local.set $slot (call $hash_key (local.get $key)))
    (local.set $probe (i32.const 0))
    (block $done
      (loop $L
        (local.set $addr
          (i64.shl (i64.extend_i32_u (i32.and (i32.add (local.get $slot) (local.get $probe)) (i32.const 16383))) (i64.const 4)))
        (local.set $occ (i32.load $tsdf64 (i64.add (local.get $addr) (i64.const 12))))
        (if (i32.eqz (local.get $occ))
          (then (return (i32.const -1))))
        (if (i64.eq (i64.load $tsdf64 (local.get $addr)) (local.get $key))
          (then (return (i32.load $tsdf64 (i64.add (local.get $addr) (i64.const 8))))))
        (local.set $probe (i32.add (local.get $probe) (i32.const 1)))
        (br_if $L (i32.lt_u (local.get $probe) (i32.const 128)))
      )
    )
    (i32.const -1)
  )

  ;; Lookup or allocate an 8x8x8 TSDF chunk in memory64
  (func (export "tsdf64_get_or_alloc_chunk") (param $cx i32) (param $cy i32) (param $cz i32) (result i32)
    (local $key i64)
    (local $slot i32)
    (local $probe i32)
    (local $addr i64)
    (local $occ i32)
    (local $cid i32)
    (local $dir i64)
    (local.set $key (call $pack_coord (local.get $cx) (local.get $cy) (local.get $cz)))
    (local.set $slot (call $hash_key (local.get $key)))
    (local.set $probe (i32.const 0))
    (loop $L
      (local.set $addr
        (i64.shl (i64.extend_i32_u (i32.and (i32.add (local.get $slot) (local.get $probe)) (i32.const 16383))) (i64.const 4)))
      (local.set $occ (i32.load $tsdf64 (i64.add (local.get $addr) (i64.const 12))))
      (if (i32.eqz (local.get $occ))
        (then
          (local.set $cid (global.get $chunk_count))
          (if (i32.ge_u (local.get $cid) (i32.const 3500))
            (then (return (i32.const -1))))
          (global.set $chunk_count (i32.add (local.get $cid) (i32.const 1)))
          (i64.store $tsdf64 (local.get $addr) (local.get $key))
          (i32.store $tsdf64 (i64.add (local.get $addr) (i64.const 8)) (local.get $cid))
          (i32.store $tsdf64 (i64.add (local.get $addr) (i64.const 12)) (i32.const 1))
          ;; Record chunk coordinates in linear directory at 0x040000
          (local.set $dir (i64.add (i64.const 0x040000) (i64.shl (i64.extend_i32_u (local.get $cid)) (i64.const 4))))
          (i32.store $tsdf64 (local.get $dir) (local.get $cx))
          (i32.store $tsdf64 (i64.add (local.get $dir) (i64.const 4)) (local.get $cy))
          (i32.store $tsdf64 (i64.add (local.get $dir) (i64.const 8)) (local.get $cz))
          (i32.store $tsdf64 (i64.add (local.get $dir) (i64.const 12)) (local.get $cid))
          (call $init_chunk (local.get $cid))
          (return (local.get $cid))
        ))
      (if (i64.eq (i64.load $tsdf64 (local.get $addr)) (local.get $key))
        (then (return (i32.load $tsdf64 (i64.add (local.get $addr) (i64.const 8))))))
      (local.set $probe (i32.add (local.get $probe) (i32.const 1)))
      (br_if $L (i32.lt_u (local.get $probe) (i32.const 128)))
    )
    (i32.const -1)
  )

  (func (export "tsdf64_chunk_count") (result i32)
    (global.get $chunk_count)
  )

  (func (export "tsdf64_chunk_coord") (param $cid i32) (param $axis i32) (result i32)
    (i32.load $tsdf64
      (i64.add
        (i64.add (i64.const 0x040000) (i64.shl (i64.extend_i32_u (local.get $cid)) (i64.const 4)))
        (i64.shl (i64.extend_i32_u (local.get $axis)) (i64.const 2))))
  )

  (func $voxel_addr (param $cid i32) (param $local_idx i32) (result i64)
    (i64.add
      (i64.add (i64.const 0x100000) (i64.shl (i64.extend_i32_u (local.get $cid)) (i64.const 12)))
      (i64.shl (i64.extend_i32_u (local.get $local_idx)) (i64.const 3)))
  )

  (func (export "tsdf64_read_tsdf") (param $cid i32) (param $local_idx i32) (result f32)
    (f32.load $tsdf64 (call $voxel_addr (local.get $cid) (local.get $local_idx)))
  )

  (func (export "tsdf64_read_weight") (param $cid i32) (param $local_idx i32) (result i32)
    (i32.load16_u $tsdf64 (i64.add (call $voxel_addr (local.get $cid) (local.get $local_idx)) (i64.const 4)))
  )

  (func (export "tsdf64_read_luma") (param $cid i32) (param $local_idx i32) (result i32)
    (i32.load8_u $tsdf64 (i64.add (call $voxel_addr (local.get $cid) (local.get $local_idx)) (i64.const 6)))
  )

  ;; Fuse 4 consecutive voxels in memory64 using Relaxed SIMD f32x4.relaxed_madd!
  ;; Each lane k in 0..3 updates voxel (base_idx + k) if obs_w[k] > 0.
  (func (export "tsdf64_fuse_quad")
    (param $cid i32) (param $base_idx i32)
    (param $sdf0 f32) (param $sdf1 f32) (param $sdf2 f32) (param $sdf3 f32)
    (param $w0 f32) (param $w1 f32) (param $w2 f32) (param $w3 f32)
    (param $luma0 i32) (param $luma1 i32) (param $luma2 i32) (param $luma3 i32)
    (local $a0 i64) (local $a1 i64) (local $a2 i64) (local $a3 i64)
    (local $old_tsdf v128)
    (local $old_w v128)
    (local $obs_sdf v128)
    (local $obs_w v128)
    (local $w_sum v128)
    (local $new_tsdf v128)
    (local $new_w v128)
    (local $nw0 i32) (local $nw1 i32) (local $nw2 i32) (local $nw3 i32)

    (local.set $a0 (call $voxel_addr (local.get $cid) (local.get $base_idx)))
    (local.set $a1 (i64.add (local.get $a0) (i64.const 8)))
    (local.set $a2 (i64.add (local.get $a0) (i64.const 16)))
    (local.set $a3 (i64.add (local.get $a0) (i64.const 24)))

    (local.set $old_tsdf
      (f32x4.replace_lane 3
        (f32x4.replace_lane 2
          (f32x4.replace_lane 1
            (f32x4.splat (f32.load $tsdf64 (local.get $a0)))
            (f32.load $tsdf64 (local.get $a1)))
          (f32.load $tsdf64 (local.get $a2)))
        (f32.load $tsdf64 (local.get $a3))))

    (local.set $old_w
      (f32x4.replace_lane 3
        (f32x4.replace_lane 2
          (f32x4.replace_lane 1
            (f32x4.splat (f32.convert_i32_u (i32.load16_u $tsdf64 (i64.add (local.get $a0) (i64.const 4)))))
            (f32.convert_i32_u (i32.load16_u $tsdf64 (i64.add (local.get $a1) (i64.const 4)))))
          (f32.convert_i32_u (i32.load16_u $tsdf64 (i64.add (local.get $a2) (i64.const 4)))))
        (f32.convert_i32_u (i32.load16_u $tsdf64 (i64.add (local.get $a3) (i64.const 4))))))

    (local.set $obs_sdf
      (f32x4.replace_lane 3
        (f32x4.replace_lane 2
          (f32x4.replace_lane 1
            (f32x4.splat (local.get $sdf0))
            (local.get $sdf1))
          (local.get $sdf2))
        (local.get $sdf3)))

    (local.set $obs_w
      (f32x4.replace_lane 3
        (f32x4.replace_lane 2
          (f32x4.replace_lane 1
            (f32x4.splat (local.get $w0))
            (local.get $w1))
          (local.get $w2))
        (local.get $w3)))

    ;; w_sum = old_w + obs_w + eps
    (local.set $w_sum (f32x4.add (f32x4.add (local.get $old_w) (local.get $obs_w)) (f32x4.splat (f32.const 1e-6))))
    ;; new_tsdf = (old_w * old_tsdf + obs_w * obs_sdf) / w_sum using Relaxed SIMD FMA
    (local.set $new_tsdf
      (f32x4.div
        (f32x4.relaxed_madd
          (local.get $obs_w) (local.get $obs_sdf)
          (f32x4.mul (local.get $old_w) (local.get $old_tsdf)))
        (local.get $w_sum)))
    ;; Cap running weight at 256.0
    (local.set $new_w
      (f32x4.min (f32x4.add (local.get $old_w) (local.get $obs_w)) (f32x4.splat (f32.const 256.0))))

    (if (f32.gt (local.get $w0) (f32.const 0.0))
      (then
        (f32.store $tsdf64 (local.get $a0) (f32x4.extract_lane 0 (local.get $new_tsdf)))
        (local.set $nw0 (i32.trunc_sat_f32_u (f32.add (f32x4.extract_lane 0 (local.get $new_w)) (f32.const 0.5))))
        (i32.store16 $tsdf64 (i64.add (local.get $a0) (i64.const 4)) (local.get $nw0))
        (i32.store8 $tsdf64 (i64.add (local.get $a0) (i64.const 6)) (local.get $luma0))))

    (if (f32.gt (local.get $w1) (f32.const 0.0))
      (then
        (f32.store $tsdf64 (local.get $a1) (f32x4.extract_lane 1 (local.get $new_tsdf)))
        (local.set $nw1 (i32.trunc_sat_f32_u (f32.add (f32x4.extract_lane 1 (local.get $new_w)) (f32.const 0.5))))
        (i32.store16 $tsdf64 (i64.add (local.get $a1) (i64.const 4)) (local.get $nw1))
        (i32.store8 $tsdf64 (i64.add (local.get $a1) (i64.const 6)) (local.get $luma1))))

    (if (f32.gt (local.get $w2) (f32.const 0.0))
      (then
        (f32.store $tsdf64 (local.get $a2) (f32x4.extract_lane 2 (local.get $new_tsdf)))
        (local.set $nw2 (i32.trunc_sat_f32_u (f32.add (f32x4.extract_lane 2 (local.get $new_w)) (f32.const 0.5))))
        (i32.store16 $tsdf64 (i64.add (local.get $a2) (i64.const 4)) (local.get $nw2))
        (i32.store8 $tsdf64 (i64.add (local.get $a2) (i64.const 6)) (local.get $luma2))))

    (if (f32.gt (local.get $w3) (f32.const 0.0))
      (then
        (f32.store $tsdf64 (local.get $a3) (f32x4.extract_lane 3 (local.get $new_tsdf)))
        (local.set $nw3 (i32.trunc_sat_f32_u (f32.add (f32x4.extract_lane 3 (local.get $new_w)) (f32.const 0.5))))
        (i32.store16 $tsdf64 (i64.add (local.get $a3) (i64.const 4)) (local.get $nw3))
        (i32.store8 $tsdf64 (i64.add (local.get $a3) (i64.const 6)) (local.get $luma3))))
  )
)
