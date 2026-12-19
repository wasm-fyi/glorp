(module
  (import "main" "memory" (memory $m0 i64 1))

  ;; Dedicated 64-bit secondary linear memory (8 pages = 512 KiB) for tileable 3D Cloud LUTs:
  ;;   0x00000..0x20000 : 32x32x32x4 Shape Perlin-Worley LUT (131,072 bytes)
  ;;   0x20000..0x24000 : 16x16x16x4 Detail Worley LUT (16,384 bytes)
  ;;   0x24000..0x28000 : 64x64 f32 Blue-Noise Jitter LUT (16,384 bytes)
  (memory $cloud_lut i64 8 8)

  (func (export "lut_reset")
    (memory.fill $cloud_lut (i64.const 0) (i32.const 0) (i64.const 0x30000))
  )

  (func (export "lut_upload") (param $dst_off i64) (param $src_ptr i64) (param $len i64)
    (memory.copy $cloud_lut $m0
      (local.get $dst_off)
      (local.get $src_ptr)
      (local.get $len))
  )

  (func (export "lut_read_shape_u32") (param $ix i32) (param $iy i32) (param $iz i32) (result i32)
    (local $idx i64)
    (local.set $idx
      (i64.extend_i32_u
        (i32.shl
          (i32.or
            (i32.and (local.get $ix) (i32.const 31))
            (i32.or
              (i32.shl (i32.and (local.get $iy) (i32.const 31)) (i32.const 5))
              (i32.shl (i32.and (local.get $iz) (i32.const 31)) (i32.const 10))))
          (i32.const 2))))
    (i32.load $cloud_lut (local.get $idx))
  )

  (func (export "lut_read_detail_u32") (param $ix i32) (param $iy i32) (param $iz i32) (result i32)
    (local $idx i64)
    (local.set $idx
      (i64.add
        (i64.const 0x20000)
        (i64.extend_i32_u
          (i32.shl
            (i32.or
              (i32.and (local.get $ix) (i32.const 15))
              (i32.or
                (i32.shl (i32.and (local.get $iy) (i32.const 15)) (i32.const 4))
                (i32.shl (i32.and (local.get $iz) (i32.const 15)) (i32.const 8))))
            (i32.const 2)))))
    (i32.load $cloud_lut (local.get $idx))
  )

  (func (export "lut_read_blue_noise") (param $px i32) (param $py i32) (result f32)
    (local $idx i64)
    (local.set $idx
      (i64.add
        (i64.const 0x24000)
        (i64.extend_i32_u
          (i32.shl
            (i32.or
              (i32.and (local.get $px) (i32.const 63))
              (i32.shl (i32.and (local.get $py) (i32.const 63)) (i32.const 6)))
            (i32.const 2)))))
    (f32.load $cloud_lut (local.get $idx))
  )

  ;; Tail-recursive multi-octave Beer-Powder light integration using Wasm 3.0 f32x4.relaxed_madd
  ;; Computes sum_{k=0..octaves-1} a^k * exp(-b^k * tau) * powder * light_rgb
  (func $beer_powder_octaves_tail
    (param $oct i32)
    (param $tau f32)
    (param $a f32)
    (param $b f32)
    (param $c f32)
    (param $acc v128)
    (result v128)
    (local $atten f32)
    (local $powder f32)
    (local $term f32)
    (if (i32.ge_s (local.get $oct) (i32.const 3))
      (then (return (local.get $acc)))
    )
    ;; Fast rational approximation of exp(-x) = 1 / (1 + x + 0.5*x^2) for deterministic tail loop
    (local.set $atten (f32.mul (local.get $b) (local.get $tau)))
    (local.set $powder
      (f32.div
        (f32.const 1.0)
        (f32.add
          (f32.const 1.0)
          (f32.mul (local.get $atten) (f32.add (f32.const 1.0) (f32.mul (f32.const 0.5) (local.get $atten)))))))
    ;; Powder brightening term: 1 - 0.5 / (1 + 2*tau*c)
    (local.set $term
      (f32.mul
        (local.get $a)
        (f32.mul
          (local.get $powder)
          (f32.sub
            (f32.const 1.25)
            (f32.div (f32.const 0.65) (f32.add (f32.const 1.0) (f32.mul (f32.const 2.0) (f32.mul (local.get $c) (local.get $tau)))))))))
    (return_call $beer_powder_octaves_tail
      (i32.add (local.get $oct) (i32.const 1))
      (local.get $tau)
      (f32.mul (local.get $a) (f32.const 0.52))
      (f32.mul (local.get $b) (f32.const 0.45))
      (f32.mul (local.get $c) (f32.const 0.60))
      (f32x4.relaxed_madd
        (f32x4.splat (local.get $term))
        (v128.const f32x4 1.0 0.96 0.88 0.0)
        (local.get $acc)))
  )

  (func (export "cloud_eval_multiscatter_beer") (param $tau f32) (result f32)
    (local $v v128)
    (local.set $v
      (call $beer_powder_octaves_tail
        (i32.const 0)
        (local.get $tau)
        (f32.const 1.0)
        (f32.const 1.0)
        (f32.const 1.0)
        (v128.const f32x4 0.0 0.0 0.0 0.0)))
    ;; Weighted luminance of multi-scattered sun beam
    (f32.add
      (f32.mul (f32x4.extract_lane 0 (local.get $v)) (f32.const 0.35))
      (f32.add
        (f32.mul (f32x4.extract_lane 1 (local.get $v)) (f32.const 0.45))
        (f32.mul (f32x4.extract_lane 2 (local.get $v)) (f32.const 0.20))))
  )
)
