(module
  ;; Primary 64-bit linear memory from Zig main module
  (import "main" "memory" (memory $m0 i64 1))

  ;; Dedicated 64-bit secondary linear memory (2 MiB = 32 pages) isolating the
  ;; 16-channel directional Room Impulse Response (RIR) FDL spectral matrix,
  ;; cross-channel scattering IRs, and time-domain RIR archive.
  ;; Layout:
  ;;   [0x000000 .. 0x0C0000): 384 spectral slots (16 ch x 24 partitions x 2048 B)
  ;;                           each slot = re[256 f32] (1024 B) + im[256 f32] (1024 B)
  ;;   [0x0C0000 .. 0x0E0000): 64 scattering/coupling spectral slots (128 KiB)
  ;;   [0x100000 .. 0x160000): 16-channel time-domain RIR archive (16 x 3072 f32)
  (memory $ir_mem i64 32)

  (global $SPEC_BYTES i64 (i64.const 2048))
  (global $HALF_SPEC_BYTES i64 (i64.const 1024))
  (global $RIR_ARCHIVE_BASE i64 (i64.const 0x100000))
  (global $RIR_CH_STRIDE i64 (i64.const 12288)) ;; 3072 * 4 bytes

  ;; Bulk-memory zero-reset of the isolated 64-bit IR matrix memory
  (func (export "ir_mem_reset")
    (memory.fill $ir_mem (i64.const 0) (i32.const 0) (i64.const 0x160000))
  )

  ;; Copy a 256-bin split complex spectrum (re[256], im[256]) from $m0 into $ir_mem[slot]
  (func (export "ir_mem_store_spec") (param $slot i64) (param $src_re i64) (param $src_im i64)
    (local $dst i64)
    (local.set $dst (i64.mul (local.get $slot) (global.get $SPEC_BYTES)))
    (memory.copy $ir_mem $m0 (local.get $dst) (local.get $src_re) (global.get $HALF_SPEC_BYTES))
    (memory.copy $ir_mem $m0
      (i64.add (local.get $dst) (global.get $HALF_SPEC_BYTES))
      (local.get $src_im)
      (global.get $HALF_SPEC_BYTES))
  )

  ;; Copy one channel of time-domain RIR (num_floats * 4 bytes) from $m0 into $ir_mem archive
  (func (export "ir_mem_store_rir") (param $ch i64) (param $src_ptr i64) (param $num_floats i64)
    (local $dst i64)
    (local.set $dst
      (i64.add
        (global.get $RIR_ARCHIVE_BASE)
        (i64.mul (local.get $ch) (global.get $RIR_CH_STRIDE))))
    (memory.copy $ir_mem $m0
      (local.get $dst)
      (local.get $src_ptr)
      (i64.shl (local.get $num_floats) (i64.const 2)))
  )

  ;; Vectorized Relaxed-SIMD Complex Multiply-Accumulate (256 frequency bins):
  ;;   acc_re[k] += fdl_re[k] * ir_re[k] - fdl_im[k] * ir_im[k]
  ;;   acc_im[k] += fdl_re[k] * ir_im[k] + fdl_im[k] * ir_re[k]
  ;; Reads IR spectrum directly from secondary 64-bit memory $ir_mem and FDL/acc from $m0.
  (func (export "ir_mem_cma_spec")
    (param $slot i64)
    (param $fdl_re i64)
    (param $fdl_im i64)
    (param $acc_re i64)
    (param $acc_im i64)
    (local $ir_re_base i64)
    (local $ir_im_base i64)
    (local $off i64)
    (local $xr v128)
    (local $xi v128)
    (local $hr v128)
    (local $hi v128)
    (local $ar v128)
    (local $ai v128)

    (local.set $ir_re_base (i64.mul (local.get $slot) (global.get $SPEC_BYTES)))
    (local.set $ir_im_base (i64.add (local.get $ir_re_base) (global.get $HALF_SPEC_BYTES)))
    (local.set $off (i64.const 0))

    (block $done
      (loop $lp
        (br_if $done (i64.ge_u (local.get $off) (global.get $HALF_SPEC_BYTES)))

        (local.set $xr (v128.load $m0 (i64.add (local.get $fdl_re) (local.get $off))))
        (local.set $xi (v128.load $m0 (i64.add (local.get $fdl_im) (local.get $off))))
        (local.set $hr (v128.load $ir_mem (i64.add (local.get $ir_re_base) (local.get $off))))
        (local.set $hi (v128.load $ir_mem (i64.add (local.get $ir_im_base) (local.get $off))))
        (local.set $ar (v128.load $m0 (i64.add (local.get $acc_re) (local.get $off))))
        (local.set $ai (v128.load $m0 (i64.add (local.get $acc_im) (local.get $off))))

        ;; ar = (ar + xr * hr) - xi * hi
        (local.set $ar
          (f32x4.relaxed_nmadd
            (local.get $xi)
            (local.get $hi)
            (f32x4.relaxed_madd (local.get $xr) (local.get $hr) (local.get $ar))))

        ;; ai = (ai + xr * hi) + xi * hr
        (local.set $ai
          (f32x4.relaxed_madd
            (local.get $xi)
            (local.get $hr)
            (f32x4.relaxed_madd (local.get $xr) (local.get $hi) (local.get $ai))))

        (v128.store $m0 (i64.add (local.get $acc_re) (local.get $off)) (local.get $ar))
        (v128.store $m0 (i64.add (local.get $acc_im) (local.get $off)) (local.get $ai))

        (local.set $off (i64.add (local.get $off) (i64.const 16)))
        (br $lp)
      )
    )
  )

  ;; Vectorized scaled complex multiply-accumulate for cross-channel diffuse scattering:
  ;;   acc_re += gain * (fdl_re * ir_re - fdl_im * ir_im)
  ;;   acc_im += gain * (fdl_re * ir_im + fdl_im * ir_re)
  (func (export "ir_mem_cma_scaled")
    (param $slot i64)
    (param $fdl_re i64)
    (param $fdl_im i64)
    (param $acc_re i64)
    (param $acc_im i64)
    (param $gain f32)
    (local $ir_re_base i64)
    (local $ir_im_base i64)
    (local $off i64)
    (local $vg v128)
    (local $xr v128)
    (local $xi v128)
    (local $hr v128)
    (local $hi v128)
    (local $pr v128)
    (local $pi v128)
    (local $ar v128)
    (local $ai v128)

    (local.set $ir_re_base (i64.mul (local.get $slot) (global.get $SPEC_BYTES)))
    (local.set $ir_im_base (i64.add (local.get $ir_re_base) (global.get $HALF_SPEC_BYTES)))
    (local.set $vg (f32x4.splat (local.get $gain)))
    (local.set $off (i64.const 0))

    (block $done
      (loop $lp
        (br_if $done (i64.ge_u (local.get $off) (global.get $HALF_SPEC_BYTES)))

        (local.set $xr (v128.load $m0 (i64.add (local.get $fdl_re) (local.get $off))))
        (local.set $xi (v128.load $m0 (i64.add (local.get $fdl_im) (local.get $off))))
        (local.set $hr (v128.load $ir_mem (i64.add (local.get $ir_re_base) (local.get $off))))
        (local.set $hi (v128.load $ir_mem (i64.add (local.get $ir_im_base) (local.get $off))))
        (local.set $ar (v128.load $m0 (i64.add (local.get $acc_re) (local.get $off))))
        (local.set $ai (v128.load $m0 (i64.add (local.get $acc_im) (local.get $off))))

        (local.set $pr
          (f32x4.relaxed_nmadd
            (local.get $xi)
            (local.get $hi)
            (f32x4.mul (local.get $xr) (local.get $hr))))
        (local.set $pi
          (f32x4.relaxed_madd
            (local.get $xi)
            (local.get $hr)
            (f32x4.mul (local.get $xr) (local.get $hi))))

        (local.set $ar (f32x4.relaxed_madd (local.get $pr) (local.get $vg) (local.get $ar)))
        (local.set $ai (f32x4.relaxed_madd (local.get $pi) (local.get $vg) (local.get $ai)))

        (v128.store $m0 (i64.add (local.get $acc_re) (local.get $off)) (local.get $ar))
        (v128.store $m0 (i64.add (local.get $acc_im) (local.get $off)) (local.get $ai))

        (local.set $off (i64.add (local.get $off) (i64.const 16)))
        (br $lp)
      )
    )
  )

  ;; Compute total RIR energy in $ir_mem archive for channel `ch` over `num_floats` (multiple of 4)
  (func (export "ir_mem_rir_energy") (param $ch i64) (param $num_floats i64) (result f32)
    (local $base i64)
    (local $end i64)
    (local $off i64)
    (local $acc v128)
    (local $v v128)

    (local.set $base
      (i64.add
        (global.get $RIR_ARCHIVE_BASE)
        (i64.mul (local.get $ch) (global.get $RIR_CH_STRIDE))))
    (local.set $end (i64.shl (local.get $num_floats) (i64.const 2)))
    (local.set $off (i64.const 0))
    (local.set $acc (v128.const f32x4 0.0 0.0 0.0 0.0))

    (block $done
      (loop $lp
        (br_if $done (i64.ge_u (local.get $off) (local.get $end)))
        (local.set $v (v128.load $ir_mem (i64.add (local.get $base) (local.get $off))))
        (local.set $acc (f32x4.relaxed_madd (local.get $v) (local.get $v) (local.get $acc)))
        (local.set $off (i64.add (local.get $off) (i64.const 16)))
        (br $lp)
      )
    )

    (f32.add
      (f32.add (f32x4.extract_lane 0 (local.get $acc)) (f32x4.extract_lane 1 (local.get $acc)))
      (f32.add (f32x4.extract_lane 2 (local.get $acc)) (f32x4.extract_lane 3 (local.get $acc))))
  )
)
