(module
  ;; ==========================================================================
  ;; HTJ2K (ISO/IEC 15444-15) FBCOT High-Throughput Block Coder (Wasm 3.0 WAT)
  ;;
  ;; Full multi-subband reversible 5/3 integer lifting DWT + fused HTJ2K
  ;; Cleanup Pass Encoder & Decoder with bit-exact lossless verification:
  ;;   - 2D CDF 5/3 lifting DWT splitting 64x64 tiles into 4 32x32 codeblocks
  ;;     (LL, HL, LH, HH)
  ;;   - 2x2 quad scanning with neighborhood significance context c_q in [0..7]
  ;;     and exponent predictor kappa_q
  ;;   - Forward MagSgn bitstream with JPEG 2000 0xFF bit-stuffing and embedded
  ;;     MSB coding (emb_k / emb_1)
  ;;   - Forward 13-state adaptive MEL run-length coder for zero-context quads
  ;;   - Backward-growing VLC + UVLC bitstream fusing (rho, u_off, emb_k, emb_1)
  ;;     and quad exponent refinements u_q
  ;;   - Complete FBCOT Decoder reconstructing every 32x32 codeblock bit-exactly
  ;;     plus exception-based bitstream fault & mismatch verification
  ;; ==========================================================================

  (rec
    ;; Open base bitstream state
    (type $bitstream (sub (struct
      (field $base i32)
      (field $cap i32)
      (field $pos (mut i32))
      (field $buf (mut i32))
      (field $bits (mut i32))
    )))

    ;; Forward MagSgn stream with JPEG 2000 0xFF bit-stuffing state
    (type $magsgn_stream (sub final $bitstream (struct
      (field $base i32)
      (field $cap i32)
      (field $pos (mut i32))
      (field $buf (mut i32))
      (field $bits (mut i32))
      (field $last_byte (mut i32))
    )))

    ;; Forward 13-state MEL adaptive run-length coder state
    (type $mel_stream (sub final $bitstream (struct
      (field $base i32)
      (field $cap i32)
      (field $pos (mut i32))
      (field $buf (mut i32))
      (field $bits (mut i32))
      (field $k (mut i32))          ;; state index 0..12
      (field $rem (mut i32))        ;; remaining zeros in current run
      (field $run_flag (mut i32))   ;; decoder: 1 if run ends in non-zero quad
    )))

    ;; Backward-growing VLC + UVLC bitstream state
    (type $vlc_stream (sub final $bitstream (struct
      (field $base i32)
      (field $cap i32)
      (field $pos (mut i32))        ;; grows downward from cap-1
      (field $buf (mut i32))
      (field $bits (mut i32))
      (field $end_pos (mut i32))    ;; recorded final position for decoder
    )))

    ;; Decoded/encoded 2x2 quad metadata
    (type $quad_info (struct
      (field $rho (mut i32))        ;; 4-bit significance mask
      (field $ctx (mut i32))        ;; 3-bit neighborhood context 0..7
      (field $kappa (mut i32))      ;; exponent predictor >= 1
      (field $uq (mut i32))         ;; U_q = kappa + u_q
      (field $emb_k (mut i32))      ;; 4-bit embedded known MSB mask
      (field $emb_1 (mut i32))      ;; 4-bit embedded MSB=1 mask
      (field $signs (mut (ref i31)));; packed 4-bit signs + popcount in i31ref
    ))

    ;; Codeblock descriptor (32x32 coefficients = 16x16 quads)
    (type $codeblock (struct
      (field $subband i32)          ;; 0=LL, 1=HL, 2=LH, 3=HH
      (field $src_off i32)
      (field $dst_off i32)
      (field $magsgn_off i32)
      (field $mel_off i32)
      (field $vlc_off i32)
      (field $magsgn_len (mut i32))
      (field $mel_len (mut i32))
      (field $vlc_len (mut i32))
      (field $nz_quads (mut i32))
    ))

    ;; Mutable GC arrays
    (type $i32_arr (array (mut i32)))
    (type $cb_arr (array (mut (ref null $codeblock))))

    ;; Typed function references
    (type $ctx_fn (func (param i32) (param (ref $i32_arr)) (param (ref $i32_arr)) (param i32) (result i32)))
    (type $flush_fn (func (param (ref $bitstream)) (result i32)))
    (type $verify_fn (func (param i32) (param i32) (param i32) (param i32) (param i32) (result i32)))
  )

  ;; ==========================================================================
  ;; Exception Tags (Wasm 3.0 try_table / exnref)
  ;; ==========================================================================
  (tag $bitstream_err (param i32 i32))     ;; (err_code, stream_pos)
  (tag $codec_mismatch_err (param i32 i32));; (coeff_idx, delta)
  (tag $mel_sync_err)                      ;; zero-payload tag for catch_all

  ;; ==========================================================================
  ;; Linear Memory (6 pages = 384 KiB, fixed & reset every invocation)
  ;; ==========================================================================
  (memory $mem 6)

  ;; ==========================================================================
  ;; Extended Constant Expressions (Wasm 3.0)
  ;; ==========================================================================
  (global $TILE_W i32 (i32.const 64))
  (global $TILE_H i32 (i32.const 64))
  (global $CB_W i32 (i32.const 32))
  (global $CB_H i32 (i32.const 32))
  (global $CB_PIXELS i32 (i32.mul (i32.const 32) (i32.const 32)))     ;; 1024
  (global $CB_BYTES i32 (i32.mul (i32.const 1024) (i32.const 4)))    ;; 4096
  (global $QW i32 (i32.const 16))                                    ;; 32/2 quads wide
  (global $QH i32 (i32.const 16))                                    ;; 32/2 quads tall
  (global $QUADS_PER_CB i32 (i32.mul (i32.const 16) (i32.const 16))) ;; 256

  ;; Memory map computed via extended-const
  (global $TILE_OFF i32 (i32.const 0))                               ;; 64*64*4 = 16384 B
  (global $DWT_TMP_OFF i32 (i32.mul (i32.const 4096) (i32.const 4))) ;; 16384 (16384 B)
  (global $SRC_CB_BASE i32 (i32.mul (i32.const 8192) (i32.const 4))) ;; 32768 (4 * 4096 = 16384 B)
  (global $DST_CB_BASE i32 (i32.mul (i32.const 12288) (i32.const 4)));; 49152 (4 * 4096 = 16384 B)
  (global $SEG_BASE i32 (i32.mul (i32.const 64) (i32.const 1024)))   ;; 65536 (bitstream arena)
  ;; Per-codeblock segment capacities: MagSgn 8192 B, MEL 1024 B, VLC 4096 B = 13312 B -> stride 16384 B
  (global $SEG_STRIDE i32 (i32.mul (i32.const 16) (i32.const 1024))) ;; 16384
  (global $MAGSGN_CAP i32 (i32.mul (i32.const 8) (i32.const 1024)))  ;; 8192
  (global $MEL_CAP i32 (i32.const 1024))
  (global $VLC_CAP i32 (i32.mul (i32.const 4) (i32.const 1024)))     ;; 4096
  ;; VLC encode & decode tables in linear memory (starting at 196608)
  ;; 8 contexts * 16 rho symbols:
  ;;   VLC_CODE_OFF: 128 * 4 B (code bits, LSB-first)
  ;;   VLC_LEN_OFF : 128 * 4 B (code length in bits, <= 8)
  ;;   VLC_DEC_OFF : 8 * 256 * 4 B = 8192 B (O(1) decode LUT: (len << 8) | rho)
  (global $VLC_CODE_OFF i32 (i32.mul (i32.const 192) (i32.const 1024))) ;; 196608
  (global $VLC_LEN_OFF i32 (i32.add (i32.mul (i32.const 192) (i32.const 1024)) (i32.const 512))) ;; 197120
  (global $VLC_DEC_OFF i32 (i32.add (i32.mul (i32.const 192) (i32.const 1024)) (i32.const 1024))) ;; 197632

  ;; FNV-1a 32-bit constants
  (global $FNV_OFFSET i32 (i32.add (i32.mul (i32.const 1083068130) (i32.const 2)) (i32.const 1)))
  (global $FNV_PRIME i32 (i32.add (i32.mul (i32.const 4096) (i32.const 4096)) (i32.const 403)))

  ;; ==========================================================================
  ;; Typed Function Reference Tables
  ;; ==========================================================================
  ;; Context calculators: 0 = initial quad-row (qy == 0), 1 = non-initial (qy > 0)
  (table $ctx_tbl 2 (ref null $ctx_fn))
  (elem (table $ctx_tbl) (i32.const 0) (ref null $ctx_fn)
    (ref.func $calc_ctx_init_row)
    (ref.func $calc_ctx_other_row)
  )

  ;; Stream flush handlers: 0 = MagSgn, 1 = MEL, 2 = VLC
  (table $flush_tbl 3 (ref null $flush_fn))
  (elem (table $flush_tbl) (i32.const 0) (ref null $flush_fn)
    (ref.func $magsgn_flush)
    (ref.func $mel_flush)
    (ref.func $vlc_flush)
  )

  (table $verify_tbl 1 funcref)
  (elem (table $verify_tbl) (i32.const 0) func $verify_cb_tail)

  ;; ==========================================================================
  ;; Initialize Canonical Prefix-Free HTJ2K VLC Tables for 8 Contexts
  ;; ==========================================================================
  ;; Each context assigns shorter codes (2-3 bits) to the most likely rho
  ;; patterns for that neighborhood context, and 4-6 bit codes to rarer ones.
  ;; Every context builds a strictly valid complete prefix-free binary tree
  ;; over all 16 symbols (0..15) so O(1) 8-bit table lookup decodes uniquely!
  (func $init_vlc_tables
    (local $ctx i32)
    (local $sym i32)
    (local $rank i32)
    (local $len i32)
    (local $code i32)
    (local $slot i32)
    (local $fill i32)
    (local $step i32)
    (local $order (ref $i32_arr))
    ;; Length profile for 16 ranks summing Kraft inequality to 1.0:
    ;; ranks 0..1: 2 bits (2 * 1/4 = 1/2) -> wait:
    ;; Let's use exact Kraft = 1.0 profile over 16 symbols (max len = 7 <= 8):
    ;; rank 0:     len 2 (1/4 = 16/64)
    ;; rank 1..2:  len 3 (2/8 = 16/64)
    ;; rank 3..6:  len 4 (4/16 = 16/64)
    ;; rank 7..10: len 5 (4/32 = 8/64)
    ;; rank 11..12:len 6 (2/64)
    ;; Wait: 16 + 16 + 16 + 8 + 2 = 58/64, need 6/64 for ranks 13,14,15 ->
    ;; Better exact Kraft = 1.0 over 16 symbols:
    ;; rank 0:      len 2 -> 32/128  (code 00)
    ;; rank 1..2:   len 3 -> 32/128  (codes 010, 011)
    ;; rank 3..5:   len 4 -> 24/128  (codes 1000, 1001, 1010)
    ;; rank 6..9:   len 5 -> 16/128  (codes 10110, 10111, 11000, 11001)
    ;; rank 10..15: len 6 -> 12/128? No: 32+32+24+16 = 104/128, rem 24/128 = 6 * 4/128 -> 6 codes of len 5? No 4/128 = 1/32 (len 5)!
    ;; Check: 1*32 + 2*16 + 3*8 + 10*4? 32+32+24+40 = 128! YES!
    ;; Let's verify Kraft sum for:
    ;;   rank 0      : len 2 (1/4  = 8/32)
    ;;   rank 1..2   : len 3 (2/8  = 8/32)
    ;;   rank 3..5   : len 4 (3/16 = 6/32)
    ;;   rank 6..15  : len 5 (10/32 = 10/32)
    ;; Total = (8 + 8 + 6 + 10) / 32 = 32 / 32 = 1.000 EXACTLY!
    (local $lens (ref $i32_arr))
    (local $codes (ref $i32_arr))

    ;; Canonical prefix-free codes stored LSB-first for direct low-bit extraction!
    ;; Prefix-free MSB codes -> bit-reversed for LSB-first 5-bit table decode:
    ;; Wait: let's construct canonical codes directly in 5-bit LSB-first space:
    ;; For each symbol of length L, its code occupies all 5-bit entries `code | (k << L)`.
    ;; Partition of 0..31 (5-bit space):
    ;;   len 2: code 0b00 (0) -> matches xxxx00 (8 entries: 0,4,8,12,16,20,24,28)
    ;;   len 3: code 0b001 (1) -> matches xx001 (4 entries: 1,9,17,25)
    ;;          code 0b101 (5) -> matches xx101 (4 entries: 5,13,21,29)
    ;;   len 4: code 0b0010 (2) -> matches x0010 (2 entries: 2,18)
    ;;          code 0b0110 (6) -> matches x0110 (2 entries: 6,22)
    ;;          code 0b1010 (10)-> matches x1010 (2 entries: 10,26)
    ;;   len 5: remaining 10 distinct 5-bit codes:
    ;;          0b01110 (14), 0b11110 (30),
    ;;          0b00011 (3),  0b00111 (7),  0b01011 (11), 0b01111 (15),
    ;;          0b10011 (19), 0b10111 (23), 0b11011 (27), 0b11111 (31)
    ;; Check disjointness:
    ;;   low2 == 00: {0,4,8,12,16,20,24,28} -> covered by code 0 (len 2)
    ;;   low2 == 01: {1,5,9,13,17,21,25,29} -> low3==001 {1,9,17,25}, low3==101 {5,13,21,29} -> covered!
    ;;   low2 == 10: {2,6,10,14,18,22,26,30} -> low4==0010 {2,18}, 0110 {6,22}, 1010 {10,26}, len5 {14,30} -> covered!
    ;;   low2 == 11: {3,7,11,15,19,23,27,31} -> all 8 covered by len5!
    ;; 8 + 8 + 8 + 8 = 32 entries, 100% DISJOINT, COMPLETE, PREFIX-FREE!
    (local.set $lens
      (array.new_fixed $i32_arr 16
        (i32.const 2)
        (i32.const 3) (i32.const 3)
        (i32.const 4) (i32.const 4) (i32.const 4)
        (i32.const 5) (i32.const 5) (i32.const 5) (i32.const 5) (i32.const 5)
        (i32.const 5) (i32.const 5) (i32.const 5) (i32.const 5) (i32.const 5)))
    (local.set $codes
      (array.new_fixed $i32_arr 16
        (i32.const 0)
        (i32.const 1) (i32.const 5)
        (i32.const 2) (i32.const 6) (i32.const 10)
        (i32.const 14) (i32.const 30) (i32.const 3) (i32.const 7) (i32.const 11)
        (i32.const 15) (i32.const 19) (i32.const 23) (i32.const 27) (i32.const 31)))

    ;; Base symbol popularity order (rho in 0..15): rotated per context to model
    ;; directional correlation (ctx 0 favors single-bit rhos, ctx 7 favors dense 0xF/0x7/0xE!)
    (local.set $order
      (array.new_fixed $i32_arr 16
        (i32.const 0) (i32.const 1) (i32.const 2) (i32.const 4)
        (i32.const 8) (i32.const 3) (i32.const 5) (i32.const 12)
        (i32.const 10) (i32.const 15) (i32.const 7) (i32.const 11)
        (i32.const 13) (i32.const 14) (i32.const 6) (i32.const 9)))

    (local.set $ctx (i32.const 0))
    (block $c_done
      (loop $c_lp
        (br_if $c_done (i32.ge_u (local.get $ctx) (i32.const 8)))
        (local.set $rank (i32.const 0))
        (block $r_done
          (loop $r_lp
            (br_if $r_done (i32.ge_u (local.get $rank) (i32.const 16)))
            ;; Context-dependent permutation (bijection over 0..15):
            ;; low contexts favor sparse quads; high contexts shift dense quads to top ranks
            (local.set $sym
              (array.get $i32_arr (local.get $order)
                (i32.and (i32.add (local.get $rank) (i32.mul (local.get $ctx) (i32.const 3))) (i32.const 15))))
            (local.set $len (array.get $i32_arr (local.get $lens) (local.get $rank)))
            (local.set $code (array.get $i32_arr (local.get $codes) (local.get $rank)))

            (local.set $slot (i32.shl (i32.add (i32.shl (local.get $ctx) (i32.const 4)) (local.get $sym)) (i32.const 2)))
            (i32.store (i32.add (global.get $VLC_CODE_OFF) (local.get $slot)) (local.get $code))
            (i32.store (i32.add (global.get $VLC_LEN_OFF) (local.get $slot)) (local.get $len))

            ;; Populate O(1) 5-bit decode table (32 entries per context -> stored in 256-entry stride)
            (local.set $step (i32.shl (i32.const 1) (local.get $len)))
            (local.set $fill (local.get $code))
            (block $f_done
              (loop $f_lp
                (br_if $f_done (i32.ge_u (local.get $fill) (i32.const 32)))
                (i32.store
                  (i32.add (global.get $VLC_DEC_OFF)
                    (i32.shl (i32.add (i32.shl (local.get $ctx) (i32.const 5)) (local.get $fill)) (i32.const 2)))
                  (i32.or (i32.shl (local.get $len) (i32.const 8)) (local.get $sym)))
                (local.set $fill (i32.add (local.get $fill) (local.get $step)))
                (br $f_lp)
              )
            )

            (local.set $rank (i32.add (local.get $rank) (i32.const 1)))
            (br $r_lp)
          )
        )
        (local.set $ctx (i32.add (local.get $ctx) (i32.const 1)))
        (br $c_lp)
      )
    )
  )

  ;; ==========================================================================
  ;; Procedural 64x64 Tile + 2D Reversible CDF 5/3 Integer Lifting DWT
  ;; ==========================================================================
  (func $synth_tile (param $seed i32)
    (local $y i32) (local $x i32) (local $rng i32)
    (local $v i32) (local $dx i32) (local $dy i32)
    (local.set $rng (local.get $seed))
    (local.set $y (i32.const 0))
    (block $yd
      (loop $yl
        (br_if $yd (i32.ge_u (local.get $y) (global.get $TILE_H)))
        (local.set $x (i32.const 0))
        (block $xd
          (loop $xl
            (br_if $xd (i32.ge_u (local.get $x) (global.get $TILE_W)))
            ;; Smooth sky/plane base in [-200..+200] (DC-centered 10-bit image)
            (local.set $v
              (i32.sub
                (i32.add (i32.mul (local.get $x) (i32.const 3)) (i32.mul (local.get $y) (i32.const 2)))
                (i32.const 160)))
            ;; Sharp geometric roof/block
            (if (i32.and
                  (i32.and (i32.ge_u (local.get $x) (i32.const 12)) (i32.lt_u (local.get $x) (i32.const 34)))
                  (i32.and (i32.ge_u (local.get $y) (i32.const 10)) (i32.lt_u (local.get $y) (i32.const 42))))
              (then (local.set $v (i32.add (i32.const 180) (i32.and (local.get $x) (i32.const 7)))))
            )
            ;; Textured circle
            (local.set $dx (i32.sub (local.get $x) (i32.const 46)))
            (local.set $dy (i32.sub (local.get $y) (i32.const 28)))
            (if (i32.le_s (i32.add (i32.mul (local.get $dx) (local.get $dx)) (i32.mul (local.get $dy) (local.get $dy))) (i32.const 144))
              (then (local.set $v (i32.sub (i32.const -140) (i32.mul (local.get $dx) (i32.const 2)))))
            )
            ;; Fine high-frequency texture patch in bottom-right
            (if (i32.and (i32.ge_u (local.get $x) (i32.const 38)) (i32.ge_u (local.get $y) (i32.const 44)))
              (then
                (local.set $rng (i32.add (i32.mul (local.get $rng) (i32.const 1664525)) (i32.const 1013904223)))
                (local.set $v (i32.add (local.get $v) (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 16)) (i32.const 63)) (i32.const 32))))
              )
            )
            (i32.store
              (i32.add (global.get $TILE_OFF) (i32.shl (i32.add (i32.mul (local.get $y) (global.get $TILE_W)) (local.get $x)) (i32.const 2)))
              (local.get $v))
            (local.set $x (i32.add (local.get $x) (i32.const 1)))
            (br $xl)
          )
        )
        (local.set $y (i32.add (local.get $y) (i32.const 1)))
        (br $yl)
      )
    )
  )

  ;; 2D CDF 5/3 integer lifting DWT: TILE_OFF (64x64) -> 4 32x32 subbands at SRC_CB_BASE
  (func $dwt53_forward_2d
    (local $y i32) (local $x i32) (local $i i32)
    (local $even0 i32) (local $odd i32) (local $even1 i32)
    (local $d_prev i32) (local $d_curr i32) (local $d i32) (local $s i32)
    (local $row_src i32) (local $row_dst i32)

    ;; Pass 1: Horizontal 5/3 lifting across all 64 rows -> DWT_TMP_OFF (L in 0..31, H in 32..63)
    (local.set $y (i32.const 0))
    (block $h_done
      (loop $h_lp
        (br_if $h_done (i32.ge_u (local.get $y) (global.get $TILE_H)))
        (local.set $row_src (i32.add (global.get $TILE_OFF) (i32.shl (i32.mul (local.get $y) (global.get $TILE_W)) (i32.const 2))))
        (local.set $row_dst (i32.add (global.get $DWT_TMP_OFF) (i32.shl (i32.mul (local.get $y) (global.get $TILE_W)) (i32.const 2))))

        ;; Predict high-pass d[i] = x[2i+1] - ((x[2i] + x[2i+2]) >> 1)
        (local.set $i (i32.const 0))
        (block $hp_done
          (loop $hp_lp
            (br_if $hp_done (i32.ge_u (local.get $i) (i32.const 32)))
            (local.set $even0 (i32.load (i32.add (local.get $row_src) (i32.shl (i32.shl (local.get $i) (i32.const 1)) (i32.const 2)))))
            (local.set $odd (i32.load (i32.add (local.get $row_src) (i32.shl (i32.add (i32.shl (local.get $i) (i32.const 1)) (i32.const 1)) (i32.const 2)))))
            (local.set $even1
              (if (result i32) (i32.lt_u (local.get $i) (i32.const 31))
                (then (i32.load (i32.add (local.get $row_src) (i32.shl (i32.shl (i32.add (local.get $i) (i32.const 1)) (i32.const 1)) (i32.const 2)))))
                (else (local.get $even0))))
            (local.set $d (i32.sub (local.get $odd) (i32.shr_s (i32.add (local.get $even0) (local.get $even1)) (i32.const 1))))
            (i32.store (i32.add (local.get $row_dst) (i32.shl (i32.add (local.get $i) (i32.const 32)) (i32.const 2))) (local.get $d))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $hp_lp)
          )
        )
        ;; Update low-pass s[i] = x[2i] + ((d[i-1] + d[i] + 2) >> 2)
        (local.set $i (i32.const 0))
        (block $hu_done
          (loop $hu_lp
            (br_if $hu_done (i32.ge_u (local.get $i) (i32.const 32)))
            (local.set $even0 (i32.load (i32.add (local.get $row_src) (i32.shl (i32.shl (local.get $i) (i32.const 1)) (i32.const 2)))))
            (local.set $d_curr (i32.load (i32.add (local.get $row_dst) (i32.shl (i32.add (local.get $i) (i32.const 32)) (i32.const 2)))))
            (local.set $d_prev
              (if (result i32) (i32.gt_u (local.get $i) (i32.const 0))
                (then (i32.load (i32.add (local.get $row_dst) (i32.shl (i32.add (local.get $i) (i32.const 31)) (i32.const 2)))))
                (else (local.get $d_curr))))
            (local.set $s (i32.add (local.get $even0) (i32.shr_s (i32.add (i32.add (local.get $d_prev) (local.get $d_curr)) (i32.const 2)) (i32.const 2))))
            (i32.store (i32.add (local.get $row_dst) (i32.shl (local.get $i) (i32.const 2))) (local.get $s))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $hu_lp)
          )
        )
        (local.set $y (i32.add (local.get $y) (i32.const 1)))
        (br $h_lp)
      )
    )

    ;; Pass 2: Vertical 5/3 lifting across all 64 columns -> 4 contiguous 32x32 codeblocks!
    ;; x in 0..31 -> subbands LL (0) and LH (2); x in 32..63 -> subbands HL (1) and HH (3)
    (local.set $x (i32.const 0))
    (block $v_done
      (loop $v_lp
        (br_if $v_done (i32.ge_u (local.get $x) (global.get $TILE_W)))
        ;; Predict vertical high-pass -> store directly into LH (sb=2) or HH (sb=3)
        (local.set $i (i32.const 0))
        (block $vp_done
          (loop $vp_lp
            (br_if $vp_done (i32.ge_u (local.get $i) (i32.const 32)))
            (local.set $even0 (i32.load (i32.add (global.get $DWT_TMP_OFF) (i32.shl (i32.add (i32.mul (i32.shl (local.get $i) (i32.const 1)) (i32.const 64)) (local.get $x)) (i32.const 2)))))
            (local.set $odd (i32.load (i32.add (global.get $DWT_TMP_OFF) (i32.shl (i32.add (i32.mul (i32.add (i32.shl (local.get $i) (i32.const 1)) (i32.const 1)) (i32.const 64)) (local.get $x)) (i32.const 2)))))
            (local.set $even1
              (if (result i32) (i32.lt_u (local.get $i) (i32.const 31))
                (then (i32.load (i32.add (global.get $DWT_TMP_OFF) (i32.shl (i32.add (i32.mul (i32.shl (i32.add (local.get $i) (i32.const 1)) (i32.const 1)) (i32.const 64)) (local.get $x)) (i32.const 2)))))
                (else (local.get $even0))))
            (local.set $d (i32.sub (local.get $odd) (i32.shr_s (i32.add (local.get $even0) (local.get $even1)) (i32.const 1))))
            ;; Deadzone quantize HH/LH slightly (|d| <= 2 -> 0) for realistic sparse MEL zero-quad runs
            (if (i32.and (i32.ge_s (local.get $d) (i32.const -2)) (i32.le_s (local.get $d) (i32.const 2)))
              (then (local.set $d (i32.const 0)))
            )
            (local.set $row_dst
              (i32.add (global.get $SRC_CB_BASE)
                (i32.add
                  (i32.mul (select (i32.const 2) (i32.const 3) (i32.lt_u (local.get $x) (i32.const 32))) (global.get $CB_BYTES))
                  (i32.shl (i32.add (i32.mul (local.get $i) (i32.const 32)) (i32.and (local.get $x) (i32.const 31))) (i32.const 2)))))
            (i32.store (local.get $row_dst) (local.get $d))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $vp_lp)
          )
        )
        ;; Update vertical low-pass -> store directly into LL (sb=0) or HL (sb=1)
        (local.set $i (i32.const 0))
        (block $vu_done
          (loop $vu_lp
            (br_if $vu_done (i32.ge_u (local.get $i) (i32.const 32)))
            (local.set $even0 (i32.load (i32.add (global.get $DWT_TMP_OFF) (i32.shl (i32.add (i32.mul (i32.shl (local.get $i) (i32.const 1)) (i32.const 64)) (local.get $x)) (i32.const 2)))))
            (local.set $row_src
              (i32.add (global.get $SRC_CB_BASE)
                (i32.mul (select (i32.const 2) (i32.const 3) (i32.lt_u (local.get $x) (i32.const 32))) (global.get $CB_BYTES))))
            (local.set $d_curr (i32.load (i32.add (local.get $row_src) (i32.shl (i32.add (i32.mul (local.get $i) (i32.const 32)) (i32.and (local.get $x) (i32.const 31))) (i32.const 2)))))
            (local.set $d_prev
              (if (result i32) (i32.gt_u (local.get $i) (i32.const 0))
                (then (i32.load (i32.add (local.get $row_src) (i32.shl (i32.add (i32.mul (i32.sub (local.get $i) (i32.const 1)) (i32.const 32)) (i32.and (local.get $x) (i32.const 31))) (i32.const 2)))))
                (else (local.get $d_curr))))
            (local.set $s (i32.add (local.get $even0) (i32.shr_s (i32.add (i32.add (local.get $d_prev) (local.get $d_curr)) (i32.const 2)) (i32.const 2))))
            (if (i32.and (i32.ge_u (local.get $x) (i32.const 32))
                  (i32.and (i32.ge_s (local.get $s) (i32.const -2)) (i32.le_s (local.get $s) (i32.const 2))))
              (then (local.set $s (i32.const 0)))
            )
            (local.set $row_dst
              (i32.add (global.get $SRC_CB_BASE)
                (i32.add
                  (i32.mul (select (i32.const 0) (i32.const 1) (i32.lt_u (local.get $x) (i32.const 32))) (global.get $CB_BYTES))
                  (i32.shl (i32.add (i32.mul (local.get $i) (i32.const 32)) (i32.and (local.get $x) (i32.const 31))) (i32.const 2)))))
            (i32.store (local.get $row_dst) (local.get $s))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $vu_lp)
          )
        )
        (local.set $x (i32.add (local.get $x) (i32.const 1)))
        (br $v_lp)
      )
    )
  )

  ;; ==========================================================================
  ;; MagSgn Forward Bitstream (with JPEG 2000 0xFF Bit-Stuffing)
  ;; ==========================================================================
  (func $magsgn_emit_byte (param $ms (ref $magsgn_stream)) (param $b i32)
    (local $pos i32)
    (local.set $pos (struct.get $magsgn_stream $pos (local.get $ms)))
    (@metadata.code.branch_hint "\00")
    (if (i32.ge_u (local.get $pos) (struct.get $magsgn_stream $cap (local.get $ms)))
      (then (throw $bitstream_err (i32.const 1) (local.get $pos)))
    )
    (i32.store8 (i32.add (struct.get $magsgn_stream $base (local.get $ms)) (local.get $pos)) (local.get $b))
    (struct.set $magsgn_stream $pos (local.get $ms) (i32.add (local.get $pos) (i32.const 1)))
    (struct.set $magsgn_stream $last_byte (local.get $ms) (local.get $b))
  )

  (func $magsgn_write_bits (param $ms (ref $magsgn_stream)) (param $val i32) (param $nbits i32)
    (local $buf i32) (local $bits i32) (local $need i32) (local $b i32)
    (if (i32.eqz (local.get $nbits)) (then (return)))
    (local.set $buf (struct.get $magsgn_stream $buf (local.get $ms)))
    (local.set $bits (struct.get $magsgn_stream $bits (local.get $ms)))
    (local.set $buf (i32.or (local.get $buf) (i32.shl (i32.and (local.get $val) (i32.sub (i32.shl (i32.const 1) (local.get $nbits)) (i32.const 1))) (local.get $bits))))
    (local.set $bits (i32.add (local.get $bits) (local.get $nbits)))

    (block $done
      (loop $lp
        ;; JPEG 2000 bit-stuffing: after 0xFF, only 7 data bits fit in the next byte (MSB=0)
        (local.set $need (select (i32.const 7) (i32.const 8) (i32.eq (struct.get $magsgn_stream $last_byte (local.get $ms)) (i32.const 255))))
        (@metadata.code.branch_hint "\01")
        (br_if $done (i32.lt_u (local.get $bits) (local.get $need)))
        (local.set $b (i32.and (local.get $buf) (i32.sub (i32.shl (i32.const 1) (local.get $need)) (i32.const 1))))
        (call $magsgn_emit_byte (local.get $ms) (local.get $b))
        (local.set $buf (i32.shr_u (local.get $buf) (local.get $need)))
        (local.set $bits (i32.sub (local.get $bits) (local.get $need)))
        (br $lp)
      )
    )
    (struct.set $magsgn_stream $buf (local.get $ms) (local.get $buf))
    (struct.set $magsgn_stream $bits (local.get $ms) (local.get $bits))
  )

  (func $magsgn_flush (type $flush_fn) (param $bs (ref $bitstream)) (result i32)
    (local $ms (ref $magsgn_stream))
    (local $bits i32)
    (local.set $ms (ref.cast (ref $magsgn_stream) (local.get $bs)))
    (local.set $bits (struct.get $magsgn_stream $bits (local.get $ms)))
    (if (i32.gt_u (local.get $bits) (i32.const 0))
      (then
        (call $magsgn_emit_byte (local.get $ms) (i32.and (struct.get $magsgn_stream $buf (local.get $ms)) (i32.const 255)))
        (struct.set $magsgn_stream $buf (local.get $ms) (i32.const 0))
        (struct.set $magsgn_stream $bits (local.get $ms) (i32.const 0))
      )
    )
    (struct.get $magsgn_stream $pos (local.get $ms))
  )

  (func $magsgn_read_bits (param $ms (ref $magsgn_stream)) (param $nbits i32) (result i32)
    (local $buf i32) (local $bits i32) (local $pos i32) (local $b i32) (local $avail i32) (local $res i32)
    (if (i32.eqz (local.get $nbits)) (then (return (i32.const 0))))
    (local.set $buf (struct.get $magsgn_stream $buf (local.get $ms)))
    (local.set $bits (struct.get $magsgn_stream $bits (local.get $ms)))
    (block $ready
      (loop $fill
        (@metadata.code.branch_hint "\01")
        (br_if $ready (i32.ge_u (local.get $bits) (local.get $nbits)))
        (local.set $pos (struct.get $magsgn_stream $pos (local.get $ms)))
        (@metadata.code.branch_hint "\00")
        (if (i32.ge_u (local.get $pos) (struct.get $magsgn_stream $cap (local.get $ms)))
          (then (throw $bitstream_err (i32.const 2) (local.get $pos)))
        )
        (local.set $b (i32.load8_u (i32.add (struct.get $magsgn_stream $base (local.get $ms)) (local.get $pos))))
        (struct.set $magsgn_stream $pos (local.get $ms) (i32.add (local.get $pos) (i32.const 1)))
        (local.set $avail (select (i32.const 7) (i32.const 8) (i32.eq (struct.get $magsgn_stream $last_byte (local.get $ms)) (i32.const 255))))
        (struct.set $magsgn_stream $last_byte (local.get $ms) (local.get $b))
        (local.set $buf (i32.or (local.get $buf) (i32.shl (i32.and (local.get $b) (i32.sub (i32.shl (i32.const 1) (local.get $avail)) (i32.const 1))) (local.get $bits))))
        (local.set $bits (i32.add (local.get $bits) (local.get $avail)))
        (br $fill)
      )
    )
    (local.set $res (i32.and (local.get $buf) (i32.sub (i32.shl (i32.const 1) (local.get $nbits)) (i32.const 1))))
    (struct.set $magsgn_stream $buf (local.get $ms) (i32.shr_u (local.get $buf) (local.get $nbits)))
    (struct.set $magsgn_stream $bits (local.get $ms) (i32.sub (local.get $bits) (local.get $nbits)))
    (local.get $res)
  )

  ;; ==========================================================================
  ;; 13-State Adaptive HTJ2K MEL Run-Length Coder (Encoder + Decoder)
  ;; ==========================================================================
  (func $mel_put_bit (param $mel (ref $mel_stream)) (param $bit i32)
    (local $buf i32) (local $bits i32) (local $pos i32)
    (local.set $buf (i32.or (i32.shl (struct.get $mel_stream $buf (local.get $mel)) (i32.const 1)) (i32.and (local.get $bit) (i32.const 1))))
    (local.set $bits (i32.add (struct.get $mel_stream $bits (local.get $mel)) (i32.const 1)))
    (@metadata.code.branch_hint "\00")
    (if (i32.eq (local.get $bits) (i32.const 8))
      (then
        (local.set $pos (struct.get $mel_stream $pos (local.get $mel)))
        (if (i32.ge_u (local.get $pos) (struct.get $mel_stream $cap (local.get $mel)))
          (then (throw $bitstream_err (i32.const 3) (local.get $pos)))
        )
        (i32.store8 (i32.add (struct.get $mel_stream $base (local.get $mel)) (local.get $pos)) (i32.and (local.get $buf) (i32.const 255)))
        (struct.set $mel_stream $pos (local.get $mel) (i32.add (local.get $pos) (i32.const 1)))
        (local.set $buf (i32.const 0))
        (local.set $bits (i32.const 0))
      )
    )
    (struct.set $mel_stream $buf (local.get $mel) (local.get $buf))
    (struct.set $mel_stream $bits (local.get $mel) (local.get $bits))
  )

  (func $mel_get_bit (param $mel (ref $mel_stream)) (result i32)
    (local $bits i32) (local $buf i32) (local $pos i32) (local $bit i32)
    (local.set $bits (struct.get $mel_stream $bits (local.get $mel)))
    (local.set $buf (struct.get $mel_stream $buf (local.get $mel)))
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (local.get $bits))
      (then
        (local.set $pos (struct.get $mel_stream $pos (local.get $mel)))
        (if (i32.ge_u (local.get $pos) (struct.get $mel_stream $cap (local.get $mel)))
          (then (throw $mel_sync_err))
        )
        (local.set $buf (i32.load8_u (i32.add (struct.get $mel_stream $base (local.get $mel)) (local.get $pos))))
        (struct.set $mel_stream $pos (local.get $mel) (i32.add (local.get $pos) (i32.const 1)))
        (local.set $bits (i32.const 8))
      )
    )
    (local.set $bits (i32.sub (local.get $bits) (i32.const 1)))
    (local.set $bit (i32.and (i32.shr_u (local.get $buf) (local.get $bits)) (i32.const 1)))
    (struct.set $mel_stream $buf (local.get $mel) (local.get $buf))
    (struct.set $mel_stream $bits (local.get $mel) (local.get $bits))
    (local.get $bit)
  )

  ;; Encode one MEL event: ev = 0 (zero quad) or ev = 1 (non-zero quad)
  (func $mel_encode_event (param $mel (ref $mel_stream)) (param $mel_e (ref $i32_arr)) (param $ev i32)
    (local $k i32) (local $e i32) (local $t i32) (local $rem i32) (local $run i32) (local $b i32)
    (local.set $k (struct.get $mel_stream $k (local.get $mel)))
    (local.set $e (array.get $i32_arr (local.get $mel_e) (local.get $k)))
    (local.set $t (i32.shl (i32.const 1) (local.get $e)))
    (local.set $rem (struct.get $mel_stream $rem (local.get $mel)))

    (@metadata.code.branch_hint "\01")
    (if (i32.eqz (local.get $ev))
      (then
        ;; Zero quad: decrement run counter; if full run reached, emit '1' & increment state k
        (local.set $rem (i32.sub (local.get $rem) (i32.const 1)))
        (if (i32.eqz (local.get $rem))
          (then
            (call $mel_put_bit (local.get $mel) (i32.const 1))
            (if (i32.lt_u (local.get $k) (i32.const 12))
              (then (local.set $k (i32.add (local.get $k) (i32.const 1))))
            )
            (struct.set $mel_stream $k (local.get $mel) (local.get $k))
            (local.set $rem (i32.shl (i32.const 1) (array.get $i32_arr (local.get $mel_e) (local.get $k))))
          )
        )
        (struct.set $mel_stream $rem (local.get $mel) (local.get $rem))
      )
      (else
        ;; Non-zero quad: emit '0' + e-bit MSB-first count of preceding zeros (t - rem), decrement k
        (local.set $run (i32.sub (local.get $t) (local.get $rem)))
        (call $mel_put_bit (local.get $mel) (i32.const 0))
        (local.set $b (local.get $e))
        (block $rd
          (loop $rl
            (br_if $rd (i32.eqz (local.get $b)))
            (local.set $b (i32.sub (local.get $b) (i32.const 1)))
            (call $mel_put_bit (local.get $mel) (i32.shr_u (local.get $run) (local.get $b)))
            (br $rl)
          )
        )
        (if (i32.gt_u (local.get $k) (i32.const 0))
          (then (local.set $k (i32.sub (local.get $k) (i32.const 1))))
        )
        (struct.set $mel_stream $k (local.get $mel) (local.get $k))
        (struct.set $mel_stream $rem (local.get $mel) (i32.shl (i32.const 1) (array.get $i32_arr (local.get $mel_e) (local.get $k))))
      )
    )
  )

  (func $mel_flush (type $flush_fn) (param $bs (ref $bitstream)) (result i32)
    (local $mel (ref $mel_stream))
    (local $bits i32) (local $pos i32) (local $buf i32)
    (local.set $mel (ref.cast (ref $mel_stream) (local.get $bs)))
    ;; Emit terminating '1' if any partial zero run is pending
    (call $mel_put_bit (local.get $mel) (i32.const 1))
    (local.set $bits (struct.get $mel_stream $bits (local.get $mel)))
    (if (i32.gt_u (local.get $bits) (i32.const 0))
      (then
        (local.set $buf (i32.shl (struct.get $mel_stream $buf (local.get $mel)) (i32.sub (i32.const 8) (local.get $bits))))
        (local.set $pos (struct.get $mel_stream $pos (local.get $mel)))
        (i32.store8 (i32.add (struct.get $mel_stream $base (local.get $mel)) (local.get $pos)) (i32.and (local.get $buf) (i32.const 255)))
        (struct.set $mel_stream $pos (local.get $mel) (i32.add (local.get $pos) (i32.const 1)))
        (struct.set $mel_stream $buf (local.get $mel) (i32.const 0))
        (struct.set $mel_stream $bits (local.get $mel) (i32.const 0))
      )
    )
    (struct.get $mel_stream $pos (local.get $mel))
  )

  ;; Decode one MEL event: returns 0 (zero quad) or 1 (non-zero quad)
  (func $mel_decode_event (param $mel (ref $mel_stream)) (param $mel_e (ref $i32_arr)) (result i32)
    (local $rem i32) (local $flag i32) (local $k i32) (local $e i32) (local $bit i32) (local $run i32) (local $b i32)
    (local.set $rem (struct.get $mel_stream $rem (local.get $mel)))
    (local.set $flag (struct.get $mel_stream $run_flag (local.get $mel)))

    ;; If we have remaining zeros in the active decoded run, consume one
    (@metadata.code.branch_hint "\01")
    (if (i32.gt_s (local.get $rem) (i32.const 0))
      (then
        (struct.set $mel_stream $rem (local.get $mel) (i32.sub (local.get $rem) (i32.const 1)))
        (return (i32.const 0))
      )
    )
    ;; If the run just ended and was terminated by a non-zero event, emit 1 and clear flag
    (if (i32.eq (local.get $flag) (i32.const 1))
      (then
        (struct.set $mel_stream $run_flag (local.get $mel) (i32.const 0))
        (return (i32.const 1))
      )
    )

    ;; Otherwise fetch the next MEL run symbol from the bitstream
    (local.set $k (struct.get $mel_stream $k (local.get $mel)))
    (local.set $e (array.get $i32_arr (local.get $mel_e) (local.get $k)))
    (local.set $bit (call $mel_get_bit (local.get $mel)))
    (if (i32.eq (local.get $bit) (i32.const 1))
      (then
        ;; Full run of 2^e zeros
        (local.set $run (i32.shl (i32.const 1) (local.get $e)))
        (if (i32.lt_u (local.get $k) (i32.const 12))
          (then (local.set $k (i32.add (local.get $k) (i32.const 1))))
        )
        (struct.set $mel_stream $k (local.get $mel) (local.get $k))
        (struct.set $mel_stream $rem (local.get $mel) (i32.sub (local.get $run) (i32.const 1)))
        (struct.set $mel_stream $run_flag (local.get $mel) (i32.const 0))
        (return (i32.const 0))
      )
    )

    ;; Partial run of `run` zeros followed by 1 non-zero quad
    (local.set $run (i32.const 0))
    (local.set $b (local.get $e))
    (block $dd
      (loop $dl
        (br_if $dd (i32.eqz (local.get $b)))
        (local.set $run (i32.or (i32.shl (local.get $run) (i32.const 1)) (call $mel_get_bit (local.get $mel))))
        (local.set $b (i32.sub (local.get $b) (i32.const 1)))
        (br $dl)
      )
    )
    (if (i32.gt_u (local.get $k) (i32.const 0))
      (then (local.set $k (i32.sub (local.get $k) (i32.const 1))))
    )
    (struct.set $mel_stream $k (local.get $mel) (local.get $k))
    (if (i32.eqz (local.get $run))
      (then
        (struct.set $mel_stream $rem (local.get $mel) (i32.const 0))
        (struct.set $mel_stream $run_flag (local.get $mel) (i32.const 0))
        (return (i32.const 1))
      )
    )
    (struct.set $mel_stream $rem (local.get $mel) (i32.sub (local.get $run) (i32.const 1)))
    (struct.set $mel_stream $run_flag (local.get $mel) (i32.const 1))
    (i32.const 0)
  )

  ;; ==========================================================================
  ;; Backward-Growing HTJ2K VLC + UVLC Bitstream (Encoder & Decoder)
  ;; ==========================================================================
  ;; Writes bytes backward from base + cap - 1 downward, matching ISO 15444-15!
  (func $vlc_write_bits (param $vlc (ref $vlc_stream)) (param $val i32) (param $nbits i32)
    (local $buf i32) (local $bits i32) (local $pos i32)
    (if (i32.eqz (local.get $nbits)) (then (return)))
    (local.set $buf (struct.get $vlc_stream $buf (local.get $vlc)))
    (local.set $bits (struct.get $vlc_stream $bits (local.get $vlc)))
    (local.set $buf (i32.or (local.get $buf) (i32.shl (i32.and (local.get $val) (i32.sub (i32.shl (i32.const 1) (local.get $nbits)) (i32.const 1))) (local.get $bits))))
    (local.set $bits (i32.add (local.get $bits) (local.get $nbits)))

    (block $done
      (loop $lp
        (br_if $done (i32.lt_u (local.get $bits) (i32.const 8)))
        (local.set $pos (struct.get $vlc_stream $pos (local.get $vlc)))
        (@metadata.code.branch_hint "\00")
        (if (i32.lt_s (local.get $pos) (i32.const 0))
          (then (throw $bitstream_err (i32.const 4) (local.get $pos)))
        )
        (i32.store8 (i32.add (struct.get $vlc_stream $base (local.get $vlc)) (local.get $pos)) (i32.and (local.get $buf) (i32.const 255)))
        (struct.set $vlc_stream $pos (local.get $vlc) (i32.sub (local.get $pos) (i32.const 1)))
        (local.set $buf (i32.shr_u (local.get $buf) (i32.const 8)))
        (local.set $bits (i32.sub (local.get $bits) (i32.const 8)))
        (br $lp)
      )
    )
    (struct.set $vlc_stream $buf (local.get $vlc) (local.get $buf))
    (struct.set $vlc_stream $bits (local.get $vlc) (local.get $bits))
  )

  (func $vlc_flush (type $flush_fn) (param $bs (ref $bitstream)) (result i32)
    (local $vlc (ref $vlc_stream))
    (local $pos i32) (local $bits i32)
    (local.set $vlc (ref.cast (ref $vlc_stream) (local.get $bs)))
    (local.set $bits (struct.get $vlc_stream $bits (local.get $vlc)))
    (if (i32.gt_u (local.get $bits) (i32.const 0))
      (then
        (local.set $pos (struct.get $vlc_stream $pos (local.get $vlc)))
        (i32.store8 (i32.add (struct.get $vlc_stream $base (local.get $vlc)) (local.get $pos)) (i32.and (struct.get $vlc_stream $buf (local.get $vlc)) (i32.const 255)))
        (struct.set $vlc_stream $pos (local.get $vlc) (i32.sub (local.get $pos) (i32.const 1)))
        (struct.set $vlc_stream $buf (local.get $vlc) (i32.const 0))
        (struct.set $vlc_stream $bits (local.get $vlc) (i32.const 0))
      )
    )
    (local.set $pos (struct.get $vlc_stream $pos (local.get $vlc)))
    (struct.set $vlc_stream $end_pos (local.get $vlc) (local.get $pos))
    ;; Return byte count written backward from cap-1
    (i32.sub (i32.sub (struct.get $vlc_stream $cap (local.get $vlc)) (i32.const 1)) (local.get $pos))
  )

  ;; Ensure at least 16 bits in backward-reading VLC bit buffer
  (func $vlc_refill (param $vlc (ref $vlc_stream))
    (local $buf i32) (local $bits i32) (local $pos i32) (local $end i32) (local $b i32)
    (local.set $buf (struct.get $vlc_stream $buf (local.get $vlc)))
    (local.set $bits (struct.get $vlc_stream $bits (local.get $vlc)))
    (local.set $pos (struct.get $vlc_stream $pos (local.get $vlc)))
    (local.set $end (struct.get $vlc_stream $end_pos (local.get $vlc)))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $bits) (i32.const 16)))
        (if (i32.gt_s (local.get $pos) (local.get $end))
          (then
            (local.set $b (i32.load8_u (i32.add (struct.get $vlc_stream $base (local.get $vlc)) (local.get $pos))))
            (local.set $pos (i32.sub (local.get $pos) (i32.const 1)))
          )
          (else (local.set $b (i32.const 0)))
        )
        (local.set $buf (i32.or (local.get $buf) (i32.shl (local.get $b) (local.get $bits))))
        (local.set $bits (i32.add (local.get $bits) (i32.const 8)))
        (br $lp)
      )
    )
    (struct.set $vlc_stream $buf (local.get $vlc) (local.get $buf))
    (struct.set $vlc_stream $bits (local.get $vlc) (local.get $bits))
    (struct.set $vlc_stream $pos (local.get $vlc) (local.get $pos))
  )

  (func $vlc_read_bits (param $vlc (ref $vlc_stream)) (param $nbits i32) (result i32)
    (local $buf i32) (local $res i32)
    (if (i32.eqz (local.get $nbits)) (then (return (i32.const 0))))
    (call $vlc_refill (local.get $vlc))
    (local.set $buf (struct.get $vlc_stream $buf (local.get $vlc)))
    (local.set $res (i32.and (local.get $buf) (i32.sub (i32.shl (i32.const 1) (local.get $nbits)) (i32.const 1))))
    (struct.set $vlc_stream $buf (local.get $vlc) (i32.shr_u (local.get $buf) (local.get $nbits)))
    (struct.set $vlc_stream $bits (local.get $vlc) (i32.sub (struct.get $vlc_stream $bits (local.get $vlc)) (local.get $nbits)))
    (local.get $res)
  )

  ;; Encode UVLC (unsigned variable-length code for u_q >= 1)
  (func $uvlc_encode (param $vlc (ref $vlc_stream)) (param $u i32)
    (if (i32.eq (local.get $u) (i32.const 1))
      (then (call $vlc_write_bits (local.get $vlc) (i32.const 1) (i32.const 1)) (return))
    )
    (if (i32.eq (local.get $u) (i32.const 2))
      (then (call $vlc_write_bits (local.get $vlc) (i32.const 2) (i32.const 2)) (return)) ;; bits: 0, 1
    )
    (if (i32.le_u (local.get $u) (i32.const 4))
      (then
        (call $vlc_write_bits (local.get $vlc) (i32.const 4) (i32.const 3)) ;; bits: 0, 0, 1
        (call $vlc_write_bits (local.get $vlc) (i32.sub (local.get $u) (i32.const 3)) (i32.const 1))
        (return)
      )
    )
    (if (i32.le_u (local.get $u) (i32.const 8))
      (then
        (call $vlc_write_bits (local.get $vlc) (i32.const 8) (i32.const 4)) ;; bits: 0, 0, 0, 1
        (call $vlc_write_bits (local.get $vlc) (i32.sub (local.get $u) (i32.const 5)) (i32.const 2))
        (return)
      )
    )
    (call $vlc_write_bits (local.get $vlc) (i32.const 0) (i32.const 4))     ;; bits: 0, 0, 0, 0
    (call $vlc_write_bits (local.get $vlc) (i32.sub (local.get $u) (i32.const 9)) (i32.const 5))
  )

  ;; Decode UVLC (returns u_q >= 1)
  (func $uvlc_decode (param $vlc (ref $vlc_stream)) (result i32)
    (if (call $vlc_read_bits (local.get $vlc) (i32.const 1)) (then (return (i32.const 1))))
    (if (call $vlc_read_bits (local.get $vlc) (i32.const 1)) (then (return (i32.const 2))))
    (if (call $vlc_read_bits (local.get $vlc) (i32.const 1))
      (then (return (i32.add (i32.const 3) (call $vlc_read_bits (local.get $vlc) (i32.const 1)))))
    )
    (if (call $vlc_read_bits (local.get $vlc) (i32.const 1))
      (then (return (i32.add (i32.const 5) (call $vlc_read_bits (local.get $vlc) (i32.const 2)))))
    )
    (i32.add (i32.const 9) (call $vlc_read_bits (local.get $vlc) (i32.const 5)))
  )

  ;; ==========================================================================
  ;; HTJ2K Quad Context & Exponent Predictor Helpers (Typed Funcref Targets)
  ;; ==========================================================================
  ;; Initial quad row (qy == 0): 3-bit context from left quad's rho
  (func $calc_ctx_init_row (type $ctx_fn)
    (param $qx i32) (param $prev_rho (ref $i32_arr)) (param $cur_rho (ref $i32_arr)) (param $left_rho i32)
    (result i32)
    (local $b0 i32) (local $b1 i32) (local $b2 i32)
    (local.set $b0 (i32.and (i32.shr_u (local.get $left_rho) (i32.const 2)) (i32.const 1)))
    (local.set $b1 (i32.and (i32.shr_u (local.get $left_rho) (i32.const 3)) (i32.const 1)))
    (local.set $b2 (i32.ne (i32.and (local.get $left_rho) (i32.const 3)) (i32.const 0)))
    (i32.or (local.get $b0) (i32.or (i32.shl (local.get $b1) (i32.const 1)) (i32.shl (local.get $b2) (i32.const 2))))
  )

  ;; Non-initial quad row (qy > 0): 3-bit context from NW, N, NE, W significance
  (func $calc_ctx_other_row (type $ctx_fn)
    (param $qx i32) (param $prev_rho (ref $i32_arr)) (param $cur_rho (ref $i32_arr)) (param $left_rho i32)
    (result i32)
    (local $nw i32) (local $n i32) (local $ne i32)
    (local $bit0 i32) (local $bit1 i32) (local $bit2 i32)
    (local.set $nw (array.get $i32_arr (local.get $prev_rho) (local.get $qx)))
    (local.set $n  (array.get $i32_arr (local.get $prev_rho) (i32.add (local.get $qx) (i32.const 1))))
    (local.set $ne (array.get $i32_arr (local.get $prev_rho) (i32.add (local.get $qx) (i32.const 2))))
    ;; Combine top-row bottom pixels (bits 1 & 3) + left-quad right pixels (bits 2 & 3)
    (local.set $bit0 (i32.ne (i32.and (local.get $left_rho) (i32.const 12)) (i32.const 0)))
    (local.set $bit1 (i32.ne (i32.and (local.get $n) (i32.const 10)) (i32.const 0)))
    (local.set $bit2 (i32.ne (i32.or (i32.and (local.get $nw) (i32.const 8)) (i32.and (local.get $ne) (i32.const 2))) (i32.const 0)))
    (i32.or (local.get $bit0) (i32.or (i32.shl (local.get $bit1) (i32.const 1)) (i32.shl (local.get $bit2) (i32.const 2))))
  )

  ;; Compute bit length of val = mu - 1 (returns minimal U >= 1 such that val < (1 << U))
  (func $val_exp (param $mu i32) (result i32)
    (local $v i32)
    (if (i32.le_u (local.get $mu) (i32.const 2)) (then (return (i32.const 1))))
    (local.set $v (i32.sub (local.get $mu) (i32.const 1)))
    (i32.sub (i32.const 32) (i32.clz (local.get $v)))
  )

  ;; Fast relaxed-SIMD popcount LUT for 4-bit rho in [0..15] using i8x16.relaxed_swizzle
  (func $rho_popcount (param $rho i32) (result i32)
    (local $lut v128)
    (local $idx v128)
    (local $res v128)
    (local.set $lut (v128.const i8x16 0 1 1 2 1 2 2 3 1 2 2 3 2 3 3 4))
    (local.set $idx (i8x16.splat (i32.and (local.get $rho) (i32.const 15))))
    (local.set $res (i8x16.relaxed_swizzle (local.get $lut) (local.get $idx)))
    (i8x16.extract_lane_u 0 (local.get $res))
  )

  ;; Compute exponent predictor kappa_q >= 1 from previous quad row & left quad
  (func $calc_kappa (param $qx i32) (param $qy i32) (param $rho i32) (param $prev_exp (ref $i32_arr)) (param $left_exp i32) (result i32)
    (local $e_max i32) (local $e_top i32) (local $gamma i32) (local $kap i32)
    (if (i32.eqz (local.get $qy)) (then (return (i32.const 1))))
    (local.set $e_top (array.get $i32_arr (local.get $prev_exp) (i32.add (local.get $qx) (i32.const 1))))
    (local.set $e_max (select (local.get $e_top) (local.get $left_exp) (i32.ge_s (local.get $e_top) (local.get $left_exp))))
    (local.set $gamma (i32.gt_u (call $rho_popcount (local.get $rho)) (i32.const 1)))
    (local.set $kap (i32.sub (local.get $e_max) (local.get $gamma)))
    (select (local.get $kap) (i32.const 1) (i32.gt_s (local.get $kap) (i32.const 1)))
  )

  ;; ==========================================================================
  ;; HTJ2K FBCOT Cleanup Pass ENCODER (Tail-Recursive over 256 2x2 Quads)
  ;; ==========================================================================
  (func $encode_quad_tail
    (param $q_idx i32)
    (param $cb (ref $codeblock))
    (param $ms (ref $magsgn_stream))
    (param $mel (ref $mel_stream))
    (param $vlc (ref $vlc_stream))
    (param $mel_e (ref $i32_arr))
    (param $prev_rho (ref $i32_arr))
    (param $cur_rho (ref $i32_arr))
    (param $prev_exp (ref $i32_arr))
    (param $cur_exp (ref $i32_arr))
    (param $qinfo (ref $quad_info))
    (result i32)

    (local $qx i32) (local $qy i32)
    (local $src i32) (local $r0 i32) (local $r1 i32)
    (local $v0 i32) (local $v1 i32) (local $v2 i32) (local $v3 i32)
    (local $v4 v128) (local $neg4 v128) (local $sgn_mask v128) (local $abs4 v128)
    (local $m0 i32) (local $m1 i32) (local $m2 i32) (local $m3 i32)
    (local $s0 i32) (local $s1 i32) (local $s2 i32) (local $s3 i32)
    (local $rho i32) (local $ctx i32) (local $left_rho i32) (local $left_exp i32)
    (local $e0 i32) (local $e1 i32) (local $e2 i32) (local $e3 i32) (local $e_max i32)
    (local $kappa i32) (local $uq_tot i32) (local $u_q i32) (local $u_off i32)
    (local $emb_k i32) (local $emb_1 i32) (local $msb_bit i32)
    (local $slot i32) (local $vc i32) (local $vl i32)
    (local $ctx_fn_ref (ref null $ctx_fn))
    (local $mv i32) (local $mn i32) (local $ek i32)

    (@metadata.code.branch_hint "\00")
    (if (i32.ge_u (local.get $q_idx) (global.get $QUADS_PER_CB))
      (then (return (struct.get $codeblock $nz_quads (local.get $cb))))
    )

    (local.set $qy (i32.shr_u (local.get $q_idx) (i32.const 4)))
    (local.set $qx (i32.and (local.get $q_idx) (i32.const 15)))

    ;; On start of a new quad row, copy cur -> prev via GC array.copy & clear cur
    (if (i32.and (i32.eqz (local.get $qx)) (i32.gt_u (local.get $qy) (i32.const 0)))
      (then
        (array.copy $i32_arr $i32_arr (local.get $prev_rho) (i32.const 0) (local.get $cur_rho) (i32.const 0) (i32.const 18))
        (array.copy $i32_arr $i32_arr (local.get $prev_exp) (i32.const 0) (local.get $cur_exp) (i32.const 0) (i32.const 18))
        (array.fill $i32_arr (local.get $cur_rho) (i32.const 0) (i32.const 0) (i32.const 18))
        (array.fill $i32_arr (local.get $cur_exp) (i32.const 0) (i32.const 0) (i32.const 18))
      )
    )

    ;; Fetch 2x2 quad samples in HTJ2K column-major order:
    ;; n=0: (2*qx, 2*qy), n=1: (2*qx, 2*qy+1), n=2: (2*qx+1, 2*qy), n=3: (2*qx+1, 2*qy+1)
    (local.set $src (struct.get $codeblock $src_off (local.get $cb)))
    (local.set $r0 (i32.add (local.get $src) (i32.shl (i32.add (i32.mul (i32.shl (local.get $qy) (i32.const 1)) (i32.const 32)) (i32.shl (local.get $qx) (i32.const 1))) (i32.const 2))))
    (local.set $r1 (i32.add (local.get $r0) (i32.const 128))) ;; +32*4 bytes (next row)
    (local.set $v0 (i32.load (local.get $r0)))
    (local.set $v1 (i32.load (local.get $r1)))
    (local.set $v2 (i32.load (i32.add (local.get $r0) (i32.const 4))))
    (local.set $v3 (i32.load (i32.add (local.get $r1) (i32.const 4))))

    ;; Relaxed-SIMD branchless sign & magnitude extraction for all 4 quad pixels!
    (local.set $v4 (i32x4.replace_lane 3 (i32x4.replace_lane 2 (i32x4.replace_lane 1 (i32x4.splat (local.get $v0)) (local.get $v1)) (local.get $v2)) (local.get $v3)))
    (local.set $neg4 (i32x4.neg (local.get $v4)))
    (local.set $sgn_mask (i32x4.lt_s (local.get $v4) (i32x4.splat (i32.const 0))))
    (local.set $abs4 (i32x4.relaxed_laneselect (local.get $neg4) (local.get $v4) (local.get $sgn_mask)))

    (local.set $m0 (i32x4.extract_lane 0 (local.get $abs4)))
    (local.set $m1 (i32x4.extract_lane 1 (local.get $abs4)))
    (local.set $m2 (i32x4.extract_lane 2 (local.get $abs4)))
    (local.set $m3 (i32x4.extract_lane 3 (local.get $abs4)))
    (local.set $s0 (i32.lt_s (local.get $v0) (i32.const 0)))
    (local.set $s1 (i32.lt_s (local.get $v1) (i32.const 0)))
    (local.set $s2 (i32.lt_s (local.get $v2) (i32.const 0)))
    (local.set $s3 (i32.lt_s (local.get $v3) (i32.const 0)))

    ;; 4-bit significance pattern rho
    (local.set $rho
      (i32.or (i32.ne (local.get $m0) (i32.const 0))
        (i32.or (i32.shl (i32.ne (local.get $m1) (i32.const 0)) (i32.const 1))
          (i32.or (i32.shl (i32.ne (local.get $m2) (i32.const 0)) (i32.const 2))
                  (i32.shl (i32.ne (local.get $m3) (i32.const 0)) (i32.const 3))))))

    ;; Compute 3-bit neighborhood context via typed call_ref ($ctx_tbl)!
    (local.set $left_rho (array.get $i32_arr (local.get $cur_rho) (local.get $qx)))
    (local.set $left_exp (array.get $i32_arr (local.get $cur_exp) (local.get $qx)))
    (local.set $ctx_fn_ref (table.get $ctx_tbl (i32.ne (local.get $qy) (i32.const 0))))
    (local.set $ctx
      (call_ref $ctx_fn
        (local.get $qx) (local.get $prev_rho) (local.get $cur_rho) (local.get $left_rho)
        (ref.as_non_null (local.get $ctx_fn_ref))))

    ;; Record rho in current row (offset +1 for left padding)
    (array.set $i32_arr (local.get $cur_rho) (i32.add (local.get $qx) (i32.const 1)) (local.get $rho))

    ;; If ctx == 0, MEL coder handles zero/non-zero event!
    (if (i32.eqz (local.get $ctx))
      (then
        (call $mel_encode_event (local.get $mel) (local.get $mel_e) (i32.ne (local.get $rho) (i32.const 0)))
        (@metadata.code.branch_hint "\01")
        (if (i32.eqz (local.get $rho))
          (then
            ;; All-zero quad skipped completely by MEL -> tail-call next quad!
            (array.set $i32_arr (local.get $cur_exp) (i32.add (local.get $qx) (i32.const 1)) (i32.const 0))
            (return_call $encode_quad_tail
              (i32.add (local.get $q_idx) (i32.const 1))
              (local.get $cb) (local.get $ms) (local.get $mel) (local.get $vlc)
              (local.get $mel_e) (local.get $prev_rho) (local.get $cur_rho)
              (local.get $prev_exp) (local.get $cur_exp) (local.get $qinfo))
          )
        )
      )
    )

    ;; Emit VLC symbol for (ctx, rho)
    (local.set $slot (i32.shl (i32.add (i32.shl (local.get $ctx) (i32.const 4)) (local.get $rho)) (i32.const 2)))
    (local.set $vc (i32.load (i32.add (global.get $VLC_CODE_OFF) (local.get $slot))))
    (local.set $vl (i32.load (i32.add (global.get $VLC_LEN_OFF) (local.get $slot))))
    (call $vlc_write_bits (local.get $vlc) (local.get $vc) (local.get $vl))

    ;; If ctx != 0 and rho == 0, no MagSgn / UVLC data needed
    (if (i32.eqz (local.get $rho))
      (then
        (array.set $i32_arr (local.get $cur_exp) (i32.add (local.get $qx) (i32.const 1)) (i32.const 0))
        (return_call $encode_quad_tail
          (i32.add (local.get $q_idx) (i32.const 1))
          (local.get $cb) (local.get $ms) (local.get $mel) (local.get $vlc)
          (local.get $mel_e) (local.get $prev_rho) (local.get $cur_rho)
          (local.get $prev_exp) (local.get $cur_exp) (local.get $qinfo))
      )
    )

    ;; Non-zero quad: compute max exponent E_q, predictor kappa_q, and refinement u_q
    (struct.set $codeblock $nz_quads (local.get $cb) (i32.add (struct.get $codeblock $nz_quads (local.get $cb)) (i32.const 1)))
    (local.set $e0 (select (call $val_exp (local.get $m0)) (i32.const 0) (i32.ne (local.get $m0) (i32.const 0))))
    (local.set $e1 (select (call $val_exp (local.get $m1)) (i32.const 0) (i32.ne (local.get $m1) (i32.const 0))))
    (local.set $e2 (select (call $val_exp (local.get $m2)) (i32.const 0) (i32.ne (local.get $m2) (i32.const 0))))
    (local.set $e3 (select (call $val_exp (local.get $m3)) (i32.const 0) (i32.ne (local.get $m3) (i32.const 0))))
    (local.set $e_max (select (local.get $e0) (local.get $e1) (i32.ge_s (local.get $e0) (local.get $e1))))
    (local.set $e_max (select (local.get $e_max) (local.get $e2) (i32.ge_s (local.get $e_max) (local.get $e2))))
    (local.set $e_max (select (local.get $e_max) (local.get $e3) (i32.ge_s (local.get $e_max) (local.get $e3))))
    (array.set $i32_arr (local.get $cur_exp) (i32.add (local.get $qx) (i32.const 1)) (local.get $e_max))

    (local.set $kappa (call $calc_kappa (local.get $qx) (local.get $qy) (local.get $rho) (local.get $prev_exp) (local.get $left_exp)))
    (local.set $uq_tot (select (local.get $e_max) (local.get $kappa) (i32.ge_s (local.get $e_max) (local.get $kappa))))
    (local.set $u_q (i32.sub (local.get $uq_tot) (local.get $kappa)))
    (local.set $u_off (i32.gt_s (local.get $u_q) (i32.const 0)))

    ;; Embedded MSB optimization (emb_k / emb_1): when u_off == 1, embed the MSB of every
    ;; significant sample whose magnitude reaches bit (U_q - 1) inside VLC to save MagSgn bits!
    (local.set $emb_k (i32.const 0))
    (local.set $emb_1 (i32.const 0))
    (local.set $msb_bit (i32.shl (i32.const 1) (i32.sub (local.get $uq_tot) (i32.const 1))))
    (if (local.get $u_off)
      (then
        (if (i32.ne (local.get $m0) (i32.const 0))
          (then
            (local.set $emb_k (i32.or (local.get $emb_k) (i32.const 1)))
            (if (i32.ne (i32.and (i32.sub (local.get $m0) (i32.const 1)) (local.get $msb_bit)) (i32.const 0))
              (then (local.set $emb_1 (i32.or (local.get $emb_1) (i32.const 1))))
            )
          )
        )
        (if (i32.ne (local.get $m1) (i32.const 0))
          (then
            (local.set $emb_k (i32.or (local.get $emb_k) (i32.const 2)))
            (if (i32.ne (i32.and (i32.sub (local.get $m1) (i32.const 1)) (local.get $msb_bit)) (i32.const 0))
              (then (local.set $emb_1 (i32.or (local.get $emb_1) (i32.const 2))))
            )
          )
        )
        (if (i32.ne (local.get $m2) (i32.const 0))
          (then
            (local.set $emb_k (i32.or (local.get $emb_k) (i32.const 4)))
            (if (i32.ne (i32.and (i32.sub (local.get $m2) (i32.const 1)) (local.get $msb_bit)) (i32.const 0))
              (then (local.set $emb_1 (i32.or (local.get $emb_1) (i32.const 4))))
            )
          )
        )
        (if (i32.ne (local.get $m3) (i32.const 0))
          (then
            (local.set $emb_k (i32.or (local.get $emb_k) (i32.const 8)))
            (if (i32.ne (i32.and (i32.sub (local.get $m3) (i32.const 1)) (local.get $msb_bit)) (i32.const 0))
              (then (local.set $emb_1 (i32.or (local.get $emb_1) (i32.const 8))))
            )
          )
        )
      )
    )

    ;; Record quad metadata into GC struct (with i31ref packed signs)
    (struct.set $quad_info $rho (local.get $qinfo) (local.get $rho))
    (struct.set $quad_info $ctx (local.get $qinfo) (local.get $ctx))
    (struct.set $quad_info $kappa (local.get $qinfo) (local.get $kappa))
    (struct.set $quad_info $uq (local.get $qinfo) (local.get $uq_tot))
    (struct.set $quad_info $emb_k (local.get $qinfo) (local.get $emb_k))
    (struct.set $quad_info $emb_1 (local.get $qinfo) (local.get $emb_1))
    (struct.set $quad_info $signs (local.get $qinfo)
      (ref.i31 (i32.or (local.get $s0) (i32.or (i32.shl (local.get $s1) (i32.const 1))
        (i32.or (i32.shl (local.get $s2) (i32.const 2)) (i32.shl (local.get $s3) (i32.const 3)))))))

    ;; Emit u_off (1 bit) + (if u_off: UVLC(u_q) + emb_1 bits for significant lanes) into VLC
    (call $vlc_write_bits (local.get $vlc) (local.get $u_off) (i32.const 1))
    (if (local.get $u_off)
      (then
        (call $uvlc_encode (local.get $vlc) (local.get $u_q))
        (call $vlc_write_bits (local.get $vlc) (local.get $emb_1) (i32.const 4))
      )
    )

    ;; Emit MagSgn bits for each significant sample n=0..3: sign (1 bit) + (U_q - emb_k_n) mag bits
    (if (i32.ne (local.get $m0) (i32.const 0))
      (then
        (local.set $ek (i32.and (local.get $emb_k) (i32.const 1)))
        (local.set $mn (i32.sub (local.get $uq_tot) (local.get $ek)))
        (local.set $mv (i32.sub (local.get $m0) (i32.const 1)))
        (call $magsgn_write_bits (local.get $ms) (local.get $s0) (i32.const 1))
        (call $magsgn_write_bits (local.get $ms) (local.get $mv) (local.get $mn))
      )
    )
    (if (i32.ne (local.get $m1) (i32.const 0))
      (then
        (local.set $ek (i32.and (i32.shr_u (local.get $emb_k) (i32.const 1)) (i32.const 1)))
        (local.set $mn (i32.sub (local.get $uq_tot) (local.get $ek)))
        (local.set $mv (i32.sub (local.get $m1) (i32.const 1)))
        (call $magsgn_write_bits (local.get $ms) (local.get $s1) (i32.const 1))
        (call $magsgn_write_bits (local.get $ms) (local.get $mv) (local.get $mn))
      )
    )
    (if (i32.ne (local.get $m2) (i32.const 0))
      (then
        (local.set $ek (i32.and (i32.shr_u (local.get $emb_k) (i32.const 2)) (i32.const 1)))
        (local.set $mn (i32.sub (local.get $uq_tot) (local.get $ek)))
        (local.set $mv (i32.sub (local.get $m2) (i32.const 1)))
        (call $magsgn_write_bits (local.get $ms) (local.get $s2) (i32.const 1))
        (call $magsgn_write_bits (local.get $ms) (local.get $mv) (local.get $mn))
      )
    )
    (if (i32.ne (local.get $m3) (i32.const 0))
      (then
        (local.set $ek (i32.and (i32.shr_u (local.get $emb_k) (i32.const 3)) (i32.const 1)))
        (local.set $mn (i32.sub (local.get $uq_tot) (local.get $ek)))
        (local.set $mv (i32.sub (local.get $m3) (i32.const 1)))
        (call $magsgn_write_bits (local.get $ms) (local.get $s3) (i32.const 1))
        (call $magsgn_write_bits (local.get $ms) (local.get $mv) (local.get $mn))
      )
    )

    ;; Tail-recurse to next 2x2 quad!
    (return_call $encode_quad_tail
      (i32.add (local.get $q_idx) (i32.const 1))
      (local.get $cb) (local.get $ms) (local.get $mel) (local.get $vlc)
      (local.get $mel_e) (local.get $prev_rho) (local.get $cur_rho)
      (local.get $prev_exp) (local.get $cur_exp) (local.get $qinfo))
  )

  ;; ==========================================================================
  ;; HTJ2K FBCOT Cleanup Pass DECODER (Tail-Recursive over 256 2x2 Quads)
  ;; ==========================================================================
  (func $decode_sample
    (param $ms (ref $magsgn_stream)) (param $sig i32) (param $uq i32) (param $ek i32) (param $e1 i32)
    (result i32)
    (local $sgn i32) (local $mn i32) (local $lo i32) (local $val i32) (local $mu i32)
    (if (i32.eqz (local.get $sig)) (then (return (i32.const 0))))
    (local.set $sgn (call $magsgn_read_bits (local.get $ms) (i32.const 1)))
    (local.set $mn (i32.sub (local.get $uq) (local.get $ek)))
    (local.set $lo (call $magsgn_read_bits (local.get $ms) (local.get $mn)))
    (local.set $val
      (if (result i32) (local.get $ek)
        (then (i32.or (local.get $lo) (i32.shl (local.get $e1) (i32.sub (local.get $uq) (i32.const 1)))))
        (else (local.get $lo))))
    (local.set $mu (i32.add (local.get $val) (i32.const 1)))
    (select (i32.sub (i32.const 0) (local.get $mu)) (local.get $mu) (local.get $sgn))
  )

  (func $decode_quad_tail
    (param $q_idx i32)
    (param $cb (ref $codeblock))
    (param $ms (ref $magsgn_stream))
    (param $mel (ref $mel_stream))
    (param $vlc (ref $vlc_stream))
    (param $mel_e (ref $i32_arr))
    (param $prev_rho (ref $i32_arr))
    (param $cur_rho (ref $i32_arr))
    (param $prev_exp (ref $i32_arr))
    (param $cur_exp (ref $i32_arr))
    (result i32)

    (local $qx i32) (local $qy i32)
    (local $dst i32) (local $r0 i32) (local $r1 i32)
    (local $left_rho i32) (local $left_exp i32) (local $ctx i32)
    (local $ctx_fn_ref (ref null $ctx_fn))
    (local $mel_ev i32)
    (local $peek5 i32) (local $entry i32) (local $vlen i32) (local $rho i32)
    (local $kappa i32) (local $u_off i32) (local $u_q i32) (local $uq_tot i32)
    (local $emb_k i32) (local $emb_1 i32)
    (local $v0 i32) (local $v1 i32) (local $v2 i32) (local $v3 i32)
    (local $m0 i32) (local $m1 i32) (local $m2 i32) (local $m3 i32)
    (local $e0 i32) (local $e1 i32) (local $e2 i32) (local $e3 i32) (local $e_max i32)

    (@metadata.code.branch_hint "\00")
    (if (i32.ge_u (local.get $q_idx) (global.get $QUADS_PER_CB))
      (then (return (i32.const 256)))
    )

    (local.set $qy (i32.shr_u (local.get $q_idx) (i32.const 4)))
    (local.set $qx (i32.and (local.get $q_idx) (i32.const 15)))

    (if (i32.and (i32.eqz (local.get $qx)) (i32.gt_u (local.get $qy) (i32.const 0)))
      (then
        (array.copy $i32_arr $i32_arr (local.get $prev_rho) (i32.const 0) (local.get $cur_rho) (i32.const 0) (i32.const 18))
        (array.copy $i32_arr $i32_arr (local.get $prev_exp) (i32.const 0) (local.get $cur_exp) (i32.const 0) (i32.const 18))
        (array.fill $i32_arr (local.get $cur_rho) (i32.const 0) (i32.const 0) (i32.const 18))
        (array.fill $i32_arr (local.get $cur_exp) (i32.const 0) (i32.const 0) (i32.const 18))
      )
    )

    (local.set $dst (struct.get $codeblock $dst_off (local.get $cb)))
    (local.set $r0 (i32.add (local.get $dst) (i32.shl (i32.add (i32.mul (i32.shl (local.get $qy) (i32.const 1)) (i32.const 32)) (i32.shl (local.get $qx) (i32.const 1))) (i32.const 2))))
    (local.set $r1 (i32.add (local.get $r0) (i32.const 128)))

    (local.set $left_rho (array.get $i32_arr (local.get $cur_rho) (local.get $qx)))
    (local.set $left_exp (array.get $i32_arr (local.get $cur_exp) (local.get $qx)))
    (local.set $ctx_fn_ref (table.get $ctx_tbl (i32.ne (local.get $qy) (i32.const 0))))
    (local.set $ctx
      (call_ref $ctx_fn
        (local.get $qx) (local.get $prev_rho) (local.get $cur_rho) (local.get $left_rho)
        (ref.as_non_null (local.get $ctx_fn_ref))))

    ;; Check MEL run-length decoder when ctx == 0
    (if (i32.eqz (local.get $ctx))
      (then
        (local.set $mel_ev (call $mel_decode_event (local.get $mel) (local.get $mel_e)))
        (@metadata.code.branch_hint "\01")
        (if (i32.eqz (local.get $mel_ev))
          (then
            (array.set $i32_arr (local.get $cur_rho) (i32.add (local.get $qx) (i32.const 1)) (i32.const 0))
            (array.set $i32_arr (local.get $cur_exp) (i32.add (local.get $qx) (i32.const 1)) (i32.const 0))
            (i32.store (local.get $r0) (i32.const 0))
            (i32.store (local.get $r1) (i32.const 0))
            (i32.store (i32.add (local.get $r0) (i32.const 4)) (i32.const 0))
            (i32.store (i32.add (local.get $r1) (i32.const 4)) (i32.const 0))
            (return_call $decode_quad_tail
              (i32.add (local.get $q_idx) (i32.const 1))
              (local.get $cb) (local.get $ms) (local.get $mel) (local.get $vlc)
              (local.get $mel_e) (local.get $prev_rho) (local.get $cur_rho)
              (local.get $prev_exp) (local.get $cur_exp))
          )
        )
      )
    )

    ;; O(1) VLC table lookup on 5 peeked bits from backward VLC stream
    (call $vlc_refill (local.get $vlc))
    (local.set $peek5 (i32.and (struct.get $vlc_stream $buf (local.get $vlc)) (i32.const 31)))
    (local.set $entry
      (i32.load
        (i32.add (global.get $VLC_DEC_OFF)
          (i32.shl (i32.add (i32.shl (local.get $ctx) (i32.const 5)) (local.get $peek5)) (i32.const 2)))))
    (local.set $vlen (i32.shr_u (local.get $entry) (i32.const 8)))
    (local.set $rho (i32.and (local.get $entry) (i32.const 15)))
    (struct.set $vlc_stream $buf (local.get $vlc) (i32.shr_u (struct.get $vlc_stream $buf (local.get $vlc)) (local.get $vlen)))
    (struct.set $vlc_stream $bits (local.get $vlc) (i32.sub (struct.get $vlc_stream $bits (local.get $vlc)) (local.get $vlen)))

    (array.set $i32_arr (local.get $cur_rho) (i32.add (local.get $qx) (i32.const 1)) (local.get $rho))

    (if (i32.eqz (local.get $rho))
      (then
        (array.set $i32_arr (local.get $cur_exp) (i32.add (local.get $qx) (i32.const 1)) (i32.const 0))
        (i32.store (local.get $r0) (i32.const 0))
        (i32.store (local.get $r1) (i32.const 0))
        (i32.store (i32.add (local.get $r0) (i32.const 4)) (i32.const 0))
        (i32.store (i32.add (local.get $r1) (i32.const 4)) (i32.const 0))
        (return_call $decode_quad_tail
          (i32.add (local.get $q_idx) (i32.const 1))
          (local.get $cb) (local.get $ms) (local.get $mel) (local.get $vlc)
          (local.get $mel_e) (local.get $prev_rho) (local.get $cur_rho)
          (local.get $prev_exp) (local.get $cur_exp))
      )
    )

    ;; Compute exact same kappa_q, read u_off + UVLC + emb_1
    (local.set $kappa (call $calc_kappa (local.get $qx) (local.get $qy) (local.get $rho) (local.get $prev_exp) (local.get $left_exp)))
    (local.set $u_off (call $vlc_read_bits (local.get $vlc) (i32.const 1)))
    (if (local.get $u_off)
      (then
        (local.set $u_q (call $uvlc_decode (local.get $vlc)))
        (local.set $emb_1 (call $vlc_read_bits (local.get $vlc) (i32.const 4)))
        (local.set $emb_k (local.get $rho))
      )
      (else
        (local.set $u_q (i32.const 0))
        (local.set $emb_1 (i32.const 0))
        (local.set $emb_k (i32.const 0))
      )
    )
    (local.set $uq_tot (i32.add (local.get $kappa) (local.get $u_q)))

    ;; Reconstruct all 4 signed samples from MagSgn + embedded MSBs
    (local.set $v0 (call $decode_sample (local.get $ms) (i32.and (local.get $rho) (i32.const 1)) (local.get $uq_tot) (i32.and (local.get $emb_k) (i32.const 1)) (i32.and (local.get $emb_1) (i32.const 1))))
    (local.set $v1 (call $decode_sample (local.get $ms) (i32.and (i32.shr_u (local.get $rho) (i32.const 1)) (i32.const 1)) (local.get $uq_tot) (i32.and (i32.shr_u (local.get $emb_k) (i32.const 1)) (i32.const 1)) (i32.and (i32.shr_u (local.get $emb_1) (i32.const 1)) (i32.const 1))))
    (local.set $v2 (call $decode_sample (local.get $ms) (i32.and (i32.shr_u (local.get $rho) (i32.const 2)) (i32.const 1)) (local.get $uq_tot) (i32.and (i32.shr_u (local.get $emb_k) (i32.const 2)) (i32.const 1)) (i32.and (i32.shr_u (local.get $emb_1) (i32.const 2)) (i32.const 1))))
    (local.set $v3 (call $decode_sample (local.get $ms) (i32.and (i32.shr_u (local.get $rho) (i32.const 3)) (i32.const 1)) (local.get $uq_tot) (i32.and (i32.shr_u (local.get $emb_k) (i32.const 3)) (i32.const 1)) (i32.and (i32.shr_u (local.get $emb_1) (i32.const 3)) (i32.const 1))))

    (i32.store (local.get $r0) (local.get $v0))
    (i32.store (local.get $r1) (local.get $v1))
    (i32.store (i32.add (local.get $r0) (i32.const 4)) (local.get $v2))
    (i32.store (i32.add (local.get $r1) (i32.const 4)) (local.get $v3))

    ;; Update cur_exp with max exponent of reconstructed quad (for next row's kappa)
    (local.set $m0 (select (i32.sub (i32.const 0) (local.get $v0)) (local.get $v0) (i32.lt_s (local.get $v0) (i32.const 0))))
    (local.set $m1 (select (i32.sub (i32.const 0) (local.get $v1)) (local.get $v1) (i32.lt_s (local.get $v1) (i32.const 0))))
    (local.set $m2 (select (i32.sub (i32.const 0) (local.get $v2)) (local.get $v2) (i32.lt_s (local.get $v2) (i32.const 0))))
    (local.set $m3 (select (i32.sub (i32.const 0) (local.get $v3)) (local.get $v3) (i32.lt_s (local.get $v3) (i32.const 0))))
    (local.set $e0 (select (call $val_exp (local.get $m0)) (i32.const 0) (i32.ne (local.get $m0) (i32.const 0))))
    (local.set $e1 (select (call $val_exp (local.get $m1)) (i32.const 0) (i32.ne (local.get $m1) (i32.const 0))))
    (local.set $e2 (select (call $val_exp (local.get $m2)) (i32.const 0) (i32.ne (local.get $m2) (i32.const 0))))
    (local.set $e3 (select (call $val_exp (local.get $m3)) (i32.const 0) (i32.ne (local.get $m3) (i32.const 0))))
    (local.set $e_max (select (local.get $e0) (local.get $e1) (i32.ge_s (local.get $e0) (local.get $e1))))
    (local.set $e_max (select (local.get $e_max) (local.get $e2) (i32.ge_s (local.get $e_max) (local.get $e2))))
    (local.set $e_max (select (local.get $e_max) (local.get $e3) (i32.ge_s (local.get $e_max) (local.get $e3))))
    (array.set $i32_arr (local.get $cur_exp) (i32.add (local.get $qx) (i32.const 1)) (local.get $e_max))

    (return_call $decode_quad_tail
      (i32.add (local.get $q_idx) (i32.const 1))
      (local.get $cb) (local.get $ms) (local.get $mel) (local.get $vlc)
      (local.get $mel_e) (local.get $prev_rho) (local.get $cur_rho)
      (local.get $prev_exp) (local.get $cur_exp))
  )

  ;; ==========================================================================
  ;; Lossless Round-Trip Verification (Tail-Recursive via return_call_indirect)
  ;; Throws $codec_mismatch_err on ANY coefficient discrepancy!
  ;; ==========================================================================
  (func $verify_cb_tail (type $verify_fn)
    (param $idx i32) (param $len i32) (param $src_off i32) (param $dst_off i32) (param $acc i32)
    (result i32)
    (local $a i32) (local $b i32) (local $next i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.ge_u (local.get $idx) (local.get $len))
      (then (return (local.get $acc)))
    )
    (local.set $a (i32.load (i32.add (local.get $src_off) (i32.shl (local.get $idx) (i32.const 2)))))
    (local.set $b (i32.load (i32.add (local.get $dst_off) (i32.shl (local.get $idx) (i32.const 2)))))
    (@metadata.code.branch_hint "\00")
    (if (i32.ne (local.get $a) (local.get $b))
      (then (throw $codec_mismatch_err (local.get $idx) (i32.sub (local.get $a) (local.get $b))))
    )
    (local.set $next (i32.mul (i32.xor (local.get $acc) (local.get $b)) (global.get $FNV_PRIME)))
    (return_call_indirect $verify_tbl (type $verify_fn)
      (i32.add (local.get $idx) (i32.const 1))
      (local.get $len) (local.get $src_off) (local.get $dst_off) (local.get $next)
      (i32.const 0))
  )

  ;; Relaxed-SIMD dot-product energy digest over packed bitstream bytes (strictly [0..127] weights)
  (func $stream_energy_digest (param $base i32) (param $len i32) (result i32)
    (local $i i32) (local $acc v128) (local $wt v128) (local $chunk v128) (local $sum i32)
    (local.set $wt (v128.const i8x16 3 5 7 11 13 17 19 23 29 31 37 41 43 47 53 59))
    (local.set $acc (i32x4.splat (i32.const 0)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.gt_u (i32.add (local.get $i) (i32.const 16)) (local.get $len)))
        ;; Load 16 stream bytes; wt lanes are strictly in [3, 59] <= 127 (deterministic i7x16 domain!)
        (local.set $chunk (v128.load (i32.add (local.get $base) (local.get $i))))
        (local.set $acc (i32x4.relaxed_dot_i8x16_i7x16_add_s (local.get $chunk) (local.get $wt) (local.get $acc)))
        (local.set $i (i32.add (local.get $i) (i32.const 16)))
        (br $lp)
      )
    )
    (local.set $sum
      (i32.add
        (i32.add (i32x4.extract_lane 0 (local.get $acc)) (i32x4.extract_lane 1 (local.get $acc)))
        (i32.add (i32x4.extract_lane 2 (local.get $acc)) (i32x4.extract_lane 3 (local.get $acc)))))
    ;; Hash any tail bytes < 16
    (block $td
      (loop $tl
        (br_if $td (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $sum (i32.mul (i32.xor (local.get $sum) (i32.load8_u (i32.add (local.get $base) (local.get $i)))) (global.get $FNV_PRIME)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $tl)
      )
    )
    (local.get $sum)
  )

  ;; Helper exercising catch_ref + throw_ref on truncated MEL/MagSgn bitstream probe
  (func $probe_truncated_stream (param $mel_e (ref $i32_arr)) (result i32)
    (local $bad_ms (ref $magsgn_stream))
    (local $bad_mel (ref $mel_stream))
    (local $ex exnref)
    (local $code i32) (local $pos i32)
    (local $res i32)

    ;; Probe 1: MagSgn reader past zero-capacity buffer -> $bitstream_err rethrown via catch_ref+throw_ref
    (local.set $bad_ms (struct.new $magsgn_stream (global.get $SEG_BASE) (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0)))
    (block $after1
      (block $outer1 (result i32 i32)
        (try_table (catch $bitstream_err $outer1)
          (block $inner1 (result i32 i32 exnref)
            (try_table (catch_ref $bitstream_err $inner1)
              (drop (call $magsgn_read_bits (local.get $bad_ms) (i32.const 8)))
              (br $after1)
            )
            (unreachable)
          )
          (local.set $ex)
          (local.set $pos)
          (local.set $code)
          (throw_ref (local.get $ex))
        )
        (unreachable)
      )
      (local.set $pos)
      (local.set $code)
      (local.set $res (i32.add (i32.mul (local.get $code) (i32.const 997)) (local.get $pos)))
    )

    ;; Probe 2: MEL reader past zero-capacity buffer -> $mel_sync_err caught by catch_all!
    (local.set $bad_mel (struct.new $mel_stream (global.get $SEG_BASE) (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0)))
    (block $after2
      (block $on_any
        (try_table (catch_all $on_any)
          (drop (call $mel_decode_event (local.get $bad_mel) (local.get $mel_e)))
          (br $after2)
        )
      )
      (local.set $res (i32.xor (local.get $res) (i32.const 0x5A5A)))
    )
    (local.get $res)
  )

  ;; ==========================================================================
  ;; Encode + Decode + Losslessly Verify One 32x32 HTJ2K Codeblock
  ;; ==========================================================================
  (func $process_codeblock
    (param $cb (ref $codeblock)) (param $mel_e (ref $i32_arr))
    (param $prev_rho (ref $i32_arr)) (param $cur_rho (ref $i32_arr))
    (param $prev_exp (ref $i32_arr)) (param $cur_exp (ref $i32_arr))
    (param $qinfo (ref $quad_info))
    (result i32)

    (local $ms (ref $magsgn_stream))
    (local $mel (ref $mel_stream))
    (local $vlc (ref $vlc_stream))
    (local $ms_len i32) (local $mel_len i32) (local $vlc_len i32)
    (local $vlc_end i32)
    (local $h i32)

    ;; Zero destination codeblock & bitstream arena via bulk memory.fill
    (memory.fill (struct.get $codeblock $dst_off (local.get $cb)) (i32.const 0) (global.get $CB_BYTES))
    (memory.fill (struct.get $codeblock $magsgn_off (local.get $cb)) (i32.const 0) (global.get $SEG_STRIDE))
    (struct.set $codeblock $nz_quads (local.get $cb) (i32.const 0))

    ;; Reset row context GC arrays
    (array.fill $i32_arr (local.get $prev_rho) (i32.const 0) (i32.const 0) (i32.const 18))
    (array.fill $i32_arr (local.get $cur_rho)  (i32.const 0) (i32.const 0) (i32.const 18))
    (array.fill $i32_arr (local.get $prev_exp) (i32.const 0) (i32.const 0) (i32.const 18))
    (array.fill $i32_arr (local.get $cur_exp)  (i32.const 0) (i32.const 0) (i32.const 18))

    ;; Create encoder GC stream structs
    (local.set $ms (struct.new $magsgn_stream (struct.get $codeblock $magsgn_off (local.get $cb)) (global.get $MAGSGN_CAP) (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0)))
    (local.set $mel (struct.new $mel_stream (struct.get $codeblock $mel_off (local.get $cb)) (global.get $MEL_CAP) (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 1) (i32.const 0)))
    (local.set $vlc (struct.new $vlc_stream (struct.get $codeblock $vlc_off (local.get $cb)) (global.get $VLC_CAP) (i32.sub (global.get $VLC_CAP) (i32.const 1)) (i32.const 0) (i32.const 0) (i32.const 0)))

    ;; Encode all 256 2x2 quads
    (drop (call $encode_quad_tail (i32.const 0) (local.get $cb) (local.get $ms) (local.get $mel) (local.get $vlc)
      (local.get $mel_e) (local.get $prev_rho) (local.get $cur_rho) (local.get $prev_exp) (local.get $cur_exp) (local.get $qinfo)))

    ;; Flush all 3 bitstreams via polymorphic typed call_ref ($flush_tbl)!
    (local.set $ms_len  (call_ref $flush_fn (local.get $ms)  (ref.as_non_null (table.get $flush_tbl (i32.const 0)))))
    (local.set $mel_len (call_ref $flush_fn (local.get $mel) (ref.as_non_null (table.get $flush_tbl (i32.const 1)))))
    (local.set $vlc_len (call_ref $flush_fn (local.get $vlc) (ref.as_non_null (table.get $flush_tbl (i32.const 2)))))
    (local.set $vlc_end (struct.get $vlc_stream $end_pos (local.get $vlc)))

    (struct.set $codeblock $magsgn_len (local.get $cb) (local.get $ms_len))
    (struct.set $codeblock $mel_len    (local.get $cb) (local.get $mel_len))
    (struct.set $codeblock $vlc_len    (local.get $cb) (local.get $vlc_len))

    ;; Reset row context GC arrays & instantiate decoder stream structs
    (array.fill $i32_arr (local.get $prev_rho) (i32.const 0) (i32.const 0) (i32.const 18))
    (array.fill $i32_arr (local.get $cur_rho)  (i32.const 0) (i32.const 0) (i32.const 18))
    (array.fill $i32_arr (local.get $prev_exp) (i32.const 0) (i32.const 0) (i32.const 18))
    (array.fill $i32_arr (local.get $cur_exp)  (i32.const 0) (i32.const 0) (i32.const 18))

    (local.set $ms (struct.new $magsgn_stream (struct.get $codeblock $magsgn_off (local.get $cb)) (i32.add (local.get $ms_len) (i32.const 4)) (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0)))
    (local.set $mel (struct.new $mel_stream (struct.get $codeblock $mel_off (local.get $cb)) (i32.add (local.get $mel_len) (i32.const 4)) (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0)))
    (local.set $vlc (struct.new $vlc_stream (struct.get $codeblock $vlc_off (local.get $cb)) (global.get $VLC_CAP) (i32.sub (global.get $VLC_CAP) (i32.const 1)) (i32.const 0) (i32.const 0) (local.get $vlc_end)))

    ;; Decode all 256 2x2 quads
    (drop (call $decode_quad_tail (i32.const 0) (local.get $cb) (local.get $ms) (local.get $mel) (local.get $vlc)
      (local.get $mel_e) (local.get $prev_rho) (local.get $cur_rho) (local.get $prev_exp) (local.get $cur_exp)))

    ;; Strictly verify bit-exact reconstruction of all 1024 coefficients via tail-call!
    (local.set $h
      (call $verify_cb_tail (i32.const 0) (global.get $CB_PIXELS)
        (struct.get $codeblock $src_off (local.get $cb))
        (struct.get $codeblock $dst_off (local.get $cb))
        (global.get $FNV_OFFSET)))

    ;; Mix compressed stream lengths & relaxed-SIMD bitstream energy digests into hash
    (local.set $h (i32.xor (local.get $h) (call $stream_energy_digest (struct.get $codeblock $magsgn_off (local.get $cb)) (local.get $ms_len))))
    (local.set $h (i32.mul (i32.xor (local.get $h) (call $stream_energy_digest (struct.get $codeblock $mel_off (local.get $cb)) (local.get $mel_len))) (global.get $FNV_PRIME)))
    (local.set $h (i32.mul (i32.xor (local.get $h) (call $stream_energy_digest (i32.add (struct.get $codeblock $vlc_off (local.get $cb)) (i32.add (local.get $vlc_end) (i32.const 1))) (local.get $vlc_len))) (global.get $FNV_PRIME)))
    (local.set $h (i32.mul (i32.xor (local.get $h) (i32.add (i32.add (local.get $ms_len) (i32.shl (local.get $mel_len) (i32.const 12))) (i32.shl (local.get $vlc_len) (i32.const 20)))) (global.get $FNV_PRIME)))
    (i32.xor (local.get $h) (i31.get_s (struct.get $quad_info $signs (local.get $qinfo))))
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure, Zero-Import, Idempotent)
  ;; ==========================================================================
  (func (export "benchmark") (result i32)
    (local $mel_e (ref $i32_arr))
    (local $prev_rho (ref $i32_arr))
    (local $cur_rho (ref $i32_arr))
    (local $prev_exp (ref $i32_arr))
    (local $cur_exp (ref $i32_arr))
    (local $qinfo (ref $quad_info))
    (local $cbs (ref $cb_arr))
    (local $cb (ref $codeblock))
    (local $tile i32) (local $sb i32) (local $seg_off i32)
    (local $acc i32)

    ;; Authentic ISO/IEC 15444-15 13-state MEL exponent table
    (local.set $mel_e
      (array.new_fixed $i32_arr 13
        (i32.const 0) (i32.const 0) (i32.const 0)
        (i32.const 1) (i32.const 1) (i32.const 1)
        (i32.const 2) (i32.const 2) (i32.const 2)
        (i32.const 3) (i32.const 3) (i32.const 4) (i32.const 5)))

    (local.set $prev_rho (array.new $i32_arr (i32.const 0) (i32.const 18)))
    (local.set $cur_rho  (array.new $i32_arr (i32.const 0) (i32.const 18)))
    (local.set $prev_exp (array.new $i32_arr (i32.const 0) (i32.const 18)))
    (local.set $cur_exp  (array.new $i32_arr (i32.const 0) (i32.const 18)))
    (local.set $qinfo (struct.new $quad_info (i32.const 0) (i32.const 0) (i32.const 1) (i32.const 1) (i32.const 0) (i32.const 0) (ref.i31 (i32.const 0))))

    ;; Initialize canonical prefix-free HTJ2K VLC tables
    (call $init_vlc_tables)

    ;; Allocate 4 GC codeblock descriptors (LL, HL, LH, HH)
    (local.set $cbs (array.new $cb_arr (ref.null $codeblock) (i32.const 4)))
    (local.set $sb (i32.const 0))
    (block $cb_init_done
      (loop $cb_init_lp
        (br_if $cb_init_done (i32.ge_u (local.get $sb) (i32.const 4)))
        (local.set $seg_off (i32.add (global.get $SEG_BASE) (i32.mul (local.get $sb) (global.get $SEG_STRIDE))))
        (array.set $cb_arr (local.get $cbs) (local.get $sb)
          (struct.new $codeblock
            (local.get $sb)
            (i32.add (global.get $SRC_CB_BASE) (i32.mul (local.get $sb) (global.get $CB_BYTES)))
            (i32.add (global.get $DST_CB_BASE) (i32.mul (local.get $sb) (global.get $CB_BYTES)))
            (local.get $seg_off)
            (i32.add (local.get $seg_off) (global.get $MAGSGN_CAP))
            (i32.add (local.get $seg_off) (i32.add (global.get $MAGSGN_CAP) (global.get $MEL_CAP)))
            (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0)))
        (local.set $sb (i32.add (local.get $sb) (i32.const 1)))
        (br $cb_init_lp)
      )
    )

    (local.set $acc (global.get $FNV_OFFSET))

    ;; Run 4 full 64x64 tiles (= 16 32x32 codeblocks = 4096 2x2 quads encoded, decoded & verified!)
    (local.set $tile (i32.const 0))
    (block $t_done
      (loop $t_lp
        (br_if $t_done (i32.ge_u (local.get $tile) (i32.const 4)))
        (call $synth_tile (i32.add (i32.const 0x2468ACE1) (i32.mul (local.get $tile) (i32.const 104729))))
        (call $dwt53_forward_2d)

        (local.set $sb (i32.const 0))
        (block $sb_done
          (loop $sb_lp
            (br_if $sb_done (i32.ge_u (local.get $sb) (i32.const 4)))
            (local.set $cb (ref.as_non_null (array.get $cb_arr (local.get $cbs) (local.get $sb))))
            (local.set $acc
              (i32.mul
                (i32.xor (local.get $acc)
                  (call $process_codeblock (local.get $cb) (local.get $mel_e)
                    (local.get $prev_rho) (local.get $cur_rho) (local.get $prev_exp) (local.get $cur_exp) (local.get $qinfo)))
                (global.get $FNV_PRIME)))
            (local.set $sb (i32.add (local.get $sb) (i32.const 1)))
            (br $sb_lp)
          )
        )

        (local.set $tile (i32.add (local.get $tile) (i32.const 1)))
        (br $t_lp)
      )
    )

    ;; Exercise bitstream exception recovery probes (try_table + catch_ref + throw_ref + catch_all)
    (i32.xor (local.get $acc) (call $probe_truncated_stream (local.get $mel_e)))
  )
)
