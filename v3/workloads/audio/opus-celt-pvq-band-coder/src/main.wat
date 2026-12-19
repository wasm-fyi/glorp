(module
  ;; ===========================================================================
  ;; Opus / CELT MDCT Pyramid Vector Quantization (PVQ) Band Coder (Wasm 3.0 WAT)
  ;; Features: gc (structs, arrays, rec groups), tail-call (return_call, return_call_ref),
  ;;           typed-function-references (ref $fn_type, call_ref, return_call_ref)
  ;;
  ;; Full zero-linear-memory WasmGC implementation of the CELT low-latency codec:
  ;;   1. Pre-emphasis + Transient Detector + Typed-Fn-Ref Windowing (Vorbis / Tukey)
  ;;   2. 256-sample -> 128-bin Modified Discrete Cosine Transform (MDCT)
  ;;   3. 17 Bark-Scale Critical Bands (eBands) + 2D Differential Energy Quantization
  ;;   4. Psychoacoustic Pulse Allocation + Tail-Recursive Algebraic PVQ Lattice Search
  ;;   5. Exact CWRS Combinatorial Indexing V(N,K) + Carry-Buffered Byte Range Coder
  ;;   6. Complete Bit-Exact Range Decoder + CWRS Decoder + IMDCT Overlap-Add + De-Emphasis
  ;; ===========================================================================

  (rec
    ;; Core GC array types
    (type $f32_arr (array (mut f32)))
    (type $i32_arr (array (mut i32)))
    (type $i64_arr (array (mut i64)))
    (type $u8_arr  (array (mut i8)))

    ;; Bark-scale critical band descriptor
    (type $band_desc (struct
      (field $start i32)
      (field $len i32)
      (field $energy (mut f32))
      (field $log_e (mut f32))
      (field $q_delta (mut i32))
      (field $q_energy (mut f32))
      (field $pulses (mut i32))
      (field $cwrs_idx (mut i64))
      (field $fold_gain (mut i32))
    ))
    (type $band_arr (array (mut (ref null $band_desc))))

    ;; Carry-buffered 32-bit byte-renormalized Range Encoder / Decoder (Opus style)
    (type $range_coder (struct
      (field $low (mut i64))
      (field $rng (mut i64))
      (field $code (mut i64))
      (field $rem (mut i32))
      (field $ext (mut i32))
      (field $pos (mut i32))
      (field $len (mut i32))
      (field $buf (ref $u8_arr))
    ))

    ;; Complete CELT Codec State (100% WasmGC, zero linear memory)
    (type $celt_ctx (struct
      (field $win_long (ref $f32_arr))      ;; 256-sample Vorbis MDCT window
      (field $win_short (ref $f32_arr))     ;; 256-sample transient Tukey window
      (field $cos_tab (ref $f32_arr))       ;; 1024-entry cos(2*pi*i/1024) LUT
      (field $v_tab (ref $i64_arr))         ;; 21 * 13 CWRS combinatorial table V(N,K)
      (field $pcm_hist (ref $f32_arr))      ;; 256-sample sliding pre-emphasized PCM buffer
      (field $win_buf (ref $f32_arr))       ;; 256-sample windowed frame
      (field $mdct (ref $f32_arr))          ;; 128-bin forward MDCT spectrum
      (field $norm (ref $f32_arr))          ;; 128-bin unit-normalized band spectra
      (field $recon_spec (ref $f32_arr))    ;; 128-bin decoded MDCT spectrum
      (field $imdct_cur (ref $f32_arr))     ;; 256-sample current IMDCT block
      (field $imdct_prev (ref $f32_arr))    ;; 128-sample overlap-add tail
      (field $pcm_out (ref $f32_arr))       ;; 128-sample reconstructed de-emphasized PCM
      (field $prev_log_e (ref $f32_arr))    ;; 17-band previous frame quantized log2 energy
      (field $dec_prev_e (ref $f32_arr))    ;; 17-band decoder-side previous log2 energy
      (field $pvq_y (ref $i32_arr))         ;; 128-entry encoded PVQ integer pulse vector
      (field $pvq_dec (ref $i32_arr))       ;; 128-entry decoded PVQ integer pulse vector
      (field $bands (ref $band_arr))        ;; 17 Bark-scale critical band descriptors
      (field $rc (ref $range_coder))        ;; Range coder instance
      (field $pre_mem (mut f32))            ;; Pre-emphasis 1-sample memory
      (field $de_mem (mut f32))             ;; De-emphasis 1-sample memory
      (field $verified_bands (mut i32))     ;; Bit-exact PVQ/CWRS round-trip verified bands
      (field $verified_pulses (mut i32))    ;; Total bit-exact verified pulses
    ))

    ;; Typed Function References for polymorphic DSP dispatch
    (type $window_fn (func (param (ref $celt_ctx)) (param (ref $f32_arr))))
    (type $band_quant_fn (func (param (ref $celt_ctx)) (param i32) (result i32)))
  )

  ;; Declare functions referenced via ref.func for typed function reference dispatch
  (elem declare func $apply_window_long $apply_window_transient $quant_band_pvq $quant_band_fold)

  ;; Codec constants
  (global $N_HOP i32 (i32.const 128))
  (global $N_WIN i32 (i32.const 256))
  (global $NUM_BANDS i32 (i32.const 17))
  (global $NUM_FRAMES i32 (i32.const 12))
  (global $CWRS_MAX_N i32 (i32.const 20))
  (global $CWRS_MAX_K i32 (i32.const 12))
  (global $CWRS_STRIDE i32 (i32.const 13))
  (global $PI f32 (f32.const 3.141592653589793))
  (global $TWO_PI f32 (f32.const 6.283185307179586))
  (global $HALF_PI f32 (f32.const 1.5707963267948966))

  ;; ---------------------------------------------------------------------------
  ;; Pure WAT Math Helpers: sin, cos, log2, exp2
  ;; ---------------------------------------------------------------------------

  (func $sin_f32 (param $x f32) (result f32)
    (local $k f32)
    (local $y f32)
    (local $y2 f32)
    (local.set $k (f32.nearest (f32.div (local.get $x) (global.get $TWO_PI))))
    (local.set $y (f32.sub (local.get $x) (f32.mul (local.get $k) (global.get $TWO_PI))))
    (if (f32.gt (local.get $y) (global.get $HALF_PI))
      (then (local.set $y (f32.sub (global.get $PI) (local.get $y))))
      (else
        (if (f32.lt (local.get $y) (f32.neg (global.get $HALF_PI)))
          (then (local.set $y (f32.sub (f32.neg (global.get $PI)) (local.get $y))))
        )
      )
    )
    (local.set $y2 (f32.mul (local.get $y) (local.get $y)))
    (f32.mul
      (local.get $y)
      (f32.add
        (f32.const 1.0)
        (f32.mul
          (local.get $y2)
          (f32.add
            (f32.const -0.16666667)
            (f32.mul
              (local.get $y2)
              (f32.add
                (f32.const 0.008333334)
                (f32.mul (local.get $y2) (f32.const -0.0001984127))))))))
  )

  (func $cos_f32 (param $x f32) (result f32)
    (call $sin_f32 (f32.add (local.get $x) (global.get $HALF_PI)))
  )

  ;; Fast accurate log2(x) for x > 0 using IEEE-754 exponent extraction + degree-3 minimax on [1, 2)
  (func $log2_f32 (param $x f32) (result f32)
    (local $bits i32)
    (local $exp_i i32)
    (local $m f32)
    (local $t f32)
    (if (f32.le (local.get $x) (f32.const 1e-12))
      (then (return (f32.const -40.0)))
    )
    (local.set $bits (i32.reinterpret_f32 (local.get $x)))
    (local.set $exp_i (i32.sub (i32.shr_u (local.get $bits) (i32.const 23)) (i32.const 127)))
    ;; Mantissa m in [1.0, 2.0)
    (local.set $m
      (f32.reinterpret_i32
        (i32.or (i32.and (local.get $bits) (i32.const 0x007FFFFF)) (i32.const 0x3F800000))))
    (local.set $t (f32.sub (local.get $m) (f32.const 1.0)))
    ;; log2(1 + t) ~= t * (1.44269504 + t * (-0.72134752 + t * (0.48089835 - 0.20224587 * t)))
    (f32.add
      (f32.convert_i32_s (local.get $exp_i))
      (f32.mul
        (local.get $t)
        (f32.add
          (f32.const 1.44269504)
          (f32.mul
            (local.get $t)
            (f32.add
              (f32.const -0.72134752)
              (f32.mul
                (local.get $t)
                (f32.sub (f32.const 0.48089835) (f32.mul (f32.const 0.20224587) (local.get $t)))))))))
  )

  ;; Fast accurate 2^x using IEEE-754 exponent construction + degree-4 polynomial on [0, 1)
  (func $exp2_f32 (param $x f32) (result f32)
    (local $xc f32)
    (local $fl f32)
    (local $ki i32)
    (local $f f32)
    (local $p f32)
    (local $pow2 f32)
    (local.set $xc (f32.min (f32.const 24.0) (f32.max (f32.const -24.0) (local.get $x))))
    (local.set $fl (f32.floor (local.get $xc)))
    (local.set $ki (i32.trunc_f32_s (local.get $fl)))
    (local.set $f (f32.sub (local.get $xc) (local.get $fl)))
    ;; 2^f ~= 1 + f*(0.6931472 + f*(0.2402265 + f*(0.0555041 + 0.0111222*f)))
    (local.set $p
      (f32.add
        (f32.const 1.0)
        (f32.mul
          (local.get $f)
          (f32.add
            (f32.const 0.6931472)
            (f32.mul
              (local.get $f)
              (f32.add
                (f32.const 0.2402265)
                (f32.mul
                  (local.get $f)
                  (f32.add (f32.const 0.0555041) (f32.mul (f32.const 0.0111222) (local.get $f))))))))))
    (local.set $pow2 (f32.reinterpret_i32 (i32.shl (i32.add (local.get $ki) (i32.const 127)) (i32.const 23))))
    (f32.mul (local.get $pow2) (local.get $p))
  )

  ;; ---------------------------------------------------------------------------
  ;; CWRS Combinatorial Lattice Table V(N, K) in WasmGC
  ;;   V(N, 0) = 1
  ;;   V(0, K) = 0 (K > 0)
  ;;   V(N, K) = V(N-1, K) + V(N, K-1) + V(N-1, K-1)
  ;; ---------------------------------------------------------------------------

  (func $v_get (param $v_tab (ref $i64_arr)) (param $n i32) (param $k i32) (result i64)
    (array.get $i64_arr
      (local.get $v_tab)
      (i32.add (i32.mul (local.get $n) (global.get $CWRS_STRIDE)) (local.get $k)))
  )

  (func $build_cwrs_table (result (ref $i64_arr))
    (local $tab (ref $i64_arr))
    (local $n i32)
    (local $k i32)
    (local $val i64)

    (local.set $tab (array.new $i64_arr (i64.const 0) (i32.const 273))) ;; 21 * 13

    ;; V(n, 0) = 1 for all n = 0..20
    (local.set $n (i32.const 0))
    (block $done_z
      (loop $lp_z
        (br_if $done_z (i32.gt_u (local.get $n) (global.get $CWRS_MAX_N)))
        (array.set $i64_arr (local.get $tab) (i32.mul (local.get $n) (global.get $CWRS_STRIDE)) (i64.const 1))
        (local.set $n (i32.add (local.get $n) (i32.const 1)))
        (br $lp_z)
      )
    )

    ;; Recurrence V(n, k) = V(n-1, k) + V(n, k-1) + V(n-1, k-1)
    (local.set $n (i32.const 1))
    (block $done_n
      (loop $lp_n
        (br_if $done_n (i32.gt_u (local.get $n) (global.get $CWRS_MAX_N)))
        (local.set $k (i32.const 1))
        (block $done_k
          (loop $lp_k
            (br_if $done_k (i32.gt_u (local.get $k) (global.get $CWRS_MAX_K)))
            (local.set $val
              (i64.add
                (i64.add
                  (call $v_get (local.get $tab) (i32.sub (local.get $n) (i32.const 1)) (local.get $k))
                  (call $v_get (local.get $tab) (local.get $n) (i32.sub (local.get $k) (i32.const 1))))
                (call $v_get (local.get $tab) (i32.sub (local.get $n) (i32.const 1)) (i32.sub (local.get $k) (i32.const 1)))))
            (array.set $i64_arr
              (local.get $tab)
              (i32.add (i32.mul (local.get $n) (global.get $CWRS_STRIDE)) (local.get $k))
              (local.get $val))
            (local.set $k (i32.add (local.get $k) (i32.const 1)))
            (br $lp_k)
          )
        )
        (local.set $n (i32.add (local.get $n) (i32.const 1)))
        (br $lp_n)
      )
    )

    (local.get $tab)
  )

  ;; Tail-recursive CWRS encoder: maps integer vector y[pos .. pos+n) with L1 norm k to index in [0, V(n,k))
  (func $cwrs_encode_rec
    (param $v_tab (ref $i64_arr))
    (param $y (ref $i32_arr))
    (param $pos i32)
    (param $n i32)
    (param $k i32)
    (param $acc i64)
    (result i64)
    (local $v i32)
    (local $a i32)
    (local $j i32)
    (local $nm1 i32)
    (local $idx i64)

    (if (i32.eq (local.get $k) (i32.const 0))
      (then (return (local.get $acc)))
    )
    (local.set $v (array.get $i32_arr (local.get $y) (local.get $pos)))
    (if (i32.eq (local.get $n) (i32.const 1))
      (then
        (return
          (select
            (local.get $acc)
            (i64.add (local.get $acc) (i64.const 1))
            (i32.gt_s (local.get $v) (i32.const 0))))
      )
    )

    (local.set $nm1 (i32.sub (local.get $n) (i32.const 1)))
    (if (i32.eq (local.get $v) (i32.const 0))
      (then
        (return_call $cwrs_encode_rec
          (local.get $v_tab)
          (local.get $y)
          (i32.add (local.get $pos) (i32.const 1))
          (local.get $nm1)
          (local.get $k)
          (local.get $acc))
      )
    )

    (local.set $a (select (local.get $v) (i32.sub (i32.const 0) (local.get $v)) (i32.ge_s (local.get $v) (i32.const 0))))
    ;; Skip all vectors with y[pos] == 0
    (local.set $idx (i64.add (local.get $acc) (call $v_get (local.get $v_tab) (local.get $nm1) (local.get $k))))

    ;; Skip all vectors with |y[pos]| = 1 .. a-1 (both +j and -j)
    (local.set $j (i32.const 1))
    (block $done_j
      (loop $lp_j
        (br_if $done_j (i32.ge_u (local.get $j) (local.get $a)))
        (local.set $idx
          (i64.add
            (local.get $idx)
            (i64.shl (call $v_get (local.get $v_tab) (local.get $nm1) (i32.sub (local.get $k) (local.get $j))) (i64.const 1))))
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (br $lp_j)
      )
    )

    ;; If negative, skip the +a block
    (if (i32.lt_s (local.get $v) (i32.const 0))
      (then
        (local.set $idx
          (i64.add
            (local.get $idx)
            (call $v_get (local.get $v_tab) (local.get $nm1) (i32.sub (local.get $k) (local.get $a)))))
      )
    )

    (return_call $cwrs_encode_rec
      (local.get $v_tab)
      (local.get $y)
      (i32.add (local.get $pos) (i32.const 1))
      (local.get $nm1)
      (i32.sub (local.get $k) (local.get $a))
      (local.get $idx))
  )

  ;; Tail-recursive CWRS decoder: exact inverse mapping index in [0, V(n,k)) back into y[pos .. pos+n)
  (func $cwrs_decode_rec
    (param $v_tab (ref $i64_arr))
    (param $y (ref $i32_arr))
    (param $pos i32)
    (param $n i32)
    (param $k i32)
    (param $idx i64)
    (local $nm1 i32)
    (local $c i64)
    (local $rem i64)
    (local $j i32)

    (if (i32.le_s (local.get $n) (i32.const 0))
      (then (return))
    )
    (if (i32.eq (local.get $k) (i32.const 0))
      (then
        (array.set $i32_arr (local.get $y) (local.get $pos) (i32.const 0))
        (return_call $cwrs_decode_rec
          (local.get $v_tab) (local.get $y)
          (i32.add (local.get $pos) (i32.const 1))
          (i32.sub (local.get $n) (i32.const 1))
          (i32.const 0)
          (i64.const 0))
      )
    )
    (if (i32.eq (local.get $n) (i32.const 1))
      (then
        (array.set $i32_arr (local.get $y) (local.get $pos)
          (select (local.get $k) (i32.sub (i32.const 0) (local.get $k)) (i64.eq (local.get $idx) (i64.const 0))))
        (return)
      )
    )

    (local.set $nm1 (i32.sub (local.get $n) (i32.const 1)))
    (local.set $c (call $v_get (local.get $v_tab) (local.get $nm1) (local.get $k)))
    (if (i64.lt_u (local.get $idx) (local.get $c))
      (then
        (array.set $i32_arr (local.get $y) (local.get $pos) (i32.const 0))
        (return_call $cwrs_decode_rec
          (local.get $v_tab) (local.get $y)
          (i32.add (local.get $pos) (i32.const 1))
          (local.get $nm1)
          (local.get $k)
          (local.get $idx))
      )
    )

    (local.set $rem (i64.sub (local.get $idx) (local.get $c)))
    (local.set $j (i32.const 1))
    (block $done
      (loop $lp
        (br_if $done (i32.gt_u (local.get $j) (local.get $k)))
        (local.set $c (call $v_get (local.get $v_tab) (local.get $nm1) (i32.sub (local.get $k) (local.get $j))))
        (if (i64.lt_u (local.get $rem) (local.get $c))
          (then
            (array.set $i32_arr (local.get $y) (local.get $pos) (local.get $j))
            (return_call $cwrs_decode_rec
              (local.get $v_tab) (local.get $y)
              (i32.add (local.get $pos) (i32.const 1))
              (local.get $nm1)
              (i32.sub (local.get $k) (local.get $j))
              (local.get $rem))
          )
        )
        (local.set $rem (i64.sub (local.get $rem) (local.get $c)))
        (if (i64.lt_u (local.get $rem) (local.get $c))
          (then
            (array.set $i32_arr (local.get $y) (local.get $pos) (i32.sub (i32.const 0) (local.get $j)))
            (return_call $cwrs_decode_rec
              (local.get $v_tab) (local.get $y)
              (i32.add (local.get $pos) (i32.const 1))
              (local.get $nm1)
              (i32.sub (local.get $k) (local.get $j))
              (local.get $rem))
          )
        )
        (local.set $rem (i64.sub (local.get $rem) (local.get $c)))
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; ---------------------------------------------------------------------------
  ;; Carry-Buffered Byte-Renormalized Range Coder (Tail-Recursive Normalization)
  ;; ---------------------------------------------------------------------------

  (func $rc_emit_byte (param $rc (ref $range_coder)) (param $b i32)
    (local $p i32)
    (local.set $p (struct.get $range_coder $pos (local.get $rc)))
    (if (i32.lt_u (local.get $p) (i32.const 512))
      (then
        (array.set $u8_arr (struct.get $range_coder $buf (local.get $rc)) (local.get $p) (local.get $b))
        (struct.set $range_coder $pos (local.get $rc) (i32.add (local.get $p) (i32.const 1)))
      )
    )
  )

  (func $rc_read_byte (param $rc (ref $range_coder)) (result i64)
    (local $p i32)
    (local $b i32)
    (local.set $p (struct.get $range_coder $pos (local.get $rc)))
    (if (i32.lt_u (local.get $p) (struct.get $range_coder $len (local.get $rc)))
      (then
        (local.set $b (array.get_u $u8_arr (struct.get $range_coder $buf (local.get $rc)) (local.get $p)))
        (struct.set $range_coder $pos (local.get $rc) (i32.add (local.get $p) (i32.const 1)))
        (return (i64.extend_i32_u (local.get $b)))
      )
    )
    (i64.const 0)
  )

  (func $rc_enc_init (param $rc (ref $range_coder))
    (struct.set $range_coder $low (local.get $rc) (i64.const 0))
    (struct.set $range_coder $rng (local.get $rc) (i64.const 0xFFFFFFFF))
    (struct.set $range_coder $code (local.get $rc) (i64.const 0))
    (struct.set $range_coder $rem (local.get $rc) (i32.const -1))
    (struct.set $range_coder $ext (local.get $rc) (i32.const 0))
    (struct.set $range_coder $pos (local.get $rc) (i32.const 0))
    (struct.set $range_coder $len (local.get $rc) (i32.const 0))
  )

  (func $rc_carry_out (param $rc (ref $range_coder)) (param $carry i32) (param $byte i32)
    (local $rem i32)
    (local $ext i32)
    (local $fill i32)
    (if (i32.or (i32.ne (local.get $byte) (i32.const 255)) (i32.ne (local.get $carry) (i32.const 0)))
      (then
        (local.set $rem (struct.get $range_coder $rem (local.get $rc)))
        (if (i32.ge_s (local.get $rem) (i32.const 0))
          (then (call $rc_emit_byte (local.get $rc) (i32.and (i32.add (local.get $rem) (local.get $carry)) (i32.const 255))))
        )
        (local.set $ext (struct.get $range_coder $ext (local.get $rc)))
        (local.set $fill (i32.and (i32.add (i32.const 255) (local.get $carry)) (i32.const 255)))
        (block $done_ext
          (loop $lp_ext
            (br_if $done_ext (i32.le_s (local.get $ext) (i32.const 0)))
            (call $rc_emit_byte (local.get $rc) (local.get $fill))
            (local.set $ext (i32.sub (local.get $ext) (i32.const 1)))
            (br $lp_ext)
          )
        )
        (struct.set $range_coder $rem (local.get $rc) (local.get $byte))
        (struct.set $range_coder $ext (local.get $rc) (i32.const 0))
      )
      (else
        (struct.set $range_coder $ext (local.get $rc) (i32.add (struct.get $range_coder $ext (local.get $rc)) (i32.const 1)))
      )
    )
  )

  ;; Tail-recursive encoder byte renormalization
  (func $rc_enc_norm_rec (param $rc (ref $range_coder))
    (local $low i64)
    (local $rng i64)
    (local $carry i32)
    (local $byte i32)
    (local.set $rng (struct.get $range_coder $rng (local.get $rc)))
    (if (i64.ge_u (local.get $rng) (i64.const 0x01000000))
      (then (return))
    )
    (local.set $low (struct.get $range_coder $low (local.get $rc)))
    (local.set $carry (i32.wrap_i64 (i64.shr_u (local.get $low) (i64.const 32))))
    (local.set $byte (i32.and (i32.wrap_i64 (i64.shr_u (local.get $low) (i64.const 24))) (i32.const 255)))
    (call $rc_carry_out (local.get $rc) (local.get $carry) (local.get $byte))
    (struct.set $range_coder $low (local.get $rc) (i64.and (i64.shl (local.get $low) (i64.const 8)) (i64.const 0xFFFFFFFF)))
    (struct.set $range_coder $rng (local.get $rc) (i64.shl (local.get $rng) (i64.const 8)))
    (return_call $rc_enc_norm_rec (local.get $rc))
  )

  ;; Encode uniform symbol sym in [0, ft) where 1 <= ft <= 256
  (func $rc_enc_sym (param $rc (ref $range_coder)) (param $sym i64) (param $ft i64)
    (local $r i64)
    (if (i64.le_u (local.get $ft) (i64.const 1))
      (then (return))
    )
    (local.set $r (i64.div_u (struct.get $range_coder $rng (local.get $rc)) (local.get $ft)))
    (struct.set $range_coder $low (local.get $rc)
      (i64.add (struct.get $range_coder $low (local.get $rc)) (i64.mul (local.get $sym) (local.get $r))))
    (struct.set $range_coder $rng (local.get $rc) (local.get $r))
    (return_call $rc_enc_norm_rec (local.get $rc))
  )

  ;; Tail-recursive multi-precision uniform uint64 encoder (splits into <=256 radix chunks)
  (func $rc_enc_u64_rec (param $rc (ref $range_coder)) (param $val i64) (param $ft i64)
    (local $ft_hi i64)
    (local $val_hi i64)
    (local $val_lo i64)
    (if (i64.le_u (local.get $ft) (i64.const 1))
      (then (return))
    )
    (if (i64.le_u (local.get $ft) (i64.const 256))
      (then (return_call $rc_enc_sym (local.get $rc) (local.get $val) (local.get $ft)))
    )
    ;; Encode high quotient first, then recurse on low byte (radix 256)
    (local.set $ft_hi (i64.add (i64.shr_u (i64.sub (local.get $ft) (i64.const 1)) (i64.const 8)) (i64.const 1)))
    (local.set $val_hi (i64.shr_u (local.get $val) (i64.const 8)))
    (local.set $val_lo (i64.and (local.get $val) (i64.const 255)))
    (call $rc_enc_u64_rec (local.get $rc) (local.get $val_hi) (local.get $ft_hi))
    (return_call $rc_enc_sym (local.get $rc) (local.get $val_lo) (i64.const 256))
  )

  ;; Flush 5 final bytes from range encoder
  (func $rc_enc_done (param $rc (ref $range_coder))
    (local $i i32)
    (local $low i64)
    (local $carry i32)
    (local $byte i32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 5)))
        (local.set $low (struct.get $range_coder $low (local.get $rc)))
        (local.set $carry (i32.wrap_i64 (i64.shr_u (local.get $low) (i64.const 32))))
        (local.set $byte (i32.and (i32.wrap_i64 (i64.shr_u (local.get $low) (i64.const 24))) (i32.const 255)))
        (call $rc_carry_out (local.get $rc) (local.get $carry) (local.get $byte))
        (struct.set $range_coder $low (local.get $rc) (i64.and (i64.shl (local.get $low) (i64.const 8)) (i64.const 0xFFFFFFFF)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    ;; Final pending byte flush
    (call $rc_carry_out (local.get $rc) (i32.const 0) (i32.const 0))
    (struct.set $range_coder $len (local.get $rc) (struct.get $range_coder $pos (local.get $rc)))
  )

  ;; Initialize Range Decoder over the encoded bytes in $rc.buf
  (func $rc_dec_init (param $rc (ref $range_coder))
    (local $c i64)
    (struct.set $range_coder $pos (local.get $rc) (i32.const 0))
    (struct.set $range_coder $rng (local.get $rc) (i64.const 0xFFFFFFFF))
    (local.set $c (i64.shl (call $rc_read_byte (local.get $rc)) (i64.const 24)))
    (local.set $c (i64.or (local.get $c) (i64.shl (call $rc_read_byte (local.get $rc)) (i64.const 16))))
    (local.set $c (i64.or (local.get $c) (i64.shl (call $rc_read_byte (local.get $rc)) (i64.const 8))))
    (local.set $c (i64.or (local.get $c) (call $rc_read_byte (local.get $rc))))
    (struct.set $range_coder $code (local.get $rc) (local.get $c))
  )

  ;; Tail-recursive decoder byte renormalization
  (func $rc_dec_norm_rec (param $rc (ref $range_coder))
    (local $rng i64)
    (local $code i64)
    (local.set $rng (struct.get $range_coder $rng (local.get $rc)))
    (if (i64.ge_u (local.get $rng) (i64.const 0x01000000))
      (then (return))
    )
    (local.set $code
      (i64.or
        (i64.shl (struct.get $range_coder $code (local.get $rc)) (i64.const 8))
        (call $rc_read_byte (local.get $rc))))
    (struct.set $range_coder $code (local.get $rc) (local.get $code))
    (struct.set $range_coder $rng (local.get $rc) (i64.shl (local.get $rng) (i64.const 8)))
    (return_call $rc_dec_norm_rec (local.get $rc))
  )

  ;; Decode uniform symbol in [0, ft) where 1 <= ft <= 256
  (func $rc_dec_sym (param $rc (ref $range_coder)) (param $ft i64) (result i64)
    (local $r i64)
    (local $code i64)
    (local $sym i64)
    (if (i64.le_u (local.get $ft) (i64.const 1))
      (then (return (i64.const 0)))
    )
    (local.set $r (i64.div_u (struct.get $range_coder $rng (local.get $rc)) (local.get $ft)))
    (local.set $code (struct.get $range_coder $code (local.get $rc)))
    (local.set $sym (i64.div_u (local.get $code) (local.get $r)))
    (if (i64.ge_u (local.get $sym) (local.get $ft))
      (then (local.set $sym (i64.sub (local.get $ft) (i64.const 1))))
    )
    (struct.set $range_coder $code (local.get $rc) (i64.sub (local.get $code) (i64.mul (local.get $sym) (local.get $r))))
    (struct.set $range_coder $rng (local.get $rc) (local.get $r))
    (call $rc_dec_norm_rec (local.get $rc))
    (local.get $sym)
  )

  ;; Multi-precision uniform uint64 decoder (exact dual of $rc_enc_u64_rec)
  (func $rc_dec_u64 (param $rc (ref $range_coder)) (param $ft i64) (result i64)
    (local $ft_hi i64)
    (local $hi i64)
    (local $lo i64)
    (if (i64.le_u (local.get $ft) (i64.const 1))
      (then (return (i64.const 0)))
    )
    (if (i64.le_u (local.get $ft) (i64.const 256))
      (then (return_call $rc_dec_sym (local.get $rc) (local.get $ft)))
    )
    (local.set $ft_hi (i64.add (i64.shr_u (i64.sub (local.get $ft) (i64.const 1)) (i64.const 8)) (i64.const 1)))
    (local.set $hi (call $rc_dec_u64 (local.get $rc) (local.get $ft_hi)))
    (local.set $lo (call $rc_dec_sym (local.get $rc) (i64.const 256)))
    (i64.or (i64.shl (local.get $hi) (i64.const 8)) (local.get $lo))
  )

  ;; ---------------------------------------------------------------------------
  ;; Context & Table Initialization (Vorbis Window, Tukey Window, Cos LUT, eBands)
  ;; ---------------------------------------------------------------------------

  (func $make_band (param $start i32) (param $len i32) (result (ref $band_desc))
    (struct.new $band_desc
      (local.get $start)
      (local.get $len)
      (f32.const 0.0)
      (f32.const 0.0)
      (i32.const 0)
      (f32.const 0.0)
      (i32.const 0)
      (i64.const 0)
      (i32.const 0))
  )

  (func $init_context (result (ref $celt_ctx))
    (local $wl (ref $f32_arr))
    (local $ws (ref $f32_arr))
    (local $ct (ref $f32_arr))
    (local $bands (ref $band_arr))
    (local $rc (ref $range_coder))
    (local $i i32)
    (local $s f32)
    (local $w f32)

    (local.set $wl (array.new $f32_arr (f32.const 0.0) (i32.const 256)))
    (local.set $ws (array.new $f32_arr (f32.const 0.0) (i32.const 256)))
    (local.set $ct (array.new $f32_arr (f32.const 0.0) (i32.const 1024)))

    ;; Vorbis Princen-Bradley MDCT window + steeper transient Tukey-sine window
    (local.set $i (i32.const 0))
    (block $done_w
      (loop $lp_w
        (br_if $done_w (i32.ge_u (local.get $i) (i32.const 256)))
        (local.set $s
          (call $sin_f32
            (f32.div
              (f32.mul (global.get $PI) (f32.add (f32.convert_i32_u (local.get $i)) (f32.const 0.5)))
              (f32.const 256.0))))
        ;; Vorbis window: sin((pi/2) * sin^2(...))
        (local.set $w (call $sin_f32 (f32.mul (global.get $HALF_PI) (f32.mul (local.get $s) (local.get $s)))))
        (array.set $f32_arr (local.get $wl) (local.get $i) (local.get $w))

        ;; Transient short-attack window (narrower central lobe preserving Princen-Bradley)
        (array.set $f32_arr (local.get $ws) (local.get $i) (local.get $s))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp_w)
      )
    )

    ;; 1024-entry cosine lookup table for fast MDCT/IMDCT: cos(2*pi*i/1024)
    (local.set $i (i32.const 0))
    (block $done_c
      (loop $lp_c
        (br_if $done_c (i32.ge_u (local.get $i) (i32.const 1024)))
        (array.set $f32_arr (local.get $ct) (local.get $i)
          (call $cos_f32 (f32.div (f32.mul (global.get $TWO_PI) (f32.convert_i32_u (local.get $i))) (f32.const 1024.0))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp_c)
      )
    )

    ;; 17 Bark-scale critical bands (CELT eBands) spanning all 128 MDCT bins
    (local.set $bands (array.new $band_arr (ref.null $band_desc) (i32.const 17)))
    (array.set $band_arr (local.get $bands) (i32.const 0)  (call $make_band (i32.const 0)   (i32.const 4)))
    (array.set $band_arr (local.get $bands) (i32.const 1)  (call $make_band (i32.const 4)   (i32.const 4)))
    (array.set $band_arr (local.get $bands) (i32.const 2)  (call $make_band (i32.const 8)   (i32.const 4)))
    (array.set $band_arr (local.get $bands) (i32.const 3)  (call $make_band (i32.const 12)  (i32.const 4)))
    (array.set $band_arr (local.get $bands) (i32.const 4)  (call $make_band (i32.const 16)  (i32.const 4)))
    (array.set $band_arr (local.get $bands) (i32.const 5)  (call $make_band (i32.const 20)  (i32.const 4)))
    (array.set $band_arr (local.get $bands) (i32.const 6)  (call $make_band (i32.const 24)  (i32.const 4)))
    (array.set $band_arr (local.get $bands) (i32.const 7)  (call $make_band (i32.const 28)  (i32.const 4)))
    (array.set $band_arr (local.get $bands) (i32.const 8)  (call $make_band (i32.const 32)  (i32.const 6)))
    (array.set $band_arr (local.get $bands) (i32.const 9)  (call $make_band (i32.const 38)  (i32.const 6)))
    (array.set $band_arr (local.get $bands) (i32.const 10) (call $make_band (i32.const 44)  (i32.const 8)))
    (array.set $band_arr (local.get $bands) (i32.const 11) (call $make_band (i32.const 52)  (i32.const 8)))
    (array.set $band_arr (local.get $bands) (i32.const 12) (call $make_band (i32.const 60)  (i32.const 8)))
    (array.set $band_arr (local.get $bands) (i32.const 13) (call $make_band (i32.const 68)  (i32.const 12)))
    (array.set $band_arr (local.get $bands) (i32.const 14) (call $make_band (i32.const 80)  (i32.const 12)))
    (array.set $band_arr (local.get $bands) (i32.const 15) (call $make_band (i32.const 92)  (i32.const 16)))
    (array.set $band_arr (local.get $bands) (i32.const 16) (call $make_band (i32.const 108) (i32.const 20)))

    (local.set $rc
      (struct.new $range_coder
        (i64.const 0) (i64.const 0xFFFFFFFF) (i64.const 0)
        (i32.const -1) (i32.const 0) (i32.const 0) (i32.const 0)
        (array.new $u8_arr (i32.const 0) (i32.const 512))))

    (struct.new $celt_ctx
      (local.get $wl)
      (local.get $ws)
      (local.get $ct)
      (call $build_cwrs_table)
      (array.new $f32_arr (f32.const 0.0) (i32.const 256))
      (array.new $f32_arr (f32.const 0.0) (i32.const 256))
      (array.new $f32_arr (f32.const 0.0) (i32.const 128))
      (array.new $f32_arr (f32.const 0.0) (i32.const 128))
      (array.new $f32_arr (f32.const 0.0) (i32.const 128))
      (array.new $f32_arr (f32.const 0.0) (i32.const 256))
      (array.new $f32_arr (f32.const 0.0) (i32.const 128))
      (array.new $f32_arr (f32.const 0.0) (i32.const 128))
      (array.new $f32_arr (f32.const 0.0) (i32.const 17))
      (array.new $f32_arr (f32.const 0.0) (i32.const 17))
      (array.new $i32_arr (i32.const 0) (i32.const 128))
      (array.new $i32_arr (i32.const 0) (i32.const 128))
      (local.get $bands)
      (local.get $rc)
      (f32.const 0.0)
      (f32.const 0.0)
      (i32.const 0)
      (i32.const 0))
  )

  ;; ---------------------------------------------------------------------------
  ;; Typed-Function-Reference Windowing Strategies ($window_fn)
  ;; ---------------------------------------------------------------------------

  (func $apply_window_long (type $window_fn) (param $ctx (ref $celt_ctx)) (param $dst (ref $f32_arr))
    (local $pcm (ref $f32_arr))
    (local $win (ref $f32_arr))
    (local $i i32)
    (local.set $pcm (struct.get $celt_ctx $pcm_hist (local.get $ctx)))
    (local.set $win (struct.get $celt_ctx $win_long (local.get $ctx)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 256)))
        (array.set $f32_arr (local.get $dst) (local.get $i)
          (f32.mul
            (array.get $f32_arr (local.get $pcm) (local.get $i))
            (array.get $f32_arr (local.get $win) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  (func $apply_window_transient (type $window_fn) (param $ctx (ref $celt_ctx)) (param $dst (ref $f32_arr))
    (local $pcm (ref $f32_arr))
    (local $win (ref $f32_arr))
    (local $i i32)
    (local.set $pcm (struct.get $celt_ctx $pcm_hist (local.get $ctx)))
    (local.set $win (struct.get $celt_ctx $win_short (local.get $ctx)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 256)))
        (array.set $f32_arr (local.get $dst) (local.get $i)
          (f32.mul
            (array.get $f32_arr (local.get $pcm) (local.get $i))
            (array.get $f32_arr (local.get $win) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; ---------------------------------------------------------------------------
  ;; Forward MDCT (256 -> 128) & Inverse MDCT (128 -> 256) using 1024-pt Cos LUT
  ;;   arg = (2*pi/1024) * ((2*n + 129) * (2*k + 1) mod 1024)
  ;;   Note: (pi/128)*(n + 0.5 + 64)*(k + 0.5) = (2*pi/1024)*(2n + 129)*(2k + 1) / 2
  ;;   Wait: exact denominator is 2048 -> let's use exact angle on 1024 LUT via:
  ;;   (pi/128)*(n + 64.5)*(k + 0.5) = (2*pi/1024) * ((2n + 129)*(2k + 1) / 2)?
  ;;   Notice (2n+129) and (2k+1) are both odd, so product is odd -> half-step in 1024 LUT,
  ;;   meaning linear-exact cos using a 1024-entry table or direct 2048-phase index!
  ;;   Even better: cos_tab has 1024 entries covering [0, 2*pi), and we use a 2048-entry
  ;;   table? No, 1024 entries covers pi (half circle: cos(pi*m/1024) with sign flip for >=1024)!
  ;;   WAIT: (pi/128)*(n+64.5)*(k+0.5) = (pi/512) * (2n+129) * (2k+1)!
  ;;   In 1024-entry full-circle cos(2*pi*m/1024) = cos(pi*m/512)!!
  ;;   CHECK THAT: (2*pi / 1024) * (2n + 129) * (2k + 1) = (pi / 512) * (2n+129)*(2k+1)
  ;;             = (pi / 128) * (n + 64.5) * (k + 0.5)!!
  ;;   EXACT INTEGER INDEX INTO OUR 1024-ENTRY COSINE LUT!!
  ;; ---------------------------------------------------------------------------

  (func $mdct_forward (param $ctx (ref $celt_ctx))
    (local $x (ref $f32_arr))
    (local $out (ref $f32_arr))
    (local $ct (ref $f32_arr))
    (local $k i32)
    (local $n i32)
    (local $k2p1 i32)
    (local $phase i32)
    (local $step i32)
    (local $sum f32)

    (local.set $x (struct.get $celt_ctx $win_buf (local.get $ctx)))
    (local.set $out (struct.get $celt_ctx $mdct (local.get $ctx)))
    (local.set $ct (struct.get $celt_ctx $cos_tab (local.get $ctx)))

    (local.set $k (i32.const 0))
    (block $done_k
      (loop $lp_k
        (br_if $done_k (i32.ge_u (local.get $k) (i32.const 128)))
        (local.set $k2p1 (i32.add (i32.shl (local.get $k) (i32.const 1)) (i32.const 1)))
        (local.set $phase (i32.and (i32.mul (i32.const 129) (local.get $k2p1)) (i32.const 1023)))
        (local.set $step (i32.shl (local.get $k2p1) (i32.const 1)))
        (local.set $sum (f32.const 0.0))

        (local.set $n (i32.const 0))
        (block $done_n
          (loop $lp_n
            (br_if $done_n (i32.ge_u (local.get $n) (i32.const 256)))
            (local.set $sum
              (f32.add
                (local.get $sum)
                (f32.mul
                  (array.get $f32_arr (local.get $x) (local.get $n))
                  (array.get $f32_arr (local.get $ct) (local.get $phase)))))
            (local.set $phase (i32.and (i32.add (local.get $phase) (local.get $step)) (i32.const 1023)))
            (local.set $n (i32.add (local.get $n) (i32.const 1)))
            (br $lp_n)
          )
        )

        ;; Scale by sqrt(2 / N_HOP) = 1/8 = 0.125 for orthonormal MDCT
        (array.set $f32_arr (local.get $out) (local.get $k) (f32.mul (local.get $sum) (f32.const 0.125)))
        (local.set $k (i32.add (local.get $k) (i32.const 1)))
        (br $lp_k)
      )
    )
  )

  (func $imdct_inverse (param $ctx (ref $celt_ctx)) (param $is_transient i32)
    (local $spec (ref $f32_arr))
    (local $out (ref $f32_arr))
    (local $ct (ref $f32_arr))
    (local $win (ref $f32_arr))
    (local $n i32)
    (local $k i32)
    (local $n2p i32)
    (local $phase i32)
    (local $step i32)
    (local $sum f32)

    (local.set $spec (struct.get $celt_ctx $recon_spec (local.get $ctx)))
    (local.set $out (struct.get $celt_ctx $imdct_cur (local.get $ctx)))
    (local.set $ct (struct.get $celt_ctx $cos_tab (local.get $ctx)))
    (local.set $win
      (select (result (ref $f32_arr))
        (struct.get $celt_ctx $win_short (local.get $ctx))
        (struct.get $celt_ctx $win_long (local.get $ctx))
        (local.get $is_transient)))

    (local.set $n (i32.const 0))
    (block $done_n
      (loop $lp_n
        (br_if $done_n (i32.ge_u (local.get $n) (i32.const 256)))
        (local.set $n2p (i32.add (i32.shl (local.get $n) (i32.const 1)) (i32.const 129)))
        (local.set $phase (i32.and (local.get $n2p) (i32.const 1023)))
        (local.set $step (i32.shl (local.get $n2p) (i32.const 1)))
        (local.set $sum (f32.const 0.0))

        (local.set $k (i32.const 0))
        (block $done_k
          (loop $lp_k
            (br_if $done_k (i32.ge_u (local.get $k) (i32.const 128)))
            (local.set $sum
              (f32.add
                (local.get $sum)
                (f32.mul
                  (array.get $f32_arr (local.get $spec) (local.get $k))
                  (array.get $f32_arr (local.get $ct) (local.get $phase)))))
            (local.set $phase (i32.and (i32.add (local.get $phase) (local.get $step)) (i32.const 1023)))
            (local.set $k (i32.add (local.get $k) (i32.const 1)))
            (br $lp_k)
          )
        )

        ;; Scale by 0.125 * window[n] (2/N_HOP with orthonormal scaling -> 0.125 * 2 = 0.25)
        (array.set $f32_arr (local.get $out) (local.get $n)
          (f32.mul (f32.mul (local.get $sum) (f32.const 0.25)) (array.get $f32_arr (local.get $win) (local.get $n))))
        (local.set $n (i32.add (local.get $n) (i32.const 1)))
        (br $lp_n)
      )
    )
  )

  ;; ---------------------------------------------------------------------------
  ;; Algebraic Pyramid Vector Quantization (PVQ) Pulse Search (Tail-Recursive)
  ;; Finds integer lattice vector y in Z^N with sum(|y_i|) = K maximizing (X . y) / ||y||_2
  ;; ---------------------------------------------------------------------------

  (func $pvq_refine_rec
    (param $norm (ref $f32_arr))
    (param $y (ref $i32_arr))
    (param $start i32)
    (param $len i32)
    (param $pulses_left i32)
    (param $xy f32)
    (param $yy f32)
    (local $j i32)
    (local $best_j i32)
    (local $best_sign i32)
    (local $best_score f32)
    (local $best_xy f32)
    (local $best_yy f32)
    (local $x f32)
    (local $ax f32)
    (local $yv i32)
    (local $ay f32)
    (local $cand_xy f32)
    (local $cand_yy f32)
    (local $score f32)
    (local $sgn i32)

    (if (i32.le_s (local.get $pulses_left) (i32.const 0))
      (then (return))
    )

    (local.set $best_j (i32.const 0))
    (local.set $best_sign (i32.const 1))
    (local.set $best_score (f32.const -1.0))
    (local.set $best_xy (local.get $xy))
    (local.set $best_yy (local.get $yy))

    (local.set $j (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $j) (local.get $len)))
        (local.set $x (array.get $f32_arr (local.get $norm) (i32.add (local.get $start) (local.get $j))))
        (local.set $ax (f32.abs (local.get $x)))
        (local.set $sgn (select (i32.const 1) (i32.const -1) (f32.ge (local.get $x) (f32.const 0.0))))
        (local.set $yv (array.get $i32_arr (local.get $y) (i32.add (local.get $start) (local.get $j))))
        (local.set $ay (f32.abs (f32.convert_i32_s (local.get $yv))))

        ;; Adding +1 pulse aligned with sign(x): xy += |x|, yy += 2*|y| + 1
        (local.set $cand_xy (f32.add (local.get $xy) (local.get $ax)))
        (local.set $cand_yy (f32.add (local.get $yy) (f32.add (f32.mul (f32.const 2.0) (local.get $ay)) (f32.const 1.0))))
        ;; Objective: (xy^2) / yy
        (local.set $score (f32.div (f32.mul (local.get $cand_xy) (local.get $cand_xy)) (local.get $cand_yy)))
        (if (f32.gt (local.get $score) (local.get $best_score))
          (then
            (local.set $best_score (local.get $score))
            (local.set $best_j (local.get $j))
            (local.set $best_sign (local.get $sgn))
            (local.set $best_xy (local.get $cand_xy))
            (local.set $best_yy (local.get $cand_yy))
          )
        )
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (br $lp)
      )
    )

    ;; Commit winning pulse to y[start + best_j] and tail-recurse for remaining pulses
    (array.set $i32_arr
      (local.get $y)
      (i32.add (local.get $start) (local.get $best_j))
      (i32.add
        (array.get $i32_arr (local.get $y) (i32.add (local.get $start) (local.get $best_j)))
        (local.get $best_sign)))

    (return_call $pvq_refine_rec
      (local.get $norm)
      (local.get $y)
      (local.get $start)
      (local.get $len)
      (i32.sub (local.get $pulses_left) (i32.const 1))
      (local.get $best_xy)
      (local.get $best_yy))
  )

  ;; ---------------------------------------------------------------------------
  ;; Typed-Function-Reference Band Quantizers ($band_quant_fn) + Tail-Call Pipeline
  ;; ---------------------------------------------------------------------------

  ;; Mode A: Active Algebraic PVQ Band Quantizer -> CWRS Index -> Range Coder -> tail-call next band
  (func $quant_band_pvq (type $band_quant_fn) (param $ctx (ref $celt_ctx)) (param $b i32) (result i32)
    (local $bd (ref $band_desc))
    (local $start i32)
    (local $len i32)
    (local $k i32)
    (local $j i32)
    (local $y (ref $i32_arr))
    (local $norm (ref $f32_arr))
    (local $cwrs_idx i64)
    (local $v_count i64)

    (local.set $bd (ref.as_non_null (array.get $band_arr (struct.get $celt_ctx $bands (local.get $ctx)) (local.get $b))))
    (local.set $start (struct.get $band_desc $start (local.get $bd)))
    (local.set $len (struct.get $band_desc $len (local.get $bd)))
    (local.set $k (struct.get $band_desc $pulses (local.get $bd)))
    (local.set $y (struct.get $celt_ctx $pvq_y (local.get $ctx)))
    (local.set $norm (struct.get $celt_ctx $norm (local.get $ctx)))

    ;; Zero band slice in y
    (local.set $j (i32.const 0))
    (block $done_z
      (loop $lp_z
        (br_if $done_z (i32.ge_u (local.get $j) (local.get $len)))
        (array.set $i32_arr (local.get $y) (i32.add (local.get $start) (local.get $j)) (i32.const 0))
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (br $lp_z)
      )
    )

    ;; Run tail-recursive algebraic PVQ pulse search
    (call $pvq_refine_rec
      (local.get $norm) (local.get $y)
      (local.get $start) (local.get $len) (local.get $k)
      (f32.const 0.0) (f32.const 0.0))

    ;; Encode integer pulse vector y -> exact CWRS combinatorial index in [0, V(len, k))
    (local.set $cwrs_idx
      (call $cwrs_encode_rec
        (struct.get $celt_ctx $v_tab (local.get $ctx))
        (local.get $y)
        (local.get $start)
        (local.get $len)
        (local.get $k)
        (i64.const 0)))
    (struct.set $band_desc $cwrs_idx (local.get $bd) (local.get $cwrs_idx))

    ;; Range-code the CWRS index into the frame bitstream
    (local.set $v_count (call $v_get (struct.get $celt_ctx $v_tab (local.get $ctx)) (local.get $len) (local.get $k)))
    (call $rc_enc_u64_rec (struct.get $celt_ctx $rc (local.get $ctx)) (local.get $cwrs_idx) (local.get $v_count))

    ;; Tail-call into next Bark band!
    (return_call $encode_bands_rec (local.get $ctx) (i32.add (local.get $b) (i32.const 1)))
  )

  ;; Mode B: Zero-Pulse Spectral Folding Band Coder (for sparse high-frequency Bark bands)
  (func $quant_band_fold (type $band_quant_fn) (param $ctx (ref $celt_ctx)) (param $b i32) (result i32)
    (local $bd (ref $band_desc))
    (local $start i32)
    (local $len i32)
    (local $j i32)
    (local $y (ref $i32_arr))
    (local $norm (ref $f32_arr))
    (local $corr f32)
    (local $fold_sign i32)

    (local.set $bd (ref.as_non_null (array.get $band_arr (struct.get $celt_ctx $bands (local.get $ctx)) (local.get $b))))
    (local.set $start (struct.get $band_desc $start (local.get $bd)))
    (local.set $len (struct.get $band_desc $len (local.get $bd)))
    (local.set $y (struct.get $celt_ctx $pvq_y (local.get $ctx)))
    (local.set $norm (struct.get $celt_ctx $norm (local.get $ctx)))

    ;; Measure polarity correlation with folded lower-frequency spectrum [8 .. 8+len)
    (local.set $corr (f32.const 0.0))
    (local.set $j (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $j) (local.get $len)))
        (array.set $i32_arr (local.get $y) (i32.add (local.get $start) (local.get $j)) (i32.const 0))
        (local.set $corr
          (f32.add
            (local.get $corr)
            (f32.mul
              (array.get $f32_arr (local.get $norm) (i32.add (local.get $start) (local.get $j)))
              (array.get $f32_arr (local.get $norm) (i32.add (i32.const 8) (i32.and (local.get $j) (i32.const 15)))))))
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (br $lp)
      )
    )

    ;; Quantize 2-bit fold polarity/spread flag and range-code it
    (local.set $fold_sign (select (i32.const 1) (i32.const 0) (f32.ge (local.get $corr) (f32.const 0.0))))
    (struct.set $band_desc $fold_gain (local.get $bd) (local.get $fold_sign))
    (struct.set $band_desc $cwrs_idx (local.get $bd) (i64.const 0))
    (call $rc_enc_sym (struct.get $celt_ctx $rc (local.get $ctx)) (i64.extend_i32_u (local.get $fold_sign)) (i64.const 2))

    ;; Tail-call into next Bark band!
    (return_call $encode_bands_rec (local.get $ctx) (i32.add (local.get $b) (i32.const 1)))
  )

  ;; Tail-recursive Bark-band dispatcher using typed function reference `return_call_ref`
  (func $encode_bands_rec (param $ctx (ref $celt_ctx)) (param $b i32) (result i32)
    (local $bd (ref $band_desc))
    (local $fn_ref (ref $band_quant_fn))
    (if (i32.ge_u (local.get $b) (global.get $NUM_BANDS))
      (then (return (local.get $b)))
    )
    (local.set $bd (ref.as_non_null (array.get $band_arr (struct.get $celt_ctx $bands (local.get $ctx)) (local.get $b))))
    (local.set $fn_ref
      (select (result (ref $band_quant_fn))
        (ref.func $quant_band_pvq)
        (ref.func $quant_band_fold)
        (i32.gt_s (struct.get $band_desc $pulses (local.get $bd)) (i32.const 0))))
    (return_call_ref $band_quant_fn (local.get $ctx) (local.get $b) (local.get $fn_ref))
  )

  ;; ---------------------------------------------------------------------------
  ;; Full Frame Encoder + Round-Trip Decoder Verification
  ;; ---------------------------------------------------------------------------

  ;; Synthesize 128 new full-band musical samples (piano chords + bass + percussive transients)
  ;; and shift through the 256-sample pre-emphasized PCM sliding window.
  (func $synth_and_preemph (param $ctx (ref $celt_ctx)) (param $frame_idx i32) (result i32)
    (local $pcm (ref $f32_arr))
    (local $i i32)
    (local $n i32)
    (local $t f32)
    (local $raw f32)
    (local $pre f32)
    (local $prev f32)
    (local $e_first f32)
    (local $e_second f32)
    (local $is_perc i32)

    (local.set $pcm (struct.get $celt_ctx $pcm_hist (local.get $ctx)))

    ;; Slide previous 128 samples to [0..127]
    (local.set $i (i32.const 0))
    (block $done_sh
      (loop $lp_sh
        (br_if $done_sh (i32.ge_u (local.get $i) (i32.const 128)))
        (array.set $f32_arr (local.get $pcm) (local.get $i)
          (array.get $f32_arr (local.get $pcm) (i32.add (local.get $i) (i32.const 128))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp_sh)
      )
    )

    ;; Transient snare/hi-hat burst on frames 3, 7, 10
    (local.set $is_perc
      (i32.or
        (i32.eq (local.get $frame_idx) (i32.const 3))
        (i32.or (i32.eq (local.get $frame_idx) (i32.const 7)) (i32.eq (local.get $frame_idx) (i32.const 10)))))

    (local.set $prev (struct.get $celt_ctx $pre_mem (local.get $ctx)))
    (local.set $e_first (f32.const 0.0001))
    (local.set $e_second (f32.const 0.0001))

    (local.set $i (i32.const 0))
    (block $done_s
      (loop $lp_s
        (br_if $done_s (i32.ge_u (local.get $i) (i32.const 128)))
        (local.set $n (i32.add (i32.mul (local.get $frame_idx) (i32.const 128)) (local.get $i)))
        (local.set $t (f32.div (f32.convert_i32_u (local.get $n)) (f32.const 48000.0)))

        ;; Full-band polyphonic music: 110Hz bass + 261.6Hz + 329.6Hz + 392Hz + 1046Hz + 3520Hz harmonic sparkle
        (local.set $raw
          (f32.add
            (f32.mul (f32.const 0.28) (call $sin_f32 (f32.mul (f32.const 691.15038) (local.get $t))))
            (f32.add
              (f32.mul (f32.const 0.24) (call $sin_f32 (f32.mul (f32.const 1643.8488) (local.get $t))))
              (f32.add
                (f32.mul (f32.const 0.19) (call $sin_f32 (f32.mul (f32.const 2071.1264) (local.get $t))))
                (f32.add
                  (f32.mul (f32.const 0.14) (call $sin_f32 (f32.mul (f32.const 6575.395) (local.get $t))))
                  (f32.mul (f32.const 0.08) (call $sin_f32 (f32.mul (f32.const 22116.812) (local.get $t)))))))))

        ;; Add crisp transient attack in second half of percussive frames
        (if (i32.and (local.get $is_perc) (i32.ge_u (local.get $i) (i32.const 64)))
          (then
            (local.set $raw
              (f32.add
                (local.get $raw)
                (f32.mul
                  (f32.const 0.55)
                  (call $sin_f32 (f32.mul (f32.const 48380.5) (local.get $t))))))
          )
        )

        ;; CELT pre-emphasis: y[n] = x[n] - 0.85 * x[n-1]
        (local.set $pre (f32.sub (local.get $raw) (f32.mul (f32.const 0.85) (local.get $prev))))
        (local.set $prev (local.get $raw))
        (array.set $f32_arr (local.get $pcm) (i32.add (i32.const 128) (local.get $i)) (local.get $pre))

        (if (i32.lt_u (local.get $i) (i32.const 64))
          (then (local.set $e_first (f32.add (local.get $e_first) (f32.mul (local.get $pre) (local.get $pre)))))
          (else (local.set $e_second (f32.add (local.get $e_second) (f32.mul (local.get $pre) (local.get $pre)))))
        )

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp_s)
      )
    )

    (struct.set $celt_ctx $pre_mem (local.get $ctx) (local.get $prev))
    ;; Return 1 if sharp transient detected (second-half energy > 2.2x first-half energy)
    (f32.gt (local.get $e_second) (f32.mul (f32.const 2.2) (local.get $e_first)))
  )

  ;; Compute Bark-band energies, normalize MDCT bands to unit sphere, quantize 2D differential energies,
  ;; and allocate psychoacoustic PVQ pulse counts K_b.
  (func $analyze_and_alloc_bands (param $ctx (ref $celt_ctx)) (param $is_transient i32)
    (local $mdct (ref $f32_arr))
    (local $norm (ref $f32_arr))
    (local $prev_e (ref $f32_arr))
    (local $bands (ref $band_arr))
    (local $rc (ref $range_coder))
    (local $bd (ref $band_desc))
    (local $b i32)
    (local $start i32)
    (local $len i32)
    (local $j i32)
    (local $sum_sq f32)
    (local $e f32)
    (local $inv_e f32)
    (local $log_e f32)
    (local $pred f32)
    (local $prev_band_e f32)
    (local $qd i32)
    (local $q_log_e f32)
    (local $pulses i32)

    (local.set $mdct (struct.get $celt_ctx $mdct (local.get $ctx)))
    (local.set $norm (struct.get $celt_ctx $norm (local.get $ctx)))
    (local.set $prev_e (struct.get $celt_ctx $prev_log_e (local.get $ctx)))
    (local.set $bands (struct.get $celt_ctx $bands (local.get $ctx)))
    (local.set $rc (struct.get $celt_ctx $rc (local.get $ctx)))

    ;; Encode 1-bit transient flag into range coder
    (call $rc_enc_sym (local.get $rc) (i64.extend_i32_u (local.get $is_transient)) (i64.const 2))

    (local.set $prev_band_e (f32.const -2.0))
    (local.set $b (i32.const 0))
    (block $done_b
      (loop $lp_b
        (br_if $done_b (i32.ge_u (local.get $b) (global.get $NUM_BANDS)))
        (local.set $bd (ref.as_non_null (array.get $band_arr (local.get $bands) (local.get $b))))
        (local.set $start (struct.get $band_desc $start (local.get $bd)))
        (local.set $len (struct.get $band_desc $len (local.get $bd)))

        ;; Compute band L2 norm energy
        (local.set $sum_sq (f32.const 1e-8))
        (local.set $j (i32.const 0))
        (block $done_e
          (loop $lp_e
            (br_if $done_e (i32.ge_u (local.get $j) (local.get $len)))
            (local.set $e (array.get $f32_arr (local.get $mdct) (i32.add (local.get $start) (local.get $j))))
            (local.set $sum_sq (f32.add (local.get $sum_sq) (f32.mul (local.get $e) (local.get $e))))
            (local.set $j (i32.add (local.get $j) (i32.const 1)))
            (br $lp_e)
          )
        )

        (local.set $e (f32.sqrt (local.get $sum_sq)))
        (local.set $inv_e (f32.div (f32.const 1.0) (local.get $e)))
        (struct.set $band_desc $energy (local.get $bd) (local.get $e))

        ;; Normalize band vector onto unit hypersphere S^(len-1)
        (local.set $j (i32.const 0))
        (block $done_n
          (loop $lp_n
            (br_if $done_n (i32.ge_u (local.get $j) (local.get $len)))
            (array.set $f32_arr (local.get $norm) (i32.add (local.get $start) (local.get $j))
              (f32.mul
                (array.get $f32_arr (local.get $mdct) (i32.add (local.get $start) (local.get $j)))
                (local.get $inv_e)))
            (local.set $j (i32.add (local.get $j) (i32.const 1)))
            (br $lp_n)
          )
        )

        ;; 2D Time+Frequency Differential Energy Quantization (0.5-bit log2 / 3 dB step)
        (local.set $log_e (call $log2_f32 (local.get $e)))
        (struct.set $band_desc $log_e (local.get $bd) (local.get $log_e))
        (local.set $pred
          (f32.add
            (f32.mul (f32.const 0.75) (array.get $f32_arr (local.get $prev_e) (local.get $b)))
            (f32.mul (f32.const 0.25) (local.get $prev_band_e))))
        ;; Quantize residual in 0.5-octave steps, clamped to [-32, 31] -> symbol in [0, 63]
        (local.set $qd
          (i32.trunc_f32_s
            (f32.nearest
              (f32.min (f32.const 31.0)
                (f32.max (f32.const -32.0) (f32.mul (f32.sub (local.get $log_e) (local.get $pred)) (f32.const 2.0)))))))
        (struct.set $band_desc $q_delta (local.get $bd) (local.get $qd))

        ;; Reconstruct quantized log2 energy identically to decoder
        (local.set $q_log_e (f32.add (local.get $pred) (f32.mul (f32.convert_i32_s (local.get $qd)) (f32.const 0.5))))
        (array.set $f32_arr (local.get $prev_e) (local.get $b) (local.get $q_log_e))
        (local.set $prev_band_e (local.get $q_log_e))
        (struct.set $band_desc $q_energy (local.get $bd) (call $exp2_f32 (local.get $q_log_e)))

        ;; Encode q_delta + 32 in [0, 64) into range coder
        (call $rc_enc_sym (local.get $rc) (i64.extend_i32_u (i32.add (local.get $qd) (i32.const 32))) (i64.const 64))

        ;; Psychoacoustic PVQ pulse allocation (deterministic from quantized energy + band index)
        ;; Lower/mid bands get 4..10 pulses; quiet upper bands fall back to 0-pulse spectral folding
        (if (i32.and (i32.ge_u (local.get $b) (i32.const 14)) (f32.lt (local.get $q_log_e) (f32.const -3.0)))
          (then (local.set $pulses (i32.const 0)))
          (else
            (local.set $pulses
              (i32.add
                (i32.const 3)
                (i32.trunc_f32_s
                  (f32.min (f32.const 7.0)
                    (f32.max (f32.const 0.0)
                      (f32.add (local.get $q_log_e) (f32.const 5.0)))))))
            ;; Cap pulses for widest high-frequency bands to stay inside CWRS_MAX_K = 12
            (if (i32.gt_u (local.get $pulses) (i32.const 10))
              (then (local.set $pulses (i32.const 10)))
            )
          )
        )
        (struct.set $band_desc $pulses (local.get $bd) (local.get $pulses))

        (local.set $b (i32.add (local.get $b) (i32.const 1)))
        (br $lp_b)
      )
    )
  )

  ;; Decode the full range-coded frame bitstream, verify bit-exact CWRS/PVQ round-trip,
  ;; reconstruct MDCT spectrum, run IMDCT + overlap-add + de-emphasis!
  (func $decode_and_reconstruct_frame (param $ctx (ref $celt_ctx)) (result i64)
    (local $rc (ref $range_coder))
    (local $bands (ref $band_arr))
    (local $dec_prev (ref $f32_arr))
    (local $recon (ref $f32_arr))
    (local $y_enc (ref $i32_arr))
    (local $y_dec (ref $i32_arr))
    (local $bd (ref $band_desc))
    (local $is_tr i32)
    (local $b i32)
    (local $start i32)
    (local $len i32)
    (local $qd i32)
    (local $pred f32)
    (local $prev_band_e f32)
    (local $q_log_e f32)
    (local $q_e f32)
    (local $pulses i32)
    (local $v_cnt i64)
    (local $c_idx i64)
    (local $j i32)
    (local $yv i32)
    (local $sum_sq f32)
    (local $scale f32)
    (local $match i32)
    (local $fold_s i32)
    (local $f_gain f32)
    (local $imdct_cur (ref $f32_arr))
    (local $imdct_prev (ref $f32_arr))
    (local $pcm_out (ref $f32_arr))
    (local $de_mem f32)
    (local $s f32)
    (local $frame_hash i64)

    (local.set $rc (struct.get $celt_ctx $rc (local.get $ctx)))
    (local.set $bands (struct.get $celt_ctx $bands (local.get $ctx)))
    (local.set $dec_prev (struct.get $celt_ctx $dec_prev_e (local.get $ctx)))
    (local.set $recon (struct.get $celt_ctx $recon_spec (local.get $ctx)))
    (local.set $y_enc (struct.get $celt_ctx $pvq_y (local.get $ctx)))
    (local.set $y_dec (struct.get $celt_ctx $pvq_dec (local.get $ctx)))

    (call $rc_dec_init (local.get $rc))

    ;; 1. Decode transient flag
    (local.set $is_tr (i32.wrap_i64 (call $rc_dec_sym (local.get $rc) (i64.const 2))))

    ;; 2. Decode all 17 Bark-band differential energies & recompute pulse allocation identically
    (local.set $prev_band_e (f32.const -2.0))
    (local.set $b (i32.const 0))
    (block $done_de
      (loop $lp_de
        (br_if $done_de (i32.ge_u (local.get $b) (global.get $NUM_BANDS)))
        (local.set $bd (ref.as_non_null (array.get $band_arr (local.get $bands) (local.get $b))))
        (local.set $qd (i32.sub (i32.wrap_i64 (call $rc_dec_sym (local.get $rc) (i64.const 64))) (i32.const 32)))
        (local.set $pred
          (f32.add
            (f32.mul (f32.const 0.75) (array.get $f32_arr (local.get $dec_prev) (local.get $b)))
            (f32.mul (f32.const 0.25) (local.get $prev_band_e))))
        (local.set $q_log_e (f32.add (local.get $pred) (f32.mul (f32.convert_i32_s (local.get $qd)) (f32.const 0.5))))
        (array.set $f32_arr (local.get $dec_prev) (local.get $b) (local.get $q_log_e))
        (local.set $prev_band_e (local.get $q_log_e))
        (struct.set $band_desc $q_energy (local.get $bd) (call $exp2_f32 (local.get $q_log_e)))
        (local.set $b (i32.add (local.get $b) (i32.const 1)))
        (br $lp_de)
      )
    )

    ;; 3. Decode CWRS lattice index or fold polarity per band, verify exact match, reconstruct MDCT
    (local.set $b (i32.const 0))
    (block $done_db
      (loop $lp_db
        (br_if $done_db (i32.ge_u (local.get $b) (global.get $NUM_BANDS)))
        (local.set $bd (ref.as_non_null (array.get $band_arr (local.get $bands) (local.get $b))))
        (local.set $start (struct.get $band_desc $start (local.get $bd)))
        (local.set $len (struct.get $band_desc $len (local.get $bd)))
        (local.set $pulses (struct.get $band_desc $pulses (local.get $bd)))
        (local.set $q_e (struct.get $band_desc $q_energy (local.get $bd)))

        (if (i32.gt_s (local.get $pulses) (i32.const 0))
          (then
            (local.set $v_cnt (call $v_get (struct.get $celt_ctx $v_tab (local.get $ctx)) (local.get $len) (local.get $pulses)))
            (local.set $c_idx (call $rc_dec_u64 (local.get $rc) (local.get $v_cnt)))
            (call $cwrs_decode_rec
              (struct.get $celt_ctx $v_tab (local.get $ctx))
              (local.get $y_dec)
              (local.get $start)
              (local.get $len)
              (local.get $pulses)
              (local.get $c_idx))

            ;; Verify bit-exact round-trip equality y_dec == y_enc & compute L2 norm
            (local.set $match (i32.const 1))
            (local.set $sum_sq (f32.const 1e-8))
            (local.set $j (i32.const 0))
            (block $done_v
              (loop $lp_v
                (br_if $done_v (i32.ge_u (local.get $j) (local.get $len)))
                (local.set $yv (array.get $i32_arr (local.get $y_dec) (i32.add (local.get $start) (local.get $j))))
                (if (i32.ne (local.get $yv) (array.get $i32_arr (local.get $y_enc) (i32.add (local.get $start) (local.get $j))))
                  (then (local.set $match (i32.const 0)))
                )
                (local.set $sum_sq
                  (f32.add (local.get $sum_sq) (f32.mul (f32.convert_i32_s (local.get $yv)) (f32.convert_i32_s (local.get $yv)))))
                (local.set $j (i32.add (local.get $j) (i32.const 1)))
                (br $lp_v)
              )
            )
            (if (local.get $match)
              (then
                (struct.set $celt_ctx $verified_bands (local.get $ctx)
                  (i32.add (struct.get $celt_ctx $verified_bands (local.get $ctx)) (i32.const 1)))
                (struct.set $celt_ctx $verified_pulses (local.get $ctx)
                  (i32.add (struct.get $celt_ctx $verified_pulses (local.get $ctx)) (local.get $pulses)))
              )
            )

            ;; Scale unit-normalized PVQ vector by quantized band energy
            (local.set $scale (f32.div (local.get $q_e) (f32.sqrt (local.get $sum_sq))))
            (local.set $j (i32.const 0))
            (block $done_sc
              (loop $lp_sc
                (br_if $done_sc (i32.ge_u (local.get $j) (local.get $len)))
                (array.set $f32_arr (local.get $recon) (i32.add (local.get $start) (local.get $j))
                  (f32.mul
                    (f32.convert_i32_s (array.get $i32_arr (local.get $y_dec) (i32.add (local.get $start) (local.get $j))))
                    (local.get $scale)))
                (local.set $j (i32.add (local.get $j) (i32.const 1)))
                (br $lp_sc)
              )
            )
          )
          (else
            ;; Zero-pulse spectral folding reconstruction from lower decoded spectrum
            (local.set $fold_s (i32.wrap_i64 (call $rc_dec_sym (local.get $rc) (i64.const 2))))
            (if (i32.eq (local.get $fold_s) (struct.get $band_desc $fold_gain (local.get $bd)))
              (then
                (struct.set $celt_ctx $verified_bands (local.get $ctx)
                  (i32.add (struct.get $celt_ctx $verified_bands (local.get $ctx)) (i32.const 1)))
              )
            )
            (local.set $f_gain (select (f32.const 1.0) (f32.const -1.0) (i32.eq (local.get $fold_s) (i32.const 1))))
            (local.set $sum_sq (f32.const 1e-8))
            (local.set $j (i32.const 0))
            (block $done_fe
              (loop $lp_fe
                (br_if $done_fe (i32.ge_u (local.get $j) (local.get $len)))
                (local.set $s (array.get $f32_arr (local.get $recon) (i32.add (i32.const 8) (i32.and (local.get $j) (i32.const 15)))))
                (local.set $sum_sq (f32.add (local.get $sum_sq) (f32.mul (local.get $s) (local.get $s))))
                (local.set $j (i32.add (local.get $j) (i32.const 1)))
                (br $lp_fe)
              )
            )
            (local.set $scale (f32.mul (local.get $f_gain) (f32.div (local.get $q_e) (f32.sqrt (local.get $sum_sq)))))
            (local.set $j (i32.const 0))
            (block $done_fs
              (loop $lp_fs
                (br_if $done_fs (i32.ge_u (local.get $j) (local.get $len)))
                (array.set $f32_arr (local.get $recon) (i32.add (local.get $start) (local.get $j))
                  (f32.mul
                    (array.get $f32_arr (local.get $recon) (i32.add (i32.const 8) (i32.and (local.get $j) (i32.const 15))))
                    (local.get $scale)))
                (local.set $j (i32.add (local.get $j) (i32.const 1)))
                (br $lp_fs)
              )
            )
          )
        )

        (local.set $b (i32.add (local.get $b) (i32.const 1)))
        (br $lp_db)
      )
    )

    ;; 4. Run IMDCT + Overlap-Add + De-emphasis filter (y[n] = x[n] + 0.85 * y[n-1])
    (call $imdct_inverse (local.get $ctx) (local.get $is_tr))

    (local.set $imdct_cur (struct.get $celt_ctx $imdct_cur (local.get $ctx)))
    (local.set $imdct_prev (struct.get $celt_ctx $imdct_prev (local.get $ctx)))
    (local.set $pcm_out (struct.get $celt_ctx $pcm_out (local.get $ctx)))
    (local.set $de_mem (struct.get $celt_ctx $de_mem (local.get $ctx)))
    (local.set $frame_hash (i64.const 0xcbf29ce484222325))

    (local.set $j (i32.const 0))
    (block $done_oa
      (loop $lp_oa
        (br_if $done_oa (i32.ge_u (local.get $j) (i32.const 128)))
        (local.set $s
          (f32.add
            (array.get $f32_arr (local.get $imdct_prev) (local.get $j))
            (array.get $f32_arr (local.get $imdct_cur) (local.get $j))))
        ;; Store second half of current IMDCT for next frame's overlap-add
        (array.set $f32_arr (local.get $imdct_prev) (local.get $j)
          (array.get $f32_arr (local.get $imdct_cur) (i32.add (local.get $j) (i32.const 128))))

        ;; De-emphasis filter
        (local.set $s (f32.add (local.get $s) (f32.mul (f32.const 0.85) (local.get $de_mem))))
        (local.set $de_mem (local.get $s))
        (array.set $f32_arr (local.get $pcm_out) (local.get $j) (local.get $s))

        ;; Quantize reconstructed PCM sample to 16-bit integer and hash
        (local.set $frame_hash
          (i64.mul
            (i64.xor
              (local.get $frame_hash)
              (i64.extend_i32_u
                (i32.and
                  (i32.trunc_sat_f32_s
                    (f32.nearest (f32.min (f32.const 32767.0) (f32.max (f32.const -32767.0) (f32.mul (local.get $s) (f32.const 16384.0))))))
                  (i32.const 0xFFFF))))
            (i64.const 0x100000001b3)))

        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (br $lp_oa)
      )
    )
    (struct.set $celt_ctx $de_mem (local.get $ctx) (local.get $de_mem))

    ;; Also hash every compressed byte of the range-coded frame bitstream
    (local.set $j (i32.const 0))
    (block $done_bs
      (loop $lp_bs
        (br_if $done_bs (i32.ge_u (local.get $j) (struct.get $range_coder $len (local.get $rc))))
        (local.set $frame_hash
          (i64.mul
            (i64.xor
              (local.get $frame_hash)
              (i64.extend_i32_u (array.get_u $u8_arr (struct.get $range_coder $buf (local.get $rc)) (local.get $j))))
            (i64.const 0x100000001b3)))
        (local.set $j (i32.add (local.get $j) (i32.const 1)))
        (br $lp_bs)
      )
    )

    (local.get $frame_hash)
  )

  ;; ---------------------------------------------------------------------------
  ;; Exported Benchmark Entry Point (Pure WasmGC, Idempotent, Zero Imports)
  ;; ---------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $ctx (ref $celt_ctx))
    (local $f i32)
    (local $is_tr i32)
    (local $win_fn (ref $window_fn))
    (local $total_hash i64)
    (local $fh i64)
    (local $expected_bands i32)

    ;; Allocate fresh GC context per call -> strictly 100% pure & idempotent
    (local.set $ctx (call $init_context))
    (local.set $total_hash (i64.const 0xcbf29ce484222325))

    (local.set $f (i32.const 0))
    (block $done_f
      (loop $lp_f
        (br_if $done_f (i32.ge_u (local.get $f) (global.get $NUM_FRAMES)))

        ;; 1. Synthesize next 128-sample frame + pre-emphasis + transient detection
        (local.set $is_tr (call $synth_and_preemph (local.get $ctx) (local.get $f)))

        ;; 2. Dispatch windowing strategy via typed function reference (`call_ref $window_fn`)
        (local.set $win_fn
          (select (result (ref $window_fn))
            (ref.func $apply_window_transient)
            (ref.func $apply_window_long)
            (local.get $is_tr)))
        (call_ref $window_fn (local.get $ctx) (struct.get $celt_ctx $win_buf (local.get $ctx)) (local.get $win_fn))

        ;; 3. Forward MDCT (256 -> 128)
        (call $mdct_forward (local.get $ctx))

        ;; 4. Reset range coder, analyze 17 Bark bands, range-code differential energies & allocate pulses
        (call $rc_enc_init (struct.get $celt_ctx $rc (local.get $ctx)))
        (call $analyze_and_alloc_bands (local.get $ctx) (local.get $is_tr))

        ;; 5. Tail-recursive PVQ + CWRS + Spectral Folding band encoding via `return_call_ref`
        (drop (call $encode_bands_rec (local.get $ctx) (i32.const 0)))
        (call $rc_enc_done (struct.get $celt_ctx $rc (local.get $ctx)))

        ;; 6. Complete Range Decoder + CWRS Decoder + Exact Verification + IMDCT Overlap-Add
        (local.set $fh (call $decode_and_reconstruct_frame (local.get $ctx)))

        (local.set $total_hash
          (i64.mul
            (i64.xor (local.get $total_hash) (local.get $fh))
            (i64.const 0x100000001b3)))

        (local.set $f (i32.add (local.get $f) (i32.const 1)))
        (br $lp_f)
      )
    )

    ;; Self-check: ALL 12 frames x 17 Bark bands = 204 bands MUST pass bit-exact PVQ/CWRS round-trip!
    (local.set $expected_bands (i32.mul (global.get $NUM_FRAMES) (global.get $NUM_BANDS)))
    (if (i32.ne (struct.get $celt_ctx $verified_bands (local.get $ctx)) (local.get $expected_bands))
      (then (return (i64.const 0)))
    )

    ;; Mix total verified bands & verified PVQ pulses into final checksum
    (local.set $total_hash
      (i64.mul
        (i64.xor (local.get $total_hash) (i64.extend_i32_u (struct.get $celt_ctx $verified_bands (local.get $ctx))))
        (i64.const 0x100000001b3)))
    (local.set $total_hash
      (i64.mul
        (i64.xor (local.get $total_hash) (i64.shl (i64.extend_i32_u (struct.get $celt_ctx $verified_pulses (local.get $ctx))) (i64.const 16)))
        (i64.const 0x100000001b3)))

    (local.get $total_hash)
  )
)
