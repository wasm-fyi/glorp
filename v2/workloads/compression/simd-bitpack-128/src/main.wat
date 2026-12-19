;; Lemire simdcomp (SIMD-BP128) horizontal 128-integer bit-packing & unpacking
;; Uses Wasm 2.0 simd128 (4x32-bit v128 lanes) and saturating-float-to-int.
;; Pure core ABI (zero imports), 100% deterministic and idempotent.

(module
  ;; 2 pages (128 KiB) of linear memory:
  ;;   0x0000 .. 0x01FF : input block (128 x u32 = 512 bytes)
  ;;   0x0400 .. 0x05FF : delta / quantized block (512 bytes)
  ;;   0x0800 .. 0x09FF : packed output block (max 512 bytes for b=32)
  ;;   0x0C00 .. 0x0DFF : unpacked output block (512 bytes)
  ;;   0x1000 .. 0x11FF : reconstructed block after delta decode (512 bytes)
  ;;   0x1400 .. 0x15FF : float32 telemetry staging buffer (512 bytes)
  (memory (export "memory") 2)

  ;; Helper: compute 32-bit bitmask for width b in 1..32 -> (b == 32 ? 0xFFFFFFFF : (1 << b) - 1)
  (func $bitmask (param $b i32) (result i32)
    (if (result i32) (i32.ge_u (local.get $b) (i32.const 32))
      (then (i32.const -1))
      (else
        (i32.sub
          (i32.shl (i32.const 1) (local.get $b))
          (i32.const 1)
        )
      )
    )
  )

  ;; Helper: deterministic xorshift32 PRNG step
  (func $xorshift32 (param $s i32) (result i32)
    (local.set $s (i32.xor (local.get $s) (i32.shl (local.get $s) (i32.const 13))))
    (local.set $s (i32.xor (local.get $s) (i32.shr_u (local.get $s) (i32.const 17))))
    (local.set $s (i32.xor (local.get $s) (i32.shl (local.get $s) (i32.const 5))))
    (local.get $s)
  )

  ;; Helper: FNV-1a 64-bit hash over byte range [ptr, ptr + len)
  (func $fnv1a64_bytes (param $h i64) (param $ptr i32) (param $len i32) (result i64)
    (local $end i32)
    (local.set $end (i32.add (local.get $ptr) (local.get $len)))
    (block $done
      (loop $loop
        (br_if $done (i32.ge_u (local.get $ptr) (local.get $end)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.load8_u (local.get $ptr)))
            (i64.const 1099511628211)
          )
        )
        (local.set $ptr (i32.add (local.get $ptr) (i32.const 1)))
        (br $loop)
      )
    )
    (local.get $h)
  )

  ;; Helper: FNV-1a 64-bit mix of a u32 value
  (func $fnv1a64_u32 (param $h i64) (param $v i32) (result i64)
    (i64.mul
      (i64.xor (local.get $h) (i64.extend_i32_u (local.get $v)))
      (i64.const 1099511628211)
    )
  )

  ;; --------------------------------------------------------------------------
  ;; SIMD maxbits128: compute minimum bit width (0..32) for 128 u32s at $in
  ;; --------------------------------------------------------------------------
  (func $simd_maxbits128 (param $in i32) (result i32)
    (local $acc v128)
    (local $i i32)
    (local $m i32)
    (local.set $acc (v128.const i32x4 0 0 0 0))
    (local.set $i (i32.const 0))
    (loop $lp
      (local.set $acc
        (v128.or
          (local.get $acc)
          (v128.load (i32.add (local.get $in) (local.get $i)))
        )
      )
      (local.set $i (i32.add (local.get $i) (i32.const 16)))
      (br_if $lp (i32.lt_u (local.get $i) (i32.const 512)))
    )
    ;; Horizontal OR across 4 lanes
    (local.set $m
      (i32.or
        (i32.or
          (i32x4.extract_lane 0 (local.get $acc))
          (i32x4.extract_lane 1 (local.get $acc))
        )
        (i32.or
          (i32x4.extract_lane 2 (local.get $acc))
          (i32x4.extract_lane 3 (local.get $acc))
        )
      )
    )
    (i32.sub (i32.const 32) (i32.clz (local.get $m)))
  )

  ;; --------------------------------------------------------------------------
  ;; Lemire SIMD-BP128 Pack: packs 128 u32s (32 x v128) at $in into $out
  ;; at arbitrary bit width $b in 0..32. Returns bytes written (16 * b).
  ;; --------------------------------------------------------------------------
  (func $simd_pack128 (param $in i32) (param $out i32) (param $b i32) (result i32)
    (local $mask v128)
    (local $acc v128)
    (local $x v128)
    (local $bitpos i32)
    (local $newpos i32)
    (local $i i32)
    (local $out_start i32)

    (if (i32.eqz (local.get $b))
      (then (return (i32.const 0)))
    )

    (local.set $mask (i32x4.splat (call $bitmask (local.get $b))))
    (local.set $acc (v128.const i32x4 0 0 0 0))
    (local.set $bitpos (i32.const 0))
    (local.set $i (i32.const 0))
    (local.set $out_start (local.get $out))

    (loop $lp
      ;; Load 4x32-bit integers and mask to $b bits
      (local.set $x
        (v128.and
          (v128.load (i32.add (local.get $in) (local.get $i)))
          (local.get $mask)
        )
      )
      ;; Insert shifted value into accumulator
      (local.set $acc
        (v128.or
          (local.get $acc)
          (i32x4.shl (local.get $x) (local.get $bitpos))
        )
      )
      (local.set $newpos (i32.add (local.get $bitpos) (local.get $b)))
      (if (i32.ge_u (local.get $newpos) (i32.const 32))
        (then
          ;; Emit full 4-lane packed word
          (v128.store (local.get $out) (local.get $acc))
          (local.set $out (i32.add (local.get $out) (i32.const 16)))
          (if (i32.gt_u (local.get $newpos) (i32.const 32))
            (then
              ;; Carry high bits into next accumulator (32 - bitpos in 1..31)
              (local.set $acc
                (i32x4.shr_u
                  (local.get $x)
                  (i32.sub (i32.const 32) (local.get $bitpos))
                )
              )
            )
            (else
              (local.set $acc (v128.const i32x4 0 0 0 0))
            )
          )
          (local.set $bitpos (i32.sub (local.get $newpos) (i32.const 32)))
        )
        (else
          (local.set $bitpos (local.get $newpos))
        )
      )
      (local.set $i (i32.add (local.get $i) (i32.const 16)))
      (br_if $lp (i32.lt_u (local.get $i) (i32.const 512)))
    )

    (i32.sub (local.get $out) (local.get $out_start))
  )

  ;; --------------------------------------------------------------------------
  ;; Lemire SIMD-BP128 Unpack: unpacks 128 u32s at bit width $b from $in to $out
  ;; --------------------------------------------------------------------------
  (func $simd_unpack128 (param $in i32) (param $out i32) (param $b i32)
    (local $mask v128)
    (local $cur v128)
    (local $val v128)
    (local $bitpos i32)
    (local $newpos i32)
    (local $i i32)

    (if (i32.eqz (local.get $b))
      (then
        (local.set $i (i32.const 0))
        (loop $zero_lp
          (v128.store (i32.add (local.get $out) (local.get $i)) (v128.const i32x4 0 0 0 0))
          (local.set $i (i32.add (local.get $i) (i32.const 16)))
          (br_if $zero_lp (i32.lt_u (local.get $i) (i32.const 512)))
        )
        (return)
      )
    )

    (local.set $mask (i32x4.splat (call $bitmask (local.get $b))))
    (local.set $cur (v128.load (local.get $in)))
    (local.set $in (i32.add (local.get $in) (i32.const 16)))
    (local.set $bitpos (i32.const 0))
    (local.set $i (i32.const 0))

    (loop $lp
      (local.set $val (i32x4.shr_u (local.get $cur) (local.get $bitpos)))
      (local.set $newpos (i32.add (local.get $bitpos) (local.get $b)))
      (if (i32.ge_u (local.get $newpos) (i32.const 32))
        (then
          (if (i32.gt_u (local.get $newpos) (i32.const 32))
            (then
              ;; Value spans word boundary: load next packed vector and splice high bits
              (local.set $cur (v128.load (local.get $in)))
              (local.set $in (i32.add (local.get $in) (i32.const 16)))
              (local.set $val
                (v128.or
                  (local.get $val)
                  (i32x4.shl
                    (local.get $cur)
                    (i32.sub (i32.const 32) (local.get $bitpos))
                  )
                )
              )
            )
            (else
              ;; Exact boundary: preload next packed vector unless on final iteration
              (if (i32.lt_u (local.get $i) (i32.const 496))
                (then
                  (local.set $cur (v128.load (local.get $in)))
                  (local.set $in (i32.add (local.get $in) (i32.const 16)))
                )
              )
            )
          )
          (local.set $bitpos (i32.sub (local.get $newpos) (i32.const 32)))
        )
        (else
          (local.set $bitpos (local.get $newpos))
        )
      )
      (v128.store
        (i32.add (local.get $out) (local.get $i))
        (v128.and (local.get $val) (local.get $mask))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 16)))
      (br_if $lp (i32.lt_u (local.get $i) (i32.const 512)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; SIMD D1 Delta Encoding (Lemire simdcomp): out[k] = in[k] - in[k-1]
  ;; --------------------------------------------------------------------------
  (func $simd_delta_encode128 (param $in i32) (param $out i32) (param $init i32)
    (local $prev v128)
    (local $cur v128)
    (local $shifted v128)
    (local $i i32)

    (local.set $prev (i32x4.splat (local.get $init)))
    (local.set $i (i32.const 0))

    (loop $lp
      (local.set $cur (v128.load (i32.add (local.get $in) (local.get $i))))
      ;; Build [prev.lane3, cur.lane0, cur.lane1, cur.lane2]
      (local.set $shifted
        (i8x16.shuffle
          12 13 14 15  16 17 18 19  20 21 22 23  24 25 26 27
          (local.get $prev)
          (local.get $cur)
        )
      )
      (v128.store
        (i32.add (local.get $out) (local.get $i))
        (i32x4.sub (local.get $cur) (local.get $shifted))
      )
      (local.set $prev (local.get $cur))
      (local.set $i (i32.add (local.get $i) (i32.const 16)))
      (br_if $lp (i32.lt_u (local.get $i) (i32.const 512)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; SIMD D1 Delta Decoding (2-step SIMD prefix sum): reverses delta_encode128
  ;; --------------------------------------------------------------------------
  (func $simd_delta_decode128 (param $in i32) (param $out i32) (param $init i32)
    (local $prev v128)
    (local $zero v128)
    (local $d v128)
    (local $s1 v128)
    (local $s2 v128)
    (local $bcast v128)
    (local $i i32)

    (local.set $prev (i32x4.splat (local.get $init)))
    (local.set $zero (v128.const i32x4 0 0 0 0))
    (local.set $i (i32.const 0))

    (loop $lp
      (local.set $d (v128.load (i32.add (local.get $in) (local.get $i))))
      ;; Prefix sum step 1: [0, d0, d1, d2]
      (local.set $s1
        (i8x16.shuffle
          16 17 18 19  0 1 2 3  4 5 6 7  8 9 10 11
          (local.get $d)
          (local.get $zero)
        )
      )
      (local.set $d (i32x4.add (local.get $d) (local.get $s1)))
      ;; Prefix sum step 2: [0, 0, d0, d1]
      (local.set $s2
        (i8x16.shuffle
          16 17 18 19  20 21 22 23  0 1 2 3  4 5 6 7
          (local.get $d)
          (local.get $zero)
        )
      )
      (local.set $d (i32x4.add (local.get $d) (local.get $s2)))
      ;; Broadcast prev.lane3 and add to all 4 lanes
      (local.set $bcast
        (i8x16.shuffle
          12 13 14 15  12 13 14 15  12 13 14 15  12 13 14 15
          (local.get $prev)
          (local.get $prev)
        )
      )
      (local.set $d (i32x4.add (local.get $d) (local.get $bcast)))
      (v128.store (i32.add (local.get $out) (local.get $i)) (local.get $d))
      (local.set $prev (local.get $d))
      (local.set $i (i32.add (local.get $i) (i32.const 16)))
      (br_if $lp (i32.lt_u (local.get $i) (i32.const 512)))
    )
  )

  ;; --------------------------------------------------------------------------
  ;; SIMD Block Equality Check: returns 1 if 128 u32s at $a and $b match exactly
  ;; --------------------------------------------------------------------------
  (func $simd_verify_eq128 (param $a i32) (param $b i32) (result i32)
    (local $diff v128)
    (local $i i32)
    (local.set $diff (v128.const i32x4 0 0 0 0))
    (local.set $i (i32.const 0))
    (loop $lp
      (local.set $diff
        (v128.or
          (local.get $diff)
          (i32x4.ne
            (v128.load (i32.add (local.get $a) (local.get $i)))
            (v128.load (i32.add (local.get $b) (local.get $i)))
          )
        )
      )
      (local.set $i (i32.add (local.get $i) (i32.const 16)))
      (br_if $lp (i32.lt_u (local.get $i) (i32.const 512)))
    )
    (i32.eqz (v128.any_true (local.get $diff)))
  )

  ;; --------------------------------------------------------------------------
  ;; Exported benchmark entry point: returns deterministic u64 checksum
  ;; --------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $hash i64)
    (local $rng i32)
    (local $round i32)
    (local $b i32)
    (local $mask i32)
    (local $i i32)
    (local $val i32)
    (local $bytes i32)
    (local $computed_b i32)
    (local $doc i32)
    (local $init_doc i32)
    (local $blk i32)
    (local $gap_mask i32)
    (local $scale f32)
    (local $vscale v128)
    (local $vf v128)
    (local $fval f64)

    ;; FNV-1a 64-bit offset basis
    (local.set $hash (i64.const 14695981039346656037))
    (local.set $rng (i32.const 0x6C656D69))

    ;; ========================================================================
    ;; Suite 1: Exhaustive bit-width sweep b = 1..32 across 24 rounds
    ;; ========================================================================
    (local.set $round (i32.const 0))
    (loop $round_lp
      (local.set $b (i32.const 1))
      (loop $b_lp
        (local.set $mask (call $bitmask (local.get $b)))
        ;; Synthesize 128 u32s bounded to [0, mask], injecting 0 and mask corners
        (local.set $i (i32.const 0))
        (loop $gen_lp
          (local.set $rng (call $xorshift32 (local.get $rng)))
          (local.set $val (i32.and (local.get $rng) (local.get $mask)))
          (if (i32.eqz (local.get $i))
            (then (local.set $val (local.get $mask)))
          )
          (if (i32.eq (local.get $i) (i32.const 4))
            (then (local.set $val (i32.const 0)))
          )
          (i32.store (local.get $i) (local.get $val))
          (local.set $i (i32.add (local.get $i) (i32.const 4)))
          (br_if $gen_lp (i32.lt_u (local.get $i) (i32.const 512)))
        )

        ;; Pack -> Unpack -> Verify bit-exact match
        (local.set $bytes (call $simd_pack128 (i32.const 0x0000) (i32.const 0x0800) (local.get $b)))
        (call $simd_unpack128 (i32.const 0x0800) (i32.const 0x0C00) (local.get $b))

        (if (i32.eqz (call $simd_verify_eq128 (i32.const 0x0000) (i32.const 0x0C00)))
          (then (return (i64.const 0xDEAD0001)))
        )

        (local.set $hash (call $fnv1a64_u32 (local.get $hash) (local.get $bytes)))
        (local.set $hash (call $fnv1a64_bytes (local.get $hash) (i32.const 0x0800) (local.get $bytes)))

        (local.set $b (i32.add (local.get $b) (i32.const 1)))
        (br_if $b_lp (i32.le_u (local.get $b) (i32.const 32)))
      )
      (local.set $round (i32.add (local.get $round) (i32.const 1)))
      (br_if $round_lp (i32.lt_u (local.get $round) (i32.const 24)))
    )

    ;; ========================================================================
    ;; Suite 2: SIMD-BP128 Delta-Encoded Inverted Index Posting Lists
    ;; 256 blocks x 128 sorted docIDs = 32,768 integers
    ;; ========================================================================
    (local.set $doc (i32.const 100))
    (local.set $blk (i32.const 0))
    (loop $post_lp
      ;; Vary gap distribution across blocks: dense, medium, bursty, wide
      (local.set $gap_mask
        (i32.sub
          (i32.shl (i32.const 1) (i32.add (i32.const 2) (i32.and (local.get $blk) (i32.const 15))))
          (i32.const 1)
        )
      )
      (local.set $init_doc (local.get $doc))
      (local.set $i (i32.const 0))
      (loop $doc_lp
        (local.set $rng (call $xorshift32 (local.get $rng)))
        (local.set $doc
          (i32.add
            (local.get $doc)
            (i32.add (i32.const 1) (i32.and (local.get $rng) (local.get $gap_mask)))
          )
        )
        (i32.store (local.get $i) (local.get $doc))
        (local.set $i (i32.add (local.get $i) (i32.const 4)))
        (br_if $doc_lp (i32.lt_u (local.get $i) (i32.const 512)))
      )

      ;; SIMD delta encode -> maxbits -> pack -> unpack -> SIMD delta decode
      (call $simd_delta_encode128 (i32.const 0x0000) (i32.const 0x0400) (local.get $init_doc))
      (local.set $computed_b (call $simd_maxbits128 (i32.const 0x0400)))
      (local.set $bytes (call $simd_pack128 (i32.const 0x0400) (i32.const 0x0800) (local.get $computed_b)))
      (call $simd_unpack128 (i32.const 0x0800) (i32.const 0x0C00) (local.get $computed_b))
      (call $simd_delta_decode128 (i32.const 0x0C00) (i32.const 0x1000) (local.get $init_doc))

      (if (i32.eqz (call $simd_verify_eq128 (i32.const 0x0000) (i32.const 0x1000)))
        (then (return (i64.const 0xDEAD0002)))
      )

      (local.set $hash (call $fnv1a64_u32 (local.get $hash) (local.get $computed_b)))
      (local.set $hash (call $fnv1a64_bytes (local.get $hash) (i32.const 0x0800) (local.get $bytes)))

      (local.set $blk (i32.add (local.get $blk) (i32.const 1)))
      (br_if $post_lp (i32.lt_u (local.get $blk) (i32.const 256)))
    )

    ;; ========================================================================
    ;; Suite 3: Saturating Float-to-Int Telemetry Quantization + SIMD-BP128
    ;; Uses i32x4.trunc_sat_f32x4_u and i32.trunc_sat_f64_u with outlier clamping
    ;; 128 blocks x 128 samples = 16,384 quantized values
    ;; ========================================================================
    (local.set $blk (i32.const 0))
    (loop $flt_lp
      ;; Dynamic quantization scale spanning 4..20 bits
      (local.set $scale
        (f32.convert_i32_u
          (i32.shl (i32.const 1) (i32.add (i32.const 4) (i32.rem_u (local.get $blk) (i32.const 17))))
        )
      )
      (local.set $vscale (f32x4.splat (local.get $scale)))

      (local.set $i (i32.const 0))
      (loop $fgen_lp
        (local.set $rng (call $xorshift32 (local.get $rng)))
        ;; Synthesize signed float telemetry with occasional negative/huge outliers
        (local.set $fval
          (f64.mul
            (f64.sub
              (f64.div (f64.convert_i32_u (i32.and (local.get $rng) (i32.const 0xFFFF))) (f64.const 65536.0))
              (f64.const 0.08)
            )
            (f64.promote_f32 (local.get $scale))
          )
        )
        ;; Store f32 sample for SIMD quantization and mix saturating f64->u32 into lane 0
        (f32.store (i32.add (i32.const 0x1400) (local.get $i)) (f32.demote_f64 (local.get $fval)))
        (if (i32.eqz (i32.and (local.get $i) (i32.const 60)))
          (then
            ;; Exercise scalar saturating f64->u32 conversion (nontrapping-fptoint)
            (local.set $val (i32.trunc_sat_f64_u (f64.mul (local.get $fval) (f64.const 1.5))))
            (local.set $hash (call $fnv1a64_u32 (local.get $hash) (local.get $val)))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 4)))
        (br_if $fgen_lp (i32.lt_u (local.get $i) (i32.const 512)))
      )

      ;; Vectorized saturating float32 -> uint32 quantization across 32 x v128
      (local.set $i (i32.const 0))
      (loop $quant_lp
        (local.set $vf (v128.load (i32.add (i32.const 0x1400) (local.get $i))))
        ;; Clamp negatives to 0 and NaN/overflow cleanly via trunc_sat_f32x4_u
        (v128.store
          (i32.add (i32.const 0x0400) (local.get $i))
          (i32x4.trunc_sat_f32x4_u
            (f32x4.add (local.get $vf) (f32x4.mul (local.get $vscale) (f32x4.splat (f32.const 0.02))))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 16)))
        (br_if $quant_lp (i32.lt_u (local.get $i) (i32.const 512)))
      )

      (local.set $computed_b (call $simd_maxbits128 (i32.const 0x0400)))
      (local.set $bytes (call $simd_pack128 (i32.const 0x0400) (i32.const 0x0800) (local.get $computed_b)))
      (call $simd_unpack128 (i32.const 0x0800) (i32.const 0x0C00) (local.get $computed_b))

      (if (i32.eqz (call $simd_verify_eq128 (i32.const 0x0400) (i32.const 0x0C00)))
        (then (return (i64.const 0xDEAD0003)))
      )

      (local.set $hash (call $fnv1a64_u32 (local.get $hash) (local.get $computed_b)))
      (local.set $hash (call $fnv1a64_bytes (local.get $hash) (i32.const 0x0800) (local.get $bytes)))

      (local.set $blk (i32.add (local.get $blk) (i32.const 1)))
      (br_if $flt_lp (i32.lt_u (local.get $blk) (i32.const 128)))
    )

    (local.get $hash)
  )
)
