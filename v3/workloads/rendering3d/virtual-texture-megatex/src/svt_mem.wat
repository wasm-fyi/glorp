(module
  (import "env" "memory" (memory $mem0 1))

  ;; Dedicated Wasm 3.0 multi-memory slabs:
  ;;   $phys_cache:  32 pages * 64 KiB = 2 MiB (1 physical 128x128 RGBA8 tile per 64 KiB page)
  ;;   $indirection:  2 pages * 64 KiB = 128 KiB (UDIM mip indirection table + feedback ring)
  (memory $phys_cache 32 32)
  (memory $indirection 2 2)

  ;; Clear indirection slab between benchmark invocations for strict idempotency
  (func (export "svt_mem_reset")
    (memory.fill $indirection (i32.const 0) (i32.const 0) (i32.const 65536))
  )

  ;; Cross-memory bulk upload: copies one 128x128 RGBA8 tile (65536 B) from $mem0 -> $phys_cache
  (func (export "svt_upload_page") (param $slot i32) (param $src_ptr i32)
    (memory.copy $phys_cache $mem0
      (i32.shl (local.get $slot) (i32.const 16))
      (local.get $src_ptr)
      (i32.const 65536)
    )
  )

  ;; Indirection table accessors in $indirection
  (func (export "svt_indir_write") (param $idx i32) (param $val i32)
    (i32.store $indirection (i32.shl (local.get $idx) (i32.const 2)) (local.get $val))
  )

  (func (export "svt_indir_read") (param $idx i32) (result i32)
    (i32.load $indirection (i32.shl (local.get $idx) (i32.const 2)))
  )

  ;; Load one RGBA8 texel at (tx, ty) in physical slot as f32x4 [r, g, b, a]
  (func $load_texel_f32x4 (param $slot i32) (param $tx i32) (param $ty i32) (result v128)
    (local $addr i32)
    (local $px i32)
    ;; addr = (slot << 16) + ((ty * 128 + tx) << 2)
    (local.set $addr
      (i32.add
        (i32.shl (local.get $slot) (i32.const 16))
        (i32.shl (i32.add (i32.shl (local.get $ty) (i32.const 7)) (local.get $tx)) (i32.const 2))
      )
    )
    (local.set $px (i32.load $phys_cache (local.get $addr)))
    ;; Unpack 4 u8 lanes [r, g, b, a] into f32x4
    (f32x4.convert_i32x4_u
      (i32x4.extend_low_i16x8_u
        (i16x8.extend_low_i8x16_u
          (i32x4.splat (local.get $px))
        )
      )
    )
  )

  ;; Bilinear physical tile sampler using Wasm 3.0 f32x4.relaxed_madd
  (func (export "svt_sample_bilinear")
    (param $slot i32) (param $ix i32) (param $iy i32) (param $fx f32) (param $fy f32)
    (result i32)
    (local $ix1 i32)
    (local $iy1 i32)
    (local $c00 v128)
    (local $c10 v128)
    (local $c01 v128)
    (local $c11 v128)
    (local $top v128)
    (local $bot v128)
    (local $res v128)
    (local $fxv v128)
    (local $fyv v128)
    (local $q v128)

    (local.set $ix1 (i32.and (i32.add (local.get $ix) (i32.const 1)) (i32.const 127)))
    (local.set $iy1 (i32.and (i32.add (local.get $iy) (i32.const 1)) (i32.const 127)))

    (local.set $c00 (call $load_texel_f32x4 (local.get $slot) (local.get $ix) (local.get $iy)))
    (local.set $c10 (call $load_texel_f32x4 (local.get $slot) (local.get $ix1) (local.get $iy)))
    (local.set $c01 (call $load_texel_f32x4 (local.get $slot) (local.get $ix) (local.get $iy1)))
    (local.set $c11 (call $load_texel_f32x4 (local.get $slot) (local.get $ix1) (local.get $iy1)))

    (local.set $fxv (f32x4.splat (local.get $fx)))
    (local.set $fyv (f32x4.splat (local.get $fy)))

    ;; top = c00 + (c10 - c00) * fx via f32x4.relaxed_madd
    (local.set $top
      (f32x4.relaxed_madd
        (f32x4.sub (local.get $c10) (local.get $c00))
        (local.get $fxv)
        (local.get $c00)
      )
    )
    ;; bot = c01 + (c11 - c01) * fx via f32x4.relaxed_madd
    (local.set $bot
      (f32x4.relaxed_madd
        (f32x4.sub (local.get $c11) (local.get $c01))
        (local.get $fxv)
        (local.get $c01)
      )
    )
    ;; res = top + (bot - top) * fy
    (local.set $res
      (f32x4.relaxed_madd
        (f32x4.sub (local.get $bot) (local.get $top))
        (local.get $fyv)
        (local.get $top)
      )
    )

    (local.set $q
      (i32x4.trunc_sat_f32x4_u
        (f32x4.add (local.get $res) (f32x4.splat (f32.const 0.5)))
      )
    )
    ;; Pack 4 lanes into RGBA8 i32
    (i32.or
      (i32.or
        (i32.and (i32x4.extract_lane 0 (local.get $q)) (i32.const 255))
        (i32.shl (i32.and (i32x4.extract_lane 1 (local.get $q)) (i32.const 255)) (i32.const 8))
      )
      (i32.or
        (i32.shl (i32.and (i32x4.extract_lane 2 (local.get $q)) (i32.const 255)) (i32.const 16))
        (i32.shl (i32.and (i32x4.extract_lane 3 (local.get $q)) (i32.const 255)) (i32.const 24))
      )
    )
  )
)
