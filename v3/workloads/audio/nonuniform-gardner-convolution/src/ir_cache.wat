(module
  ;; Primary 64-bit linear memory from Zig main module
  (import "main" "memory" (memory $m0 i64 1))

  ;; Dedicated 64-bit secondary linear memory (2 MiB = 32 pages) isolating the
  ;; Gardner multi-size partitioned Cathedral IR frequency-domain cache and raw stereo IR.
  (memory $ir_cache i64 32)

  ;; Wasm 3.0 extended-const global layout expressions for all 5 Gardner FFT partition tiers:
  ;;   Tier 0: N=128,  3 partitions x 2 channels x (128 * 8 B) =   6,144 B
  ;;   Tier 1: N=256,  2 partitions x 2 channels x (256 * 8 B) =   8,192 B
  ;;   Tier 2: N=512,  2 partitions x 2 channels x (512 * 8 B) =  16,384 B
  ;;   Tier 3: N=1024, 2 partitions x 2 channels x (1024 * 8 B)=  32,768 B
  ;;   Tier 4: N=2048, 30 partitions x 2 ch      x (2048 * 8 B)= 983,040 B
  ;;   Raw IR: 32768 samples x 2 channels x 4 B                = 262,144 B
  (global $TIER0_BASE i64 (i64.const 0))
  (global $TIER1_BASE i64 (i64.mul (i64.const 6) (i64.mul (i64.const 128) (i64.const 8))))
  (global $TIER2_BASE i64
    (i64.add
      (i64.mul (i64.const 6) (i64.mul (i64.const 128) (i64.const 8)))
      (i64.mul (i64.const 4) (i64.mul (i64.const 256) (i64.const 8)))))
  (global $TIER3_BASE i64
    (i64.add
      (i64.const 14336)
      (i64.mul (i64.const 4) (i64.mul (i64.const 512) (i64.const 8)))))
  (global $TIER4_BASE i64
    (i64.add
      (i64.const 30720)
      (i64.mul (i64.const 4) (i64.mul (i64.const 1024) (i64.const 8)))))
  (global $RAW_IR_BASE i64
    (i64.add
      (i64.const 63488)
      (i64.mul (i64.const 60) (i64.mul (i64.const 2048) (i64.const 8)))))
  (global $TOTAL_CACHE_BYTES i64
    (i64.add
      (i64.const 1046528)
      (i64.mul (i64.const 32768) (i64.const 8))))

  ;; Compute base byte offset in $ir_cache for (tier, ch, part, fft_n)
  (func $tier_slot_addr (param $tier i32) (param $ch i64) (param $part i64) (param $fft_n i64) (result i64)
    (local $base i64)
    (local $slot_idx i64)
    (local $slot_bytes i64)

    (if (i32.eq (local.get $tier) (i32.const 0))
      (then (local.set $base (global.get $TIER0_BASE)))
      (else
        (if (i32.eq (local.get $tier) (i32.const 1))
          (then (local.set $base (global.get $TIER1_BASE)))
          (else
            (if (i32.eq (local.get $tier) (i32.const 2))
              (then (local.set $base (global.get $TIER2_BASE)))
              (else
                (if (i32.eq (local.get $tier) (i32.const 3))
                  (then (local.set $base (global.get $TIER3_BASE)))
                  (else (local.set $base (global.get $TIER4_BASE)))
                )
              )
            )
          )
        )
      )
    )

    ;; slot_idx = part * 2 + ch; slot_bytes = fft_n * 8 (re[fft_n] + im[fft_n])
    (local.set $slot_idx (i64.add (i64.shl (local.get $part) (i64.const 1)) (local.get $ch)))
    (local.set $slot_bytes (i64.shl (local.get $fft_n) (i64.const 3)))
    (i64.add (local.get $base) (i64.mul (local.get $slot_idx) (local.get $slot_bytes)))
  )

  ;; Bulk-memory zero-reset of the entire 64-bit Gardner IR cache
  (func (export "ir_cache_reset")
    (memory.fill $ir_cache (i64.const 0) (i32.const 0) (global.get $TOTAL_CACHE_BYTES))
  )

  ;; Upload a split complex partition spectrum (re[fft_n], im[fft_n]) from $m0 into $ir_cache
  (func (export "ir_cache_store_part")
    (param $tier i32)
    (param $ch i64)
    (param $part i64)
    (param $fft_n i64)
    (param $src_re i64)
    (param $src_im i64)
    (local $dst i64)
    (local $half_bytes i64)

    (local.set $dst (call $tier_slot_addr (local.get $tier) (local.get $ch) (local.get $part) (local.get $fft_n)))
    (local.set $half_bytes (i64.shl (local.get $fft_n) (i64.const 2)))
    (memory.copy $ir_cache $m0 (local.get $dst) (local.get $src_re) (local.get $half_bytes))
    (memory.copy $ir_cache $m0
      (i64.add (local.get $dst) (local.get $half_bytes))
      (local.get $src_im)
      (local.get $half_bytes))
  )

  ;; Archive one channel of raw time-domain Cathedral IR (32768 f32 = 128 KiB) into $ir_cache
  (func (export "ir_cache_store_raw") (param $ch i64) (param $src_ptr i64) (param $num_floats i64)
    (local $dst i64)
    (local $bytes i64)
    (local.set $bytes (i64.shl (local.get $num_floats) (i64.const 2)))
    (local.set $dst
      (i64.add
        (global.get $RAW_IR_BASE)
        (i64.mul (local.get $ch) (i64.const 131072))))
    (memory.copy $ir_cache $m0 (local.get $dst) (local.get $src_ptr) (local.get $bytes))
  )

  ;; Fetch one raw time-domain IR tap from $ir_cache (for impulse-response verification)
  (func (export "ir_cache_load_raw_sample") (param $ch i64) (param $idx i64) (result f32)
    (f32.load $ir_cache
      (i64.add
        (i64.add (global.get $RAW_IR_BASE) (i64.mul (local.get $ch) (i64.const 131072)))
        (i64.shl (local.get $idx) (i64.const 2))))
  )

  ;; Vectorized SIMD Complex Multiply-Accumulate over `fft_n` bins (multiple of 4):
  ;;   acc_re[k] += fdl_re[k] * ir_re[k] - fdl_im[k] * ir_im[k]
  ;;   acc_im[k] += fdl_re[k] * ir_im[k] + fdl_im[k] * ir_re[k]
  ;; Reads IR spectrum directly from 64-bit secondary memory `$ir_cache` and FDL/acc from `$m0`.
  (func (export "ir_cache_cma")
    (param $tier i32)
    (param $ch i64)
    (param $part i64)
    (param $fft_n i64)
    (param $fdl_re i64)
    (param $fdl_im i64)
    (param $acc_re i64)
    (param $acc_im i64)
    (local $ir_re_base i64)
    (local $ir_im_base i64)
    (local $half_bytes i64)
    (local $off i64)
    (local $xr v128)
    (local $xi v128)
    (local $hr v128)
    (local $hi v128)
    (local $ar v128)
    (local $ai v128)

    (local.set $ir_re_base (call $tier_slot_addr (local.get $tier) (local.get $ch) (local.get $part) (local.get $fft_n)))
    (local.set $half_bytes (i64.shl (local.get $fft_n) (i64.const 2)))
    (local.set $ir_im_base (i64.add (local.get $ir_re_base) (local.get $half_bytes)))
    (local.set $off (i64.const 0))

    (block $done
      (loop $lp
        (br_if $done (i64.ge_u (local.get $off) (local.get $half_bytes)))

        (local.set $xr (v128.load $m0 (i64.add (local.get $fdl_re) (local.get $off))))
        (local.set $xi (v128.load $m0 (i64.add (local.get $fdl_im) (local.get $off))))
        (local.set $hr (v128.load $ir_cache (i64.add (local.get $ir_re_base) (local.get $off))))
        (local.set $hi (v128.load $ir_cache (i64.add (local.get $ir_im_base) (local.get $off))))
        (local.set $ar (v128.load $m0 (i64.add (local.get $acc_re) (local.get $off))))
        (local.set $ai (v128.load $m0 (i64.add (local.get $acc_im) (local.get $off))))

        (local.set $ar
          (f32x4.add
            (local.get $ar)
            (f32x4.sub
              (f32x4.mul (local.get $xr) (local.get $hr))
              (f32x4.mul (local.get $xi) (local.get $hi)))))
        (local.set $ai
          (f32x4.add
            (local.get $ai)
            (f32x4.add
              (f32x4.mul (local.get $xr) (local.get $hi))
              (f32x4.mul (local.get $xi) (local.get $hr)))))

        (v128.store $m0 (i64.add (local.get $acc_re) (local.get $off)) (local.get $ar))
        (v128.store $m0 (i64.add (local.get $acc_im) (local.get $off)) (local.get $ai))

        (local.set $off (i64.add (local.get $off) (i64.const 16)))
        (br $lp)
      )
    )
  )
)
