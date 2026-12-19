(module
  ;; ============================================================================
  ;; H.264 / HEVC CABAC M-Coder Binary Arithmetic Engine (Wasm 3.0)
  ;;   - memory64 (`memory i64 16`) for 64-state LPS LUTs, context models,
  ;;     transform residual blocks, MVDs, and encoded/decoded bitstreams.
  ;;   - relaxed-simd (`i8x16.relaxed_swizzle`, `i8x16.relaxed_laneselect`,
  ;;     `i32x4.relaxed_dot_i8x16_i7x16_add_s`) for 4x4 zig-zag scanning,
  ;;     context-model setup, and roundtrip block verification.
  ;;   - branch-hinting (`@metadata.code.branch_hint`) on MPS-likely coding
  ;;     decisions and M-coder renormalization loops.
  ;; ============================================================================

  ;; 1 MiB linear memory with 64-bit indexing (memory64)
  (memory $mem i64 16)

  ;; ----------------------------------------------------------------------------
  ;; Memory Map (i64 addresses):
  ;;   0x0000 .. 0x00FF : rangeTabLPS[64][4]   (ITU-T H.264 Table 9-44, 256 B)
  ;;   0x0100 .. 0x013F : transIdxLPS[64]      (ITU-T H.264 Table 9-45,  64 B)
  ;;   0x0140 .. 0x017F : transIdxMPS[64]      (64 B)
  ;;   0x0180 .. 0x018F : ZIGZAG_4X4[16]       (4x4 zig-zag scan indices, 16 B)
  ;;   0x0200 .. 0x023F : ctxEnc[64]           (Encoder context models)
  ;;   0x0240 .. 0x027F : ctxDec[64]           (Decoder context models)
  ;;   0x1000 .. 0x10FFF: srcBlocks[1024*16]   (1024 4x4 quantized DCT blocks, i8)
  ;;   0x11000.. 0x11FFF: srcMvds[1024*4]      (1024 (mvd_x, mvd_y) pairs, i16)
  ;;   0x20000.. 0x5FFFF: bitstream            (CABAC encoded byte stream)
  ;;   0x60000.. 0x6FFFF: decBlocks[1024*16]   (Decoded 4x4 blocks)
  ;;   0x70000.. 0x70FFF: decMvds[1024*4]      (Decoded MVDs)
  ;; ----------------------------------------------------------------------------

  ;; ITU-T H.264 Table 9-44: rangeTabLPS[64][4]
  (data (i64.const 0x0000)
    "\80\b0\d0\f0\80\a7\c5\e3\80\9e\bb\d8\7b\96\b2\cd"
    "\74\8e\a9\c3\6f\87\a0\b9\69\80\98\af\64\7a\90\a6"
    "\5f\74\89\9e\5a\6e\82\96\55\68\7b\8e\51\63\75\87"
    "\4d\5e\6f\80\49\59\69\7a\45\55\64\74\42\50\5f\6e"
    "\3e\4c\5a\68\3b\48\56\63\38\45\51\5e\35\41\4d\59"
    "\33\3e\49\55\30\3b\45\50\2e\38\42\4c\2b\35\3f\48"
    "\29\32\3b\45\27\30\38\41\25\2d\36\3e\23\2b\33\3b"
    "\21\29\30\38\20\27\2e\35\1e\25\2b\32\1d\23\29\30"
    "\1b\21\27\2d\1a\1f\25\2b\18\1e\23\29\17\1c\21\27"
    "\16\1b\20\25\15\1a\1e\23\14\18\1d\21\13\17\1b\1f"
    "\12\16\1a\1e\11\15\19\1c\10\14\17\1b\0f\13\16\19"
    "\0e\12\15\18\0e\11\14\17\0d\10\13\16\0c\0f\12\15"
    "\0c\0e\11\14\0b\0e\10\13\0b\0d\0f\12\0a\0c\0f\11"
    "\0a\0c\0e\10\09\0b\0d\0f\09\0b\0c\0e\08\0a\0c\0e"
    "\08\09\0b\0d\07\09\0b\0c\07\09\0a\0c\07\08\0a\0b"
    "\06\08\09\0b\06\07\09\0a\06\07\08\09\02\02\02\02"
  )

  ;; ITU-T H.264 Table 9-45: transIdxLPS[64]
  (data (i64.const 0x0100)
    "\00\00\01\02\02\04\04\05\06\07\08\09\09\0b\0b\0c"
    "\0d\0d\0f\0f\10\10\12\12\13\13\15\15\16\16\17\18"
    "\18\19\1a\1a\1b\1b\1c\1d\1d\1e\1e\1e\1f\20\20\21"
    "\21\21\22\22\23\23\23\24\24\24\25\25\25\26\26\3f"
  )

  ;; transIdxMPS[64] = min(s + 1, 62) for s < 63, and 63 -> 63
  (data (i64.const 0x0140)
    "\01\02\03\04\05\06\07\08\09\0a\0b\0c\0d\0e\0f\10"
    "\11\12\13\14\15\16\17\18\19\1a\1b\1c\1d\1e\1f\20"
    "\21\22\23\24\25\26\27\28\29\2a\2b\2c\2d\2e\2f\30"
    "\31\32\33\34\35\36\37\38\39\3a\3b\3c\3d\3e\3e\3f"
  )

  ;; Standard 4x4 zig-zag scan permutation table for i8x16.relaxed_swizzle
  (data (i64.const 0x0180)
    "\00\01\04\08\05\02\03\06\09\0c\0d\0a\07\0b\0e\0f"
  )

  ;; Encoder state globals
  (global $enc_low (mut i32) (i32.const 0))
  (global $enc_range (mut i32) (i32.const 510))
  (global $enc_outstanding (mut i32) (i32.const 0))
  (global $enc_first_bit (mut i32) (i32.const 1))
  (global $bs_write_pos (mut i64) (i64.const 0x20000))
  (global $bs_cur_byte (mut i32) (i32.const 0))
  (global $bs_bit_cnt (mut i32) (i32.const 0))

  ;; Decoder state globals
  (global $dec_range (mut i32) (i32.const 510))
  (global $dec_offset (mut i32) (i32.const 0))
  (global $bs_read_pos (mut i64) (i64.const 0x20000))
  (global $bs_read_byte (mut i32) (i32.const 0))
  (global $bs_read_bits_left (mut i32) (i32.const 0))

  ;; ----------------------------------------------------------------------------
  ;; Low-level bitstream I/O (MSB-first into memory64)
  ;; ----------------------------------------------------------------------------
  (func $put_bit (param $b i32)
    (local $cur i32)
    (local $cnt i32)
    (local.set $cur (i32.or (i32.shl (global.get $bs_cur_byte) (i32.const 1)) (i32.and (local.get $b) (i32.const 1))))
    (local.set $cnt (i32.add (global.get $bs_bit_cnt) (i32.const 1)))
    (if (i32.eq (local.get $cnt) (i32.const 8))
      (then
        (i32.store8 (global.get $bs_write_pos) (local.get $cur))
        (global.set $bs_write_pos (i64.add (global.get $bs_write_pos) (i64.const 1)))
        (global.set $bs_cur_byte (i32.const 0))
        (global.set $bs_bit_cnt (i32.const 0))
      )
      (else
        (global.set $bs_cur_byte (local.get $cur))
        (global.set $bs_bit_cnt (local.get $cnt))
      )
    )
  )

  (func $put_bit_plus_outstanding (param $b i32)
    (local $inv i32)
    (local $out i32)
    (@metadata.code.branch_hint "\00")
    (if (global.get $enc_first_bit)
      (then
        (global.set $enc_first_bit (i32.const 0))
      )
      (else
        (call $put_bit (local.get $b))
      )
    )
    (local.set $out (global.get $enc_outstanding))
    (local.set $inv (i32.xor (local.get $b) (i32.const 1)))
    (block $done
      (loop $lp
        (@metadata.code.branch_hint "\01")
        (br_if $done (i32.le_s (local.get $out) (i32.const 0)))
        (call $put_bit (local.get $inv))
        (local.set $out (i32.sub (local.get $out) (i32.const 1)))
        (br $lp)
      )
    )
    (global.set $enc_outstanding (i32.const 0))
  )

  (func $read_bit (result i32)
    (local $left i32)
    (local $byte i32)
    (local.set $left (global.get $bs_read_bits_left))
    (@metadata.code.branch_hint "\00")
    (if (i32.eq (local.get $left) (i32.const 0))
      (then
        (local.set $byte (i32.load8_u (global.get $bs_read_pos)))
        (global.set $bs_read_pos (i64.add (global.get $bs_read_pos) (i64.const 1)))
        (local.set $left (i32.const 8))
      )
      (else
        (local.set $byte (global.get $bs_read_byte))
      )
    )
    (local.set $left (i32.sub (local.get $left) (i32.const 1)))
    (global.set $bs_read_bits_left (local.get $left))
    (global.set $bs_read_byte (local.get $byte))
    (i32.and (i32.shr_u (local.get $byte) (local.get $left)) (i32.const 1))
  )

  ;; ----------------------------------------------------------------------------
  ;; CABAC M-Coder Encoder Core (H.264 9.3.4)
  ;; ----------------------------------------------------------------------------
  (func $enc_init
    (global.set $enc_low (i32.const 0))
    (global.set $enc_range (i32.const 510))
    (global.set $enc_outstanding (i32.const 0))
    (global.set $enc_first_bit (i32.const 1))
    (global.set $bs_write_pos (i64.const 0x20000))
    (global.set $bs_cur_byte (i32.const 0))
    (global.set $bs_bit_cnt (i32.const 0))
  )

  (func $enc_renorm
    (local $r i32)
    (local $l i32)
    (local.set $r (global.get $enc_range))
    (local.set $l (global.get $enc_low))
    (block $done
      (loop $lp
        (@metadata.code.branch_hint "\01")
        (br_if $done (i32.ge_s (local.get $r) (i32.const 256)))
        (if (i32.lt_s (local.get $l) (i32.const 256))
          (then
            (call $put_bit_plus_outstanding (i32.const 0))
          )
          (else
            (if (i32.ge_s (local.get $l) (i32.const 512))
              (then
                (local.set $l (i32.sub (local.get $l) (i32.const 512)))
                (call $put_bit_plus_outstanding (i32.const 1))
              )
              (else
                (local.set $l (i32.sub (local.get $l) (i32.const 256)))
                (global.set $enc_outstanding (i32.add (global.get $enc_outstanding) (i32.const 1)))
              )
            )
          )
        )
        (local.set $r (i32.shl (local.get $r) (i32.const 1)))
        (local.set $l (i32.shl (local.get $l) (i32.const 1)))
        (br $lp)
      )
    )
    (global.set $enc_range (local.get $r))
    (global.set $enc_low (local.get $l))
  )

  (func $enc_decision (param $ctx_idx i32) (param $bin i32)
    (local $ctx_addr i64)
    (local $ctx i32)
    (local $state i32)
    (local $mps i32)
    (local $range i32)
    (local $q_idx i32)
    (local $r_lps i32)

    (local.set $ctx_addr (i64.add (i64.const 0x0200) (i64.extend_i32_u (local.get $ctx_idx))))
    (local.set $ctx (i32.load8_u (local.get $ctx_addr)))
    (local.set $state (i32.and (local.get $ctx) (i32.const 63)))
    (local.set $mps (i32.shr_u (local.get $ctx) (i32.const 6)))

    (local.set $range (global.get $enc_range))
    (local.set $q_idx (i32.and (i32.shr_u (local.get $range) (i32.const 6)) (i32.const 3)))
    (local.set $r_lps
      (i32.load8_u
        (i64.extend_i32_u (i32.or (i32.shl (local.get $state) (i32.const 2)) (local.get $q_idx)))
      )
    )
    (local.set $range (i32.sub (local.get $range) (local.get $r_lps)))

    (@metadata.code.branch_hint "\00")
    (if (i32.ne (local.get $bin) (local.get $mps))
      (then
        ;; LPS branch
        (global.set $enc_low (i32.add (global.get $enc_low) (local.get $range)))
        (local.set $range (local.get $r_lps))
        (if (i32.eqz (local.get $state))
          (then
            (local.set $mps (i32.xor (local.get $mps) (i32.const 1)))
          )
        )
        (local.set $state
          (i32.load8_u (i64.add (i64.const 0x0100) (i64.extend_i32_u (local.get $state))))
        )
      )
      (else
        ;; MPS branch (hot path)
        (local.set $state
          (i32.load8_u (i64.add (i64.const 0x0140) (i64.extend_i32_u (local.get $state))))
        )
      )
    )
    (i32.store8 (local.get $ctx_addr) (i32.or (i32.shl (local.get $mps) (i32.const 6)) (local.get $state)))
    (global.set $enc_range (local.get $range))
    (call $enc_renorm)
  )

  (func $enc_bypass (param $bin i32)
    (local $l i32)
    (local.set $l (i32.shl (global.get $enc_low) (i32.const 1)))
    (if (local.get $bin)
      (then
        (local.set $l (i32.add (local.get $l) (global.get $enc_range)))
      )
    )
    (if (i32.ge_s (local.get $l) (i32.const 1024))
      (then
        (call $put_bit_plus_outstanding (i32.const 1))
        (local.set $l (i32.sub (local.get $l) (i32.const 1024)))
      )
      (else
        (if (i32.lt_s (local.get $l) (i32.const 512))
          (then
            (call $put_bit_plus_outstanding (i32.const 0))
          )
          (else
            (local.set $l (i32.sub (local.get $l) (i32.const 512)))
            (global.set $enc_outstanding (i32.add (global.get $enc_outstanding) (i32.const 1)))
          )
        )
      )
    )
    (global.set $enc_low (local.get $l))
  )

  (func $enc_terminate (param $bin i32)
    (local $r i32)
    (local.set $r (i32.sub (global.get $enc_range) (i32.const 2)))
    (if (local.get $bin)
      (then
        (global.set $enc_low (i32.add (global.get $enc_low) (local.get $r)))
        (global.set $enc_range (i32.const 2))
        (call $enc_renorm)
        (call $put_bit_plus_outstanding (i32.and (i32.shr_u (global.get $enc_low) (i32.const 9)) (i32.const 1)))
        (call $put_bit (i32.and (i32.shr_u (global.get $enc_low) (i32.const 8)) (i32.const 1)))
        (call $put_bit (i32.const 1))
        ;; Byte-align trailing bits with 0s
        (block $pad_done
          (loop $pad_lp
            (br_if $pad_done (i32.eqz (global.get $bs_bit_cnt)))
            (call $put_bit (i32.const 0))
            (br $pad_lp)
          )
        )
      )
      (else
        (global.set $enc_range (local.get $r))
        (call $enc_renorm)
      )
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; CABAC M-Coder Decoder Core (H.264 9.3.3.2)
  ;; ----------------------------------------------------------------------------
  (func $dec_init
    (local $off i32)
    (local $i i32)
    (global.set $dec_range (i32.const 510))
    (global.set $bs_read_pos (i64.const 0x20000))
    (global.set $bs_read_byte (i32.const 0))
    (global.set $bs_read_bits_left (i32.const 0))
    (local.set $off (i32.const 0))
    (local.set $i (i32.const 0))
    (loop $init_bits
      (local.set $off (i32.or (i32.shl (local.get $off) (i32.const 1)) (call $read_bit)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $init_bits (i32.lt_s (local.get $i) (i32.const 9)))
    )
    (global.set $dec_offset (local.get $off))
  )

  (func $dec_renorm
    (local $r i32)
    (local $o i32)
    (local.set $r (global.get $dec_range))
    (local.set $o (global.get $dec_offset))
    (block $done
      (loop $lp
        (@metadata.code.branch_hint "\01")
        (br_if $done (i32.ge_s (local.get $r) (i32.const 256)))
        (local.set $r (i32.shl (local.get $r) (i32.const 1)))
        (local.set $o (i32.or (i32.shl (local.get $o) (i32.const 1)) (call $read_bit)))
        (br $lp)
      )
    )
    (global.set $dec_range (local.get $r))
    (global.set $dec_offset (local.get $o))
  )

  (func $dec_decision (param $ctx_idx i32) (result i32)
    (local $ctx_addr i64)
    (local $ctx i32)
    (local $state i32)
    (local $mps i32)
    (local $range i32)
    (local $offset i32)
    (local $q_idx i32)
    (local $r_lps i32)
    (local $bin i32)

    (local.set $ctx_addr (i64.add (i64.const 0x0240) (i64.extend_i32_u (local.get $ctx_idx))))
    (local.set $ctx (i32.load8_u (local.get $ctx_addr)))
    (local.set $state (i32.and (local.get $ctx) (i32.const 63)))
    (local.set $mps (i32.shr_u (local.get $ctx) (i32.const 6)))

    (local.set $range (global.get $dec_range))
    (local.set $offset (global.get $dec_offset))
    (local.set $q_idx (i32.and (i32.shr_u (local.get $range) (i32.const 6)) (i32.const 3)))
    (local.set $r_lps
      (i32.load8_u
        (i64.extend_i32_u (i32.or (i32.shl (local.get $state) (i32.const 2)) (local.get $q_idx)))
      )
    )
    (local.set $range (i32.sub (local.get $range) (local.get $r_lps)))

    (@metadata.code.branch_hint "\00")
    (if (i32.ge_s (local.get $offset) (local.get $range))
      (then
        ;; LPS branch
        (local.set $bin (i32.xor (local.get $mps) (i32.const 1)))
        (local.set $offset (i32.sub (local.get $offset) (local.get $range)))
        (local.set $range (local.get $r_lps))
        (if (i32.eqz (local.get $state))
          (then
            (local.set $mps (i32.xor (local.get $mps) (i32.const 1)))
          )
        )
        (local.set $state
          (i32.load8_u (i64.add (i64.const 0x0100) (i64.extend_i32_u (local.get $state))))
        )
      )
      (else
        ;; MPS branch (hot path)
        (local.set $bin (local.get $mps))
        (local.set $state
          (i32.load8_u (i64.add (i64.const 0x0140) (i64.extend_i32_u (local.get $state))))
        )
      )
    )
    (i32.store8 (local.get $ctx_addr) (i32.or (i32.shl (local.get $mps) (i32.const 6)) (local.get $state)))
    (global.set $dec_range (local.get $range))
    (global.set $dec_offset (local.get $offset))
    (call $dec_renorm)
    (local.get $bin)
  )

  (func $dec_bypass (result i32)
    (local $o i32)
    (local $r i32)
    (local.set $r (global.get $dec_range))
    (local.set $o (i32.or (i32.shl (global.get $dec_offset) (i32.const 1)) (call $read_bit)))
    (if (result i32) (i32.ge_s (local.get $o) (local.get $r))
      (then
        (global.set $dec_offset (i32.sub (local.get $o) (local.get $r)))
        (i32.const 1)
      )
      (else
        (global.set $dec_offset (local.get $o))
        (i32.const 0)
      )
    )
  )

  (func $dec_terminate (result i32)
    (local $r i32)
    (local.set $r (i32.sub (global.get $dec_range) (i32.const 2)))
    (if (result i32) (i32.ge_s (global.get $dec_offset) (local.get $r))
      (then
        (i32.const 1)
      )
      (else
        (global.set $dec_range (local.get $r))
        (call $dec_renorm)
        (i32.const 0)
      )
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Context Model Initialization (H.264 Eq. 9-5) vectorized with relaxed-simd
  ;; ----------------------------------------------------------------------------
  (func $init_contexts (param $slice_qp i32)
    (local $i i32)
    (local $m i32)
    (local $n i32)
    (local $pre i32)
    (local $state i32)
    (local $mps i32)
    (local $v_enc v128)
    (local $mask v128)

    (local.set $i (i32.const 0))
    (loop $ctx_lp
      ;; Diverse realistic H.264 context slopes/offsets spanning 64 contexts
      (local.set $m (i32.sub (i32.and (i32.mul (i32.add (local.get $i) (i32.const 7)) (i32.const 19)) (i32.const 63)) (i32.const 32)))
      (local.set $n (i32.add (i32.and (i32.mul (i32.add (local.get $i) (i32.const 3)) (i32.const 29)) (i32.const 63)) (i32.const 28)))
      (local.set $pre (i32.add (i32.shr_s (i32.mul (local.get $m) (local.get $slice_qp)) (i32.const 4)) (local.get $n)))
      ;; Clamp preCtxState to [1, 126]
      (if (i32.lt_s (local.get $pre) (i32.const 1))
        (then (local.set $pre (i32.const 1)))
      )
      (if (i32.gt_s (local.get $pre) (i32.const 126))
        (then (local.set $pre (i32.const 126)))
      )
      (if (i32.le_s (local.get $pre) (i32.const 63))
        (then
          (local.set $state (i32.sub (i32.const 63) (local.get $pre)))
          (local.set $mps (i32.const 0))
        )
        (else
          (local.set $state (i32.sub (local.get $pre) (i32.const 64)))
          (local.set $mps (i32.const 1))
        )
      )
      (i32.store8
        (i64.add (i64.const 0x0200) (i64.extend_i32_u (local.get $i)))
        (i32.or (i32.shl (local.get $mps) (i32.const 6)) (local.get $state))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $ctx_lp (i32.lt_s (local.get $i) (i32.const 64)))
    )

    ;; Mirror encoder contexts to decoder contexts via relaxed_laneselect (4 x 16B)
    (local.set $mask (i8x16.splat (i32.const -1)))
    (local.set $i (i32.const 0))
    (loop $copy_lp
      (local.set $v_enc (v128.load (i64.add (i64.const 0x0200) (i64.extend_i32_u (local.get $i)))))
      (v128.store
        (i64.add (i64.const 0x0240) (i64.extend_i32_u (local.get $i)))
        (i8x16.relaxed_laneselect (local.get $v_enc) (v128.const i8x16 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0) (local.get $mask))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 16)))
      (br_if $copy_lp (i32.lt_s (local.get $i) (i32.const 64)))
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Binarization codecs:
  ;;   1. Coeff level: Truncated Unary prefix (cMax=14, ctx_base..ctx_base+4)
  ;;      + Exp-Golomb order-0 (EG0) bypass suffix + sign bypass bit
  ;;   2. MVD component: Truncated Unary prefix (cMax=9, ctx 48..52)
  ;;      + Exp-Golomb order-3 (EG3) bypass suffix + sign bypass bit
  ;; ----------------------------------------------------------------------------
  (func $enc_egk_bypass (param $val i32) (param $k i32)
    (local $v i32)
    (local $order i32)
    (local $thresh i32)
    (local.set $v (local.get $val))
    (local.set $order (local.get $k))
    (block $prefix_done
      (loop $prefix_lp
        (local.set $thresh (i32.shl (i32.const 1) (local.get $order)))
        (if (i32.ge_s (local.get $v) (local.get $thresh))
          (then
            (call $enc_bypass (i32.const 1))
            (local.set $v (i32.sub (local.get $v) (local.get $thresh)))
            (local.set $order (i32.add (local.get $order) (i32.const 1)))
            (br $prefix_lp)
          )
          (else
            (call $enc_bypass (i32.const 0))
            (br $prefix_done)
          )
        )
      )
    )
    ;; Fixed-length binary suffix of $order bits (MSB-first)
    (block $suf_done
      (loop $suf_lp
        (br_if $suf_done (i32.le_s (local.get $order) (i32.const 0)))
        (local.set $order (i32.sub (local.get $order) (i32.const 1)))
        (call $enc_bypass (i32.and (i32.shr_u (local.get $v) (local.get $order)) (i32.const 1)))
        (br $suf_lp)
      )
    )
  )

  (func $dec_egk_bypass (param $k i32) (result i32)
    (local $order i32)
    (local $val i32)
    (local $suf i32)
    (local.set $order (local.get $k))
    (local.set $val (i32.const 0))
    (block $prefix_done
      (loop $prefix_lp
        (br_if $prefix_done (i32.eqz (call $dec_bypass)))
        (local.set $val (i32.add (local.get $val) (i32.shl (i32.const 1) (local.get $order))))
        (local.set $order (i32.add (local.get $order) (i32.const 1)))
        (br $prefix_lp)
      )
    )
    (local.set $suf (i32.const 0))
    (block $suf_done
      (loop $suf_lp
        (br_if $suf_done (i32.le_s (local.get $order) (i32.const 0)))
        (local.set $suf (i32.or (i32.shl (local.get $suf) (i32.const 1)) (call $dec_bypass)))
        (local.set $order (i32.sub (local.get $order) (i32.const 1)))
        (br $suf_lp)
      )
    )
    (i32.add (local.get $val) (local.get $suf))
  )

  (func $enc_coeff_level (param $signed_coeff i32) (param $gt1_count i32)
    (local $sign i32)
    (local $abs_m1 i32)
    (local $i i32)
    (local $ctx i32)
    (if (i32.lt_s (local.get $signed_coeff) (i32.const 0))
      (then
        (local.set $sign (i32.const 1))
        (local.set $abs_m1 (i32.sub (i32.sub (i32.const 0) (local.get $signed_coeff)) (i32.const 1)))
      )
      (else
        (local.set $sign (i32.const 0))
        (local.set $abs_m1 (i32.sub (local.get $signed_coeff) (i32.const 1)))
      )
    )
    ;; Prefix TU (cMax = 14) with context models 32..39
    (local.set $i (i32.const 0))
    (block $tu_done
      (loop $tu_lp
        (local.set $ctx
          (i32.add
            (i32.const 32)
            (select (i32.const 4) (local.get $gt1_count) (i32.ge_s (local.get $gt1_count) (i32.const 4)))
          )
        )
        (if (i32.gt_s (local.get $i) (i32.const 0))
          (then
            (local.set $ctx (i32.add (i32.const 37) (i32.and (local.get $i) (i32.const 3))))
          )
        )
        (if (i32.ge_s (local.get $i) (local.get $abs_m1))
          (then
            (call $enc_decision (local.get $ctx) (i32.const 0))
            (br $tu_done)
          )
        )
        (call $enc_decision (local.get $ctx) (i32.const 1))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br_if $tu_lp (i32.lt_s (local.get $i) (i32.const 14)))
        ;; Suffix EG0 for abs_m1 >= 14
        (call $enc_egk_bypass (i32.sub (local.get $abs_m1) (i32.const 14)) (i32.const 0))
        (br $tu_done)
      )
    )
    ;; Sign bit via equiprobable bypass
    (call $enc_bypass (local.get $sign))
  )

  (func $dec_coeff_level (param $gt1_count i32) (result i32)
    (local $i i32)
    (local $ctx i32)
    (local $abs_m1 i32)
    (local $sign i32)
    (local $val i32)

    (local.set $i (i32.const 0))
    (local.set $abs_m1 (i32.const 0))
    (block $tu_done
      (loop $tu_lp
        (local.set $ctx
          (i32.add
            (i32.const 32)
            (select (i32.const 4) (local.get $gt1_count) (i32.ge_s (local.get $gt1_count) (i32.const 4)))
          )
        )
        (if (i32.gt_s (local.get $i) (i32.const 0))
          (then
            (local.set $ctx (i32.add (i32.const 37) (i32.and (local.get $i) (i32.const 3))))
          )
        )
        (if (i32.eqz (call $dec_decision (local.get $ctx)))
          (then
            (local.set $abs_m1 (local.get $i))
            (br $tu_done)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br_if $tu_lp (i32.lt_s (local.get $i) (i32.const 14)))
        (local.set $abs_m1 (i32.add (i32.const 14) (call $dec_egk_bypass (i32.const 0))))
        (br $tu_done)
      )
    )
    (local.set $sign (call $dec_bypass))
    (local.set $val (i32.add (local.get $abs_m1) (i32.const 1)))
    (select (i32.sub (i32.const 0) (local.get $val)) (local.get $val) (local.get $sign))
  )

  ;; MVD component coding: UEG3 (TU prefix cMax=9 + EG3 bypass suffix + sign)
  (func $enc_mvd_comp (param $mvd i32) (param $ctx_base i32)
    (local $abs_v i32)
    (local $sign i32)
    (local $i i32)
    (local $ctx i32)

    (if (i32.eqz (local.get $mvd))
      (then
        (call $enc_decision (local.get $ctx_base) (i32.const 0))
        (return)
      )
    )
    (if (i32.lt_s (local.get $mvd) (i32.const 0))
      (then
        (local.set $sign (i32.const 1))
        (local.set $abs_v (i32.sub (i32.const 0) (local.get $mvd)))
      )
      (else
        (local.set $sign (i32.const 0))
        (local.set $abs_v (local.get $mvd))
      )
    )
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (local.set $ctx (i32.add (local.get $ctx_base) (select (i32.const 4) (local.get $i) (i32.ge_s (local.get $i) (i32.const 4)))))
        (if (i32.ge_s (local.get $i) (local.get $abs_v))
          (then
            (call $enc_decision (local.get $ctx) (i32.const 0))
            (br $done)
          )
        )
        (call $enc_decision (local.get $ctx) (i32.const 1))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br_if $lp (i32.lt_s (local.get $i) (i32.const 9)))
        (call $enc_egk_bypass (i32.sub (local.get $abs_v) (i32.const 9)) (i32.const 3))
        (br $done)
      )
    )
    (call $enc_bypass (local.get $sign))
  )

  (func $dec_mvd_comp (param $ctx_base i32) (result i32)
    (local $i i32)
    (local $ctx i32)
    (local $abs_v i32)
    (local $sign i32)

    (if (i32.eqz (call $dec_decision (local.get $ctx_base)))
      (then (return (i32.const 0)))
    )
    (local.set $i (i32.const 1))
    (local.set $abs_v (i32.const 1))
    (block $done
      (loop $lp
        (local.set $ctx (i32.add (local.get $ctx_base) (select (i32.const 4) (local.get $i) (i32.ge_s (local.get $i) (i32.const 4)))))
        (if (i32.eqz (call $dec_decision (local.get $ctx)))
          (then
            (local.set $abs_v (local.get $i))
            (br $done)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br_if $lp (i32.lt_s (local.get $i) (i32.const 9)))
        (local.set $abs_v (i32.add (i32.const 9) (call $dec_egk_bypass (i32.const 3))))
        (br $done)
      )
    )
    (local.set $sign (call $dec_bypass))
    (select (i32.sub (i32.const 0) (local.get $abs_v)) (local.get $abs_v) (local.get $sign))
  )

  ;; ----------------------------------------------------------------------------
  ;; Deterministic H.264 Residual Block & MVD Generator (Laplacian-like coeffs)
  ;; ----------------------------------------------------------------------------
  (func $generate_slice_data (param $qp i32) (param $seed i64)
    (local $b i32)
    (local $k i32)
    (local $s i64)
    (local $r i32)
    (local $mag i32)
    (local $val i32)
    (local $blk_addr i64)
    (local $mvd_addr i64)
    (local $zz v128)
    (local $raw v128)

    (local.set $s (local.get $seed))
    (local.set $zz (v128.load (i64.const 0x0180)))

    (local.set $b (i32.const 0))
    (loop $blk_lp
      (local.set $blk_addr (i64.add (i64.const 0x1000) (i64.shl (i64.extend_i32_u (local.get $b)) (i64.const 4))))
      (local.set $mvd_addr (i64.add (i64.const 0x11000) (i64.shl (i64.extend_i32_u (local.get $b)) (i64.const 2))))

      ;; Generate MVD (x, y) in [-48..+48] with heavy concentration near 0
      (local.set $s (i64.add (i64.mul (local.get $s) (i64.const 6364136223846793005)) (i64.const 1442695040888963407)))
      (local.set $r (i32.wrap_i64 (i64.shr_u (local.get $s) (i64.const 32))))
      (local.set $val
        (select
          (i32.const 0)
          (i32.sub (i32.and (local.get $r) (i32.const 31)) (i32.const 16))
          (i32.lt_u (i32.and (i32.shr_u (local.get $r) (i32.const 8)) (i32.const 7)) (i32.const 4))
        )
      )
      (i32.store16 (local.get $mvd_addr) (local.get $val))

      (local.set $s (i64.add (i64.mul (local.get $s) (i64.const 6364136223846793005)) (i64.const 1442695040888963407)))
      (local.set $r (i32.wrap_i64 (i64.shr_u (local.get $s) (i64.const 32))))
      (local.set $val
        (select
          (i32.const 0)
          (i32.sub (i32.and (local.get $r) (i32.const 15)) (i32.const 8))
          (i32.lt_u (i32.and (i32.shr_u (local.get $r) (i32.const 8)) (i32.const 7)) (i32.const 5))
        )
      )
      (i32.store16 (i64.add (local.get $mvd_addr) (i64.const 2)) (local.get $val))

      ;; Generate 16 DCT coefficients with realistic frequency decay (DC large, HF mostly zero)
      (local.set $k (i32.const 0))
      (loop $coeff_lp
        (local.set $s (i64.add (i64.mul (local.get $s) (i64.const 6364136223846793005)) (i64.const 1442695040888963407)))
        (local.set $r (i32.wrap_i64 (i64.shr_u (local.get $s) (i64.const 33))))
        ;; Higher QP & higher frequency -> higher probability of zero
        (if (i32.lt_u (i32.and (local.get $r) (i32.const 63)) (i32.add (i32.mul (local.get $k) (i32.const 3)) (local.get $qp)))
          (then
            (local.set $val (i32.const 0))
          )
          (else
            ;; Heavy-tailed magnitude in [1..45]
            (local.set $mag (i32.add (i32.const 1) (i32.and (i32.shr_u (local.get $r) (i32.const 8)) (i32.const 7))))
            (if (i32.eqz (i32.and (i32.shr_u (local.get $r) (i32.const 12)) (i32.const 7)))
              (then
                (local.set $mag (i32.add (local.get $mag) (i32.and (i32.shr_u (local.get $r) (i32.const 16)) (i32.const 31))))
              )
            )
            (local.set $val
              (select
                (i32.sub (i32.const 0) (local.get $mag))
                (local.get $mag)
                (i32.and (i32.shr_u (local.get $r) (i32.const 6)) (i32.const 1))
              )
            )
          )
        )
        (i32.store8 (i64.add (local.get $blk_addr) (i64.extend_i32_u (local.get $k))) (local.get $val))
        (local.set $k (i32.add (local.get $k) (i32.const 1)))
        (br_if $coeff_lp (i32.lt_s (local.get $k) (i32.const 16)))
      )

      ;; Reorder 4x4 block into zig-zag scan order using relaxed-simd i8x16.relaxed_swizzle
      (local.set $raw (v128.load (local.get $blk_addr)))
      (v128.store (local.get $blk_addr) (i8x16.relaxed_swizzle (local.get $raw) (local.get $zz)))

      (local.set $b (i32.add (local.get $b) (i32.const 1)))
      (br_if $blk_lp (i32.lt_s (local.get $b) (i32.const 1024)))
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Encode & Decode a full 1024-block slice (4x4 residuals + MVDs + terminate)
  ;; Returns: FNV-1a digest mixing bitstream bytes, compression length, and
  ;; verified decoded block dot-products (relaxed-simd) + mismatch count.
  ;; ----------------------------------------------------------------------------
  (func $run_slice (param $qp i32) (param $seed i64) (result i64)
    (local $b i32)
    (local $k i32)
    (local $last_sig i32)
    (local $c i32)
    (local $gt1 i32)
    (local $blk_addr i64)
    (local $dec_addr i64)
    (local $mvd_addr i64)
    (local $dec_mvd_addr i64)
    (local $v_blk v128)
    (local $v_dec v128)
    (local $bs_len i64)
    (local $p i64)
    (local $h i64)
    (local $mismatches i32)
    (local $dot_acc v128)
    (local $weights v128)
    (local $mx i32)
    (local $my i32)

    ;; 1. Generate deterministic 1024-block slice data & initialize 64 CABAC contexts
    (call $generate_slice_data (local.get $qp) (local.get $seed))
    (call $init_contexts (local.get $qp))
    (call $enc_init)

    ;; 2. CABAC Encode all 1024 blocks + MVDs
    (local.set $b (i32.const 0))
    (loop $enc_blk_lp
      (local.set $blk_addr (i64.add (i64.const 0x1000) (i64.shl (i64.extend_i32_u (local.get $b)) (i64.const 4))))
      (local.set $mvd_addr (i64.add (i64.const 0x11000) (i64.shl (i64.extend_i32_u (local.get $b)) (i64.const 2))))

      ;; Encode MVD pair (ctx 48..52 for X, ctx 54..58 for Y)
      (call $enc_mvd_comp (i32.load16_s (local.get $mvd_addr)) (i32.const 48))
      (call $enc_mvd_comp (i32.load16_s (i64.add (local.get $mvd_addr) (i64.const 2))) (i32.const 54))

      ;; Quick SIMD zero check for coded_block_flag (ctx 0)
      (local.set $v_blk (v128.load (local.get $blk_addr)))
      (if (i32.eqz (v128.any_true (local.get $v_blk)))
        (then
          (call $enc_decision (i32.const 0) (i32.const 0))
        )
        (else
          (call $enc_decision (i32.const 0) (i32.const 1))

          ;; Find last significant coefficient index in 0..15
          (local.set $last_sig (i32.const 15))
          (block $found_last
            (loop $find_lp
              (br_if $found_last (i32.ne (i32.load8_s (i64.add (local.get $blk_addr) (i64.extend_i32_u (local.get $last_sig)))) (i32.const 0)))
              (local.set $last_sig (i32.sub (local.get $last_sig) (i32.const 1)))
              (br_if $find_lp (i32.ge_s (local.get $last_sig) (i32.const 0)))
            )
          )

          ;; Encode significance map: significant_coeff_flag (ctx 1..15) + last_sig_flag (ctx 16..30)
          (local.set $k (i32.const 0))
          (block $sig_done
            (loop $sig_lp
              (local.set $c (i32.load8_s (i64.add (local.get $blk_addr) (i64.extend_i32_u (local.get $k)))))
              (if (i32.ne (local.get $c) (i32.const 0))
                (then
                  (call $enc_decision (i32.add (i32.const 1) (local.get $k)) (i32.const 1))
                  (if (i32.eq (local.get $k) (local.get $last_sig))
                    (then
                      (call $enc_decision (i32.add (i32.const 16) (local.get $k)) (i32.const 1))
                      (br $sig_done)
                    )
                    (else
                      (call $enc_decision (i32.add (i32.const 16) (local.get $k)) (i32.const 0))
                    )
                  )
                )
                (else
                  (call $enc_decision (i32.add (i32.const 1) (local.get $k)) (i32.const 0))
                )
              )
              (local.set $k (i32.add (local.get $k) (i32.const 1)))
              ;; If k == 15 and we didn't terminate earlier, coeff 15 is implicitly significant & last
              (br_if $sig_done (i32.eq (local.get $k) (i32.const 15)))
              (br $sig_lp)
            )
          )

          ;; Encode non-zero coefficient levels in reverse zig-zag scan order
          (local.set $gt1 (i32.const 0))
          (local.set $k (local.get $last_sig))
          (loop $lvl_lp
            (local.set $c (i32.load8_s (i64.add (local.get $blk_addr) (i64.extend_i32_u (local.get $k)))))
            (if (i32.ne (local.get $c) (i32.const 0))
              (then
                (call $enc_coeff_level (local.get $c) (local.get $gt1))
                (if (i32.or (i32.gt_s (local.get $c) (i32.const 1)) (i32.lt_s (local.get $c) (i32.const -1)))
                  (then
                    (local.set $gt1 (i32.add (local.get $gt1) (i32.const 1)))
                  )
                )
              )
            )
            (local.set $k (i32.sub (local.get $k) (i32.const 1)))
            (br_if $lvl_lp (i32.ge_s (local.get $k) (i32.const 0)))
          )
        )
      )

      ;; end_of_slice_flag = 0 for non-final blocks, 1 for final block
      (call $enc_terminate (i32.eq (local.get $b) (i32.const 1023)))
      (local.set $b (i32.add (local.get $b) (i32.const 1)))
      (br_if $enc_blk_lp (i32.lt_s (local.get $b) (i32.const 1024)))
    )

    (local.set $bs_len (i64.sub (global.get $bs_write_pos) (i64.const 0x20000)))

    ;; 3. CABAC Decode all 1024 blocks + MVDs from the encoded bitstream
    (call $dec_init)
    (local.set $b (i32.const 0))
    (loop $dec_blk_lp
      (local.set $dec_addr (i64.add (i64.const 0x60000) (i64.shl (i64.extend_i32_u (local.get $b)) (i64.const 4))))
      (local.set $dec_mvd_addr (i64.add (i64.const 0x70000) (i64.shl (i64.extend_i32_u (local.get $b)) (i64.const 2))))

      ;; Zero decoded 4x4 block
      (v128.store (local.get $dec_addr) (v128.const i8x16 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0))

      ;; Decode MVD pair
      (i32.store16 (local.get $dec_mvd_addr) (call $dec_mvd_comp (i32.const 48)))
      (i32.store16 (i64.add (local.get $dec_mvd_addr) (i64.const 2)) (call $dec_mvd_comp (i32.const 54)))

      ;; Decode coded_block_flag
      (if (call $dec_decision (i32.const 0))
        (then
          ;; Decode significance map, marking non-zero slots with 1
          (local.set $k (i32.const 0))
          (local.set $last_sig (i32.const 15))
          (block $dsig_done
            (loop $dsig_lp
              (if (call $dec_decision (i32.add (i32.const 1) (local.get $k)))
                (then
                  (i32.store8 (i64.add (local.get $dec_addr) (i64.extend_i32_u (local.get $k))) (i32.const 1))
                  (if (call $dec_decision (i32.add (i32.const 16) (local.get $k)))
                    (then
                      (local.set $last_sig (local.get $k))
                      (br $dsig_done)
                    )
                  )
                )
              )
              (local.set $k (i32.add (local.get $k) (i32.const 1)))
              (if (i32.eq (local.get $k) (i32.const 15))
                (then
                  (i32.store8 (i64.add (local.get $dec_addr) (i64.const 15)) (i32.const 1))
                  (local.set $last_sig (i32.const 15))
                  (br $dsig_done)
                )
              )
              (br $dsig_lp)
            )
          )

          ;; Decode coefficient levels in reverse order
          (local.set $gt1 (i32.const 0))
          (local.set $k (local.get $last_sig))
          (loop $dlvl_lp
            (if (i32.load8_u (i64.add (local.get $dec_addr) (i64.extend_i32_u (local.get $k))))
              (then
                (local.set $c (call $dec_coeff_level (local.get $gt1)))
                (i32.store8 (i64.add (local.get $dec_addr) (i64.extend_i32_u (local.get $k))) (local.get $c))
                (if (i32.or (i32.gt_s (local.get $c) (i32.const 1)) (i32.lt_s (local.get $c) (i32.const -1)))
                  (then
                    (local.set $gt1 (i32.add (local.get $gt1) (i32.const 1)))
                  )
                )
              )
            )
            (local.set $k (i32.sub (local.get $k) (i32.const 1)))
            (br_if $dlvl_lp (i32.ge_s (local.get $k) (i32.const 0)))
          )
        )
      )

      ;; Decode end_of_slice_flag terminate bin
      (if (i32.ne (call $dec_terminate) (i32.eq (local.get $b) (i32.const 1023)))
        (then
          (local.set $mismatches (i32.add (local.get $mismatches) (i32.const 1)))
        )
      )
      (local.set $b (i32.add (local.get $b) (i32.const 1)))
      (br_if $dec_blk_lp (i32.lt_s (local.get $b) (i32.const 1024)))
    )

    ;; 4. Lossless verification + relaxed-simd dot-product accumulator + bitstream hash
    (local.set $dot_acc (v128.const i32x4 0 0 0 0))
    ;; Strictly non-negative i7x16 weights in [1..16] -> 100% deterministic relaxed dot
    (local.set $weights (v128.const i8x16 16 15 14 13 12 11 10 9 8 7 6 5 4 3 2 1))
    (local.set $b (i32.const 0))
    (loop $ver_lp
      (local.set $blk_addr (i64.add (i64.const 0x1000) (i64.shl (i64.extend_i32_u (local.get $b)) (i64.const 4))))
      (local.set $dec_addr (i64.add (i64.const 0x60000) (i64.shl (i64.extend_i32_u (local.get $b)) (i64.const 4))))
      (local.set $v_blk (v128.load (local.get $blk_addr)))
      (local.set $v_dec (v128.load (local.get $dec_addr)))
      (if (v128.any_true (v128.xor (local.get $v_blk) (local.get $v_dec)))
        (then
          (local.set $mismatches (i32.add (local.get $mismatches) (i32.const 1)))
        )
      )
      (local.set $dot_acc (i32x4.relaxed_dot_i8x16_i7x16_add_s (local.get $v_dec) (local.get $weights) (local.get $dot_acc)))

      (local.set $mvd_addr (i64.add (i64.const 0x11000) (i64.shl (i64.extend_i32_u (local.get $b)) (i64.const 2))))
      (local.set $dec_mvd_addr (i64.add (i64.const 0x70000) (i64.shl (i64.extend_i32_u (local.get $b)) (i64.const 2))))
      (local.set $mx (i32.load (local.get $mvd_addr)))
      (local.set $my (i32.load (local.get $dec_mvd_addr)))
      (if (i32.ne (local.get $mx) (local.get $my))
        (then
          (local.set $mismatches (i32.add (local.get $mismatches) (i32.const 1)))
        )
      )
      (local.set $b (i32.add (local.get $b) (i32.const 1)))
      (br_if $ver_lp (i32.lt_s (local.get $b) (i32.const 1024)))
    )

    ;; Trap immediately if lossless roundtrip ever fails!
    (if (i32.ne (local.get $mismatches) (i32.const 0))
      (then (unreachable))
    )

    ;; Hash the entire encoded CABAC bitstream + length + SIMD dot accumulators
    (local.set $h (i64.const 0xcbf29ce484222325))
    (local.set $h (i64.mul (i64.xor (local.get $h) (local.get $bs_len)) (i64.const 0x100000001b3)))
    (local.set $p (i64.const 0))
    (block $hash_done
      (loop $hash_lp
        (br_if $hash_done (i64.ge_u (local.get $p) (local.get $bs_len)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.extend_i32_u (i32.load8_u (i64.add (i64.const 0x20000) (local.get $p)))))
            (i64.const 0x100000001b3)
          )
        )
        (local.set $p (i64.add (local.get $p) (i64.const 1)))
        (br $hash_lp)
      )
    )
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (i32x4.extract_lane 0 (local.get $dot_acc)))) (i64.const 0x100000001b3)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (i32x4.extract_lane 1 (local.get $dot_acc)))) (i64.const 0x100000001b3)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (i32x4.extract_lane 2 (local.get $dot_acc)))) (i64.const 0x100000001b3)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (i32x4.extract_lane 3 (local.get $dot_acc)))) (i64.const 0x100000001b3)))
    (local.get $h)
  )

  ;; ----------------------------------------------------------------------------
  ;; Public Entrypoint: Run 4 multi-QP CABAC slices (4,096 blocks, ~350k bins)
  ;; ----------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $acc i64)
    (local.set $acc (i64.const 0x84222325cbf29ce4))
    (local.set $acc (i64.xor (i64.mul (local.get $acc) (i64.const 0x100000001b3)) (call $run_slice (i32.const 18) (i64.const 0x1122334455667788))))
    (local.set $acc (i64.xor (i64.mul (local.get $acc) (i64.const 0x100000001b3)) (call $run_slice (i32.const 24) (i64.const 0x99aabbccddeeff01))))
    (local.set $acc (i64.xor (i64.mul (local.get $acc) (i64.const 0x100000001b3)) (call $run_slice (i32.const 30) (i64.const 0x3141592653589793))))
    (local.set $acc (i64.xor (i64.mul (local.get $acc) (i64.const 0x100000001b3)) (call $run_slice (i32.const 36) (i64.const 0x2718281828459045))))
    (local.get $acc)
  )
)
