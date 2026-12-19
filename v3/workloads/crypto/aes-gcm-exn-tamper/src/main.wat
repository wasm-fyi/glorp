(module
  ;; ==========================================================================
  ;; Wasm 3.0 GC Type Hierarchy & Typed Function References
  ;; ==========================================================================
  (rec
    (type $bytes (array (mut i8)))
    (type $rkeys (array (mut i32)))
    (type $cipher_fn (func
      (param (ref $rkeys))
      (param (ref $bytes)) (param i32)
      (param (ref $bytes)) (param i32)
    ))
    (type $gcm_ctx (struct
      (field $rk (ref $rkeys))
      (field $cipher (ref $cipher_fn))
      (field $h_hi i64)
      (field $h_lo i64)
      (field $ok_cnt (mut i32))
      (field $tamper_cnt (mut i32))
    ))
    (type $packet (struct
      (field $id i32)
      (field $iv (ref $bytes))
      (field $aad (ref $bytes))
      (field $ct (ref $bytes))
      (field $tag (ref $bytes))
    ))
    (type $tamper_report (struct
      (field $pkt_id i32)
      (field $diff_mask i32)
      (field $zeroed_len i32)
    ))
  )

  ;; ==========================================================================
  ;; Wasm 3.0 Typed Exception Tags (try_table / throw)
  ;; ==========================================================================
  (tag $tag_mismatch (param (ref $tamper_report)))
  (tag $bad_param (param i32))

  ;; Declare typed function reference target
  (elem declare func $aes128_encrypt_block)

  ;; Linear memory (1 page) for FIPS-197 S-box, Rcon, and 16-byte AES state scratch
  (memory 1)

  ;; FIPS-197 AES S-Box at offset 0..255
  (data (i32.const 0)
    "\63\7c\77\7b\f2\6b\6f\c5\30\01\67\2b\fe\d7\ab\76"
    "\ca\82\c9\7d\fa\59\47\f0\ad\d4\a2\af\9c\a4\72\c0"
    "\b7\fd\93\26\36\3f\f7\cc\34\a5\e5\f1\71\d8\31\15"
    "\04\c7\23\c3\18\96\05\9a\07\12\80\e2\eb\27\b2\75"
    "\09\83\2c\1a\1b\6e\5a\a0\52\3b\d6\b3\29\e3\2f\84"
    "\53\d1\00\ed\20\fc\b1\5b\6a\cb\be\39\4a\4c\58\cf"
    "\d0\ef\aa\fb\43\4d\33\85\45\f9\02\7f\50\3c\9f\a8"
    "\51\a3\40\8f\92\9d\38\f5\bc\b6\da\21\10\ff\f3\d2"
    "\cd\0c\13\ec\5f\97\44\17\c4\a7\7e\3d\64\5d\19\73"
    "\60\81\4f\dc\22\2a\90\88\46\ee\b8\14\de\5e\0b\db"
    "\e0\32\3a\0a\49\06\24\5c\c2\d3\ac\62\91\95\e4\79"
    "\e7\c8\37\6d\8d\d5\4e\a9\6c\56\f4\ea\65\7a\ae\08"
    "\ba\78\25\2e\1c\a6\b4\c6\e8\dd\74\1f\4b\bd\8b\8a"
    "\70\3e\b5\66\48\03\f6\0e\61\35\57\b9\86\c1\1d\9e"
    "\e1\f8\98\11\69\d9\8e\94\9b\1e\87\e9\ce\55\28\df"
    "\8c\a1\89\0d\bf\e6\42\68\41\99\2d\0f\b0\54\bb\16"
  )

  ;; AES Rcon[1..10] at offset 256..265
  (data (i32.const 256) "\01\02\04\08\10\20\40\80\1b\36")

  ;; NIST SP 800-38D Test Case 1 expected tag (K=0, IV=0, AAD="", PT="") at offset 272..287
  (data (i32.const 272) "\58\e2\fc\ce\fa\7e\30\61\36\7f\1d\57\a4\e7\45\5a")

  ;; ==========================================================================
  ;; Helper: GF(2^8) xtime for AES MixColumns
  ;; ==========================================================================
  (func $xtime (param $x i32) (result i32)
    (i32.and
      (i32.xor
        (i32.shl (local.get $x) (i32.const 1))
        (i32.and (i32.const 0x1b) (i32.sub (i32.const 0) (i32.shr_u (local.get $x) (i32.const 7))))
      )
      (i32.const 0xff)
    )
  )

  (func $sub_word (param $w i32) (result i32)
    (i32.or
      (i32.or
        (i32.shl (i32.load8_u (i32.and (i32.shr_u (local.get $w) (i32.const 24)) (i32.const 255))) (i32.const 24))
        (i32.shl (i32.load8_u (i32.and (i32.shr_u (local.get $w) (i32.const 16)) (i32.const 255))) (i32.const 16))
      )
      (i32.or
        (i32.shl (i32.load8_u (i32.and (i32.shr_u (local.get $w) (i32.const 8)) (i32.const 255))) (i32.const 8))
        (i32.load8_u (i32.and (local.get $w) (i32.const 255)))
      )
    )
  )

  ;; ==========================================================================
  ;; FIPS-197 AES-128 Key Expansion (16-byte GC array -> 44-word GC array)
  ;; ==========================================================================
  (func $aes128_expand_key (param $key (ref $bytes)) (result (ref $rkeys))
    (local $rk (ref $rkeys))
    (local $i i32)
    (local $tmp i32)
    (local $b0 i32)
    (local $b1 i32)
    (local $b2 i32)
    (local $b3 i32)

    (local.set $rk (array.new $rkeys (i32.const 0) (i32.const 44)))

    ;; Load initial 4 big-endian words from key
    (local.set $i (i32.const 0))
    (block $k0_done
      (loop $k0_lp
        (br_if $k0_done (i32.ge_u (local.get $i) (i32.const 4)))
        (local.set $b0 (array.get_u $bytes (local.get $key) (i32.shl (local.get $i) (i32.const 2))))
        (local.set $b1 (array.get_u $bytes (local.get $key) (i32.add (i32.shl (local.get $i) (i32.const 2)) (i32.const 1))))
        (local.set $b2 (array.get_u $bytes (local.get $key) (i32.add (i32.shl (local.get $i) (i32.const 2)) (i32.const 2))))
        (local.set $b3 (array.get_u $bytes (local.get $key) (i32.add (i32.shl (local.get $i) (i32.const 2)) (i32.const 3))))
        (array.set $rkeys (local.get $rk) (local.get $i)
          (i32.or
            (i32.or (i32.shl (local.get $b0) (i32.const 24)) (i32.shl (local.get $b1) (i32.const 16)))
            (i32.or (i32.shl (local.get $b2) (i32.const 8)) (local.get $b3))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $k0_lp)
      )
    )

    ;; Expand words 4..43
    (local.set $i (i32.const 4))
    (block $k1_done
      (loop $k1_lp
        (br_if $k1_done (i32.ge_u (local.get $i) (i32.const 44)))
        (local.set $tmp (array.get $rkeys (local.get $rk) (i32.sub (local.get $i) (i32.const 1))))
        (if (i32.eqz (i32.and (local.get $i) (i32.const 3)))
          (then
            ;; RotWord + SubWord + Rcon
            (local.set $tmp (call $sub_word (i32.rotl (local.get $tmp) (i32.const 8))))
            (local.set $tmp
              (i32.xor (local.get $tmp)
                (i32.shl
                  (i32.load8_u (i32.add (i32.const 255) (i32.shr_u (local.get $i) (i32.const 2))))
                  (i32.const 24)
                )
              )
            )
          )
        )
        (array.set $rkeys (local.get $rk) (local.get $i)
          (i32.xor (array.get $rkeys (local.get $rk) (i32.sub (local.get $i) (i32.const 4))) (local.get $tmp))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $k1_lp)
      )
    )

    (local.get $rk)
  )

  ;; Helper: XOR round key `round` into 16-byte state at linear memory [512..527]
  (func $add_round_key (param $rk (ref $rkeys)) (param $round i32)
    (local $c i32)
    (local $w i32)
    (local $base i32)
    (local.set $c (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $c) (i32.const 4)))
        (local.set $w (array.get $rkeys (local.get $rk) (i32.add (i32.shl (local.get $round) (i32.const 2)) (local.get $c))))
        (local.set $base (i32.add (i32.const 512) (i32.shl (local.get $c) (i32.const 2))))
        (i32.store8 (local.get $base)
          (i32.xor (i32.load8_u (local.get $base)) (i32.and (i32.shr_u (local.get $w) (i32.const 24)) (i32.const 255))))
        (i32.store8 (i32.add (local.get $base) (i32.const 1))
          (i32.xor (i32.load8_u (i32.add (local.get $base) (i32.const 1))) (i32.and (i32.shr_u (local.get $w) (i32.const 16)) (i32.const 255))))
        (i32.store8 (i32.add (local.get $base) (i32.const 2))
          (i32.xor (i32.load8_u (i32.add (local.get $base) (i32.const 2))) (i32.and (i32.shr_u (local.get $w) (i32.const 8)) (i32.const 255))))
        (i32.store8 (i32.add (local.get $base) (i32.const 3))
          (i32.xor (i32.load8_u (i32.add (local.get $base) (i32.const 3))) (i32.and (local.get $w) (i32.const 255))))
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; ==========================================================================
  ;; FIPS-197 AES-128 Block Cipher (Invoked via Typed Function Reference call_ref)
  ;; ==========================================================================
  (func $aes128_encrypt_block (type $cipher_fn)
    (param $rk (ref $rkeys))
    (param $in (ref $bytes)) (param $in_off i32)
    (param $out (ref $bytes)) (param $out_off i32)
    (local $i i32)
    (local $r i32)
    (local $t i32)
    (local $a0 i32)
    (local $a1 i32)
    (local $a2 i32)
    (local $a3 i32)
    (local $base i32)

    ;; Copy input block from GC array into linear memory state [512..527]
    (local.set $i (i32.const 0))
    (block $ld_done
      (loop $ld_lp
        (br_if $ld_done (i32.ge_u (local.get $i) (i32.const 16)))
        (i32.store8 (i32.add (i32.const 512) (local.get $i))
          (array.get_u $bytes (local.get $in) (i32.add (local.get $in_off) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $ld_lp)
      )
    )

    ;; Initial AddRoundKey (round 0)
    (call $add_round_key (local.get $rk) (i32.const 0))

    ;; Rounds 1..10
    (local.set $r (i32.const 1))
    (block $r_done
      (loop $r_lp
        (br_if $r_done (i32.gt_u (local.get $r) (i32.const 10)))

        ;; SubBytes
        (local.set $i (i32.const 0))
        (block $sb_done
          (loop $sb_lp
            (br_if $sb_done (i32.ge_u (local.get $i) (i32.const 16)))
            (i32.store8 (i32.add (i32.const 512) (local.get $i))
              (i32.load8_u (i32.load8_u (i32.add (i32.const 512) (local.get $i)))))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $sb_lp)
          )
        )

        ;; ShiftRows (in-place on state [512..527])
        ;; Row 1: (1, 5, 9, 13) <- (5, 9, 13, 1)
        (local.set $t (i32.load8_u (i32.const 513)))
        (i32.store8 (i32.const 513) (i32.load8_u (i32.const 517)))
        (i32.store8 (i32.const 517) (i32.load8_u (i32.const 521)))
        (i32.store8 (i32.const 521) (i32.load8_u (i32.const 525)))
        (i32.store8 (i32.const 525) (local.get $t))
        ;; Row 2: (2, 6, 10, 14) <- (10, 14, 2, 6)
        (local.set $t (i32.load8_u (i32.const 514)))
        (i32.store8 (i32.const 514) (i32.load8_u (i32.const 522)))
        (i32.store8 (i32.const 522) (local.get $t))
        (local.set $t (i32.load8_u (i32.const 518)))
        (i32.store8 (i32.const 518) (i32.load8_u (i32.const 526)))
        (i32.store8 (i32.const 526) (local.get $t))
        ;; Row 3: (3, 7, 11, 15) <- (15, 3, 7, 11)
        (local.set $t (i32.load8_u (i32.const 527)))
        (i32.store8 (i32.const 527) (i32.load8_u (i32.const 523)))
        (i32.store8 (i32.const 523) (i32.load8_u (i32.const 519)))
        (i32.store8 (i32.const 519) (i32.load8_u (i32.const 515)))
        (i32.store8 (i32.const 515) (local.get $t))

        ;; MixColumns (rounds 1..9 only)
        (if (i32.lt_u (local.get $r) (i32.const 10))
          (then
            (local.set $i (i32.const 0))
            (block $mc_done
              (loop $mc_lp
                (br_if $mc_done (i32.ge_u (local.get $i) (i32.const 4)))
                (local.set $base (i32.add (i32.const 512) (i32.shl (local.get $i) (i32.const 2))))
                (local.set $a0 (i32.load8_u (local.get $base)))
                (local.set $a1 (i32.load8_u (i32.add (local.get $base) (i32.const 1))))
                (local.set $a2 (i32.load8_u (i32.add (local.get $base) (i32.const 2))))
                (local.set $a3 (i32.load8_u (i32.add (local.get $base) (i32.const 3))))
                (local.set $t (i32.xor (i32.xor (local.get $a0) (local.get $a1)) (i32.xor (local.get $a2) (local.get $a3))))
                (i32.store8 (local.get $base)
                  (i32.xor (i32.xor (local.get $a0) (local.get $t)) (call $xtime (i32.xor (local.get $a0) (local.get $a1)))))
                (i32.store8 (i32.add (local.get $base) (i32.const 1))
                  (i32.xor (i32.xor (local.get $a1) (local.get $t)) (call $xtime (i32.xor (local.get $a1) (local.get $a2)))))
                (i32.store8 (i32.add (local.get $base) (i32.const 2))
                  (i32.xor (i32.xor (local.get $a2) (local.get $t)) (call $xtime (i32.xor (local.get $a2) (local.get $a3)))))
                (i32.store8 (i32.add (local.get $base) (i32.const 3))
                  (i32.xor (i32.xor (local.get $a3) (local.get $t)) (call $xtime (i32.xor (local.get $a3) (local.get $a0)))))
                (local.set $i (i32.add (local.get $i) (i32.const 1)))
                (br $mc_lp)
              )
            )
          )
        )

        ;; AddRoundKey
        (call $add_round_key (local.get $rk) (local.get $r))
        (local.set $r (i32.add (local.get $r) (i32.const 1)))
        (br $r_lp)
      )
    )

    ;; Copy encrypted state [512..527] back into GC output array
    (local.set $i (i32.const 0))
    (block $st_done
      (loop $st_lp
        (br_if $st_done (i32.ge_u (local.get $i) (i32.const 16)))
        (array.set $bytes (local.get $out) (i32.add (local.get $out_off) (local.get $i))
          (i32.load8_u (i32.add (i32.const 512) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $st_lp)
      )
    )
  )

  ;; ==========================================================================
  ;; NIST SP 800-38D GHASH over GF(2^128) (Multi-Value i64 Pair)
  ;; ==========================================================================
  (func $bytes_to_u128_be (param $arr (ref $bytes)) (param $off i32) (result i64 i64)
    (local $len i32)
    (local $hi i64)
    (local $lo i64)
    (local $i i32)
    (local $b i64)

    (local.set $len (array.len (local.get $arr)))
    (local.set $hi (i64.const 0))
    (local.set $lo (i64.const 0))

    (local.set $i (i32.const 0))
    (block $h_done
      (loop $h_lp
        (br_if $h_done (i32.ge_u (local.get $i) (i32.const 8)))
        (if (i32.lt_u (i32.add (local.get $off) (local.get $i)) (local.get $len))
          (then
            (local.set $b (i64.extend_i32_u (array.get_u $bytes (local.get $arr) (i32.add (local.get $off) (local.get $i)))))
          )
          (else (local.set $b (i64.const 0)))
        )
        (local.set $hi (i64.or (i64.shl (local.get $hi) (i64.const 8)) (local.get $b)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $h_lp)
      )
    )

    (local.set $i (i32.const 0))
    (block $l_done
      (loop $l_lp
        (br_if $l_done (i32.ge_u (local.get $i) (i32.const 8)))
        (if (i32.lt_u (i32.add (local.get $off) (i32.add (local.get $i) (i32.const 8))) (local.get $len))
          (then
            (local.set $b
              (i64.extend_i32_u
                (array.get_u $bytes (local.get $arr) (i32.add (local.get $off) (i32.add (local.get $i) (i32.const 8))))))
          )
          (else (local.set $b (i64.const 0)))
        )
        (local.set $lo (i64.or (i64.shl (local.get $lo) (i64.const 8)) (local.get $b)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $l_lp)
      )
    )

    (local.get $hi)
    (local.get $lo)
  )

  (func $gf128_mul (param $x_hi i64) (param $x_lo i64) (param $y_hi i64) (param $y_lo i64) (result i64 i64)
    (local $z_hi i64)
    (local $z_lo i64)
    (local $v_hi i64)
    (local $v_lo i64)
    (local $i i32)
    (local $bit i64)
    (local $lsb i64)

    (local.set $z_hi (i64.const 0))
    (local.set $z_lo (i64.const 0))
    (local.set $v_hi (local.get $y_hi))
    (local.set $v_lo (local.get $y_lo))

    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 128)))

        (if (i32.lt_u (local.get $i) (i32.const 64))
          (then
            (local.set $bit
              (i64.and
                (i64.shr_u (local.get $x_hi) (i64.extend_i32_u (i32.sub (i32.const 63) (local.get $i))))
                (i64.const 1)
              )
            )
          )
          (else
            (local.set $bit
              (i64.and
                (i64.shr_u (local.get $x_lo) (i64.extend_i32_u (i32.sub (i32.const 127) (local.get $i))))
                (i64.const 1)
              )
            )
          )
        )

        (if (i64.ne (local.get $bit) (i64.const 0))
          (then
            (local.set $z_hi (i64.xor (local.get $z_hi) (local.get $v_hi)))
            (local.set $z_lo (i64.xor (local.get $z_lo) (local.get $v_lo)))
          )
        )

        (local.set $lsb (i64.and (local.get $v_lo) (i64.const 1)))
        (local.set $v_lo (i64.or (i64.shr_u (local.get $v_lo) (i64.const 1)) (i64.shl (local.get $v_hi) (i64.const 63))))
        (local.set $v_hi (i64.shr_u (local.get $v_hi) (i64.const 1)))
        (if (i64.ne (local.get $lsb) (i64.const 0))
          (then
            ;; Reduction polynomial R = 0xE100000000000000
            (local.set $v_hi (i64.xor (local.get $v_hi) (i64.const 0xe100000000000000)))
          )
        )

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )

    (local.get $z_hi)
    (local.get $z_lo)
  )

  (func $ghash_absorb
    (param $y_hi i64) (param $y_lo i64)
    (param $h_hi i64) (param $h_lo i64)
    (param $data (ref $bytes))
    (result i64 i64)
    (local $len i32)
    (local $off i32)
    (local $b_hi i64)
    (local $b_lo i64)

    (local.set $len (array.len (local.get $data)))
    (local.set $off (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $off) (local.get $len)))
        (call $bytes_to_u128_be (local.get $data) (local.get $off))
        (local.set $b_lo)
        (local.set $b_hi)
        (call $gf128_mul
          (i64.xor (local.get $y_hi) (local.get $b_hi))
          (i64.xor (local.get $y_lo) (local.get $b_lo))
          (local.get $h_hi)
          (local.get $h_lo)
        )
        (local.set $y_lo)
        (local.set $y_hi)
        (local.set $off (i32.add (local.get $off) (i32.const 16)))
        (br $lp)
      )
    )

    (local.get $y_hi)
    (local.get $y_lo)
  )

  (func $ghash
    (param $h_hi i64) (param $h_lo i64)
    (param $aad (ref $bytes)) (param $ct (ref $bytes))
    (result i64 i64)
    (local $y_hi i64)
    (local $y_lo i64)

    (call $ghash_absorb (i64.const 0) (i64.const 0) (local.get $h_hi) (local.get $h_lo) (local.get $aad))
    (local.set $y_lo)
    (local.set $y_hi)

    (call $ghash_absorb (local.get $y_hi) (local.get $y_lo) (local.get $h_hi) (local.get $h_lo) (local.get $ct))
    (local.set $y_lo)
    (local.set $y_hi)

    ;; Final length block: (len(AAD)*8 || len(CT)*8)
    (call $gf128_mul
      (i64.xor (local.get $y_hi) (i64.shl (i64.extend_i32_u (array.len (local.get $aad))) (i64.const 3)))
      (i64.xor (local.get $y_lo) (i64.shl (i64.extend_i32_u (array.len (local.get $ct))) (i64.const 3)))
      (local.get $h_hi)
      (local.get $h_lo)
    )
  )

  ;; ==========================================================================
  ;; AES-128-GCM Context Initialization, GCTR, Tag Computation, Seal & Open
  ;; ==========================================================================
  (func $gcm_init (param $key (ref $bytes)) (result (ref $gcm_ctx))
    (local $rk (ref $rkeys))
    (local $zero (ref $bytes))
    (local $h_blk (ref $bytes))
    (local $h_hi i64)
    (local $h_lo i64)
    (local $cipher (ref $cipher_fn))

    (if (i32.ne (array.len (local.get $key)) (i32.const 16))
      (then (throw $bad_param (i32.const 10)))
    )
    (local.set $rk (call $aes128_expand_key (local.get $key)))
    (local.set $cipher (ref.func $aes128_encrypt_block))
    (local.set $zero (array.new $bytes (i32.const 0) (i32.const 16)))
    (local.set $h_blk (array.new $bytes (i32.const 0) (i32.const 16)))

    ;; H = AES_K(0^128) via typed call_ref
    (call_ref $cipher_fn
      (local.get $rk) (local.get $zero) (i32.const 0) (local.get $h_blk) (i32.const 0)
      (local.get $cipher)
    )
    (call $bytes_to_u128_be (local.get $h_blk) (i32.const 0))
    (local.set $h_lo)
    (local.set $h_hi)

    (struct.new $gcm_ctx
      (local.get $rk)
      (local.get $cipher)
      (local.get $h_hi)
      (local.get $h_lo)
      (i32.const 0)
      (i32.const 0)
    )
  )

  ;; Build counter block CB = IV[0..11] || big-endian u32(ctr)
  (func $set_ctr_block (param $cb (ref $bytes)) (param $iv (ref $bytes)) (param $ctr i32)
    (array.copy $bytes $bytes (local.get $cb) (i32.const 0) (local.get $iv) (i32.const 0) (i32.const 12))
    (array.set $bytes (local.get $cb) (i32.const 12) (i32.shr_u (local.get $ctr) (i32.const 24)))
    (array.set $bytes (local.get $cb) (i32.const 13) (i32.shr_u (local.get $ctr) (i32.const 16)))
    (array.set $bytes (local.get $cb) (i32.const 14) (i32.shr_u (local.get $ctr) (i32.const 8)))
    (array.set $bytes (local.get $cb) (i32.const 15) (local.get $ctr))
  )

  ;; AES-128-CTR (GCTR) starting at counter 2
  (func $gcm_gctr
    (param $ctx (ref $gcm_ctx))
    (param $iv (ref $bytes))
    (param $in (ref $bytes))
    (param $out (ref $bytes))
    (local $cb (ref $bytes))
    (local $ks (ref $bytes))
    (local $len i32)
    (local $off i32)
    (local $ctr i32)
    (local $j i32)
    (local $chunk i32)

    (local.set $cb (array.new $bytes (i32.const 0) (i32.const 16)))
    (local.set $ks (array.new $bytes (i32.const 0) (i32.const 16)))
    (local.set $len (array.len (local.get $in)))
    (local.set $off (i32.const 0))
    (local.set $ctr (i32.const 2))

    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $off) (local.get $len)))
        (call $set_ctr_block (local.get $cb) (local.get $iv) (local.get $ctr))
        (call_ref $cipher_fn
          (struct.get $gcm_ctx $rk (local.get $ctx))
          (local.get $cb) (i32.const 0)
          (local.get $ks) (i32.const 0)
          (struct.get $gcm_ctx $cipher (local.get $ctx))
        )
        (local.set $chunk (i32.sub (local.get $len) (local.get $off)))
        (if (i32.gt_u (local.get $chunk) (i32.const 16))
          (then (local.set $chunk (i32.const 16)))
        )
        (local.set $j (i32.const 0))
        (block $x_done
          (loop $x_lp
            (br_if $x_done (i32.ge_u (local.get $j) (local.get $chunk)))
            (array.set $bytes (local.get $out) (i32.add (local.get $off) (local.get $j))
              (i32.xor
                (array.get_u $bytes (local.get $in) (i32.add (local.get $off) (local.get $j)))
                (array.get_u $bytes (local.get $ks) (local.get $j))
              )
            )
            (local.set $j (i32.add (local.get $j) (i32.const 1)))
            (br $x_lp)
          )
        )
        (local.set $off (i32.add (local.get $off) (i32.const 16)))
        (local.set $ctr (i32.add (local.get $ctr) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Compute 16-byte GMAC authentication tag T = AES_K(IV || 1) XOR GHASH(H, AAD, CT)
  (func $gcm_compute_tag
    (param $ctx (ref $gcm_ctx))
    (param $iv (ref $bytes))
    (param $aad (ref $bytes))
    (param $ct (ref $bytes))
    (result (ref $bytes))
    (local $j0 (ref $bytes))
    (local $ek0 (ref $bytes))
    (local $tag (ref $bytes))
    (local $s_hi i64)
    (local $s_lo i64)
    (local $k_hi i64)
    (local $k_lo i64)
    (local $t_hi i64)
    (local $t_lo i64)
    (local $i i32)

    (local.set $j0 (array.new $bytes (i32.const 0) (i32.const 16)))
    (local.set $ek0 (array.new $bytes (i32.const 0) (i32.const 16)))
    (local.set $tag (array.new $bytes (i32.const 0) (i32.const 16)))

    (call $set_ctr_block (local.get $j0) (local.get $iv) (i32.const 1))
    (call_ref $cipher_fn
      (struct.get $gcm_ctx $rk (local.get $ctx))
      (local.get $j0) (i32.const 0)
      (local.get $ek0) (i32.const 0)
      (struct.get $gcm_ctx $cipher (local.get $ctx))
    )

    (call $ghash
      (struct.get $gcm_ctx $h_hi (local.get $ctx))
      (struct.get $gcm_ctx $h_lo (local.get $ctx))
      (local.get $aad)
      (local.get $ct)
    )
    (local.set $s_lo)
    (local.set $s_hi)

    (call $bytes_to_u128_be (local.get $ek0) (i32.const 0))
    (local.set $k_lo)
    (local.set $k_hi)

    (local.set $t_hi (i64.xor (local.get $s_hi) (local.get $k_hi)))
    (local.set $t_lo (i64.xor (local.get $s_lo) (local.get $k_lo)))

    (local.set $i (i32.const 0))
    (block $w_done
      (loop $w_lp
        (br_if $w_done (i32.ge_u (local.get $i) (i32.const 8)))
        (array.set $bytes (local.get $tag) (local.get $i)
          (i32.wrap_i64 (i64.shr_u (local.get $t_hi) (i64.extend_i32_u (i32.mul (i32.sub (i32.const 7) (local.get $i)) (i32.const 8))))))
        (array.set $bytes (local.get $tag) (i32.add (local.get $i) (i32.const 8))
          (i32.wrap_i64 (i64.shr_u (local.get $t_lo) (i64.extend_i32_u (i32.mul (i32.sub (i32.const 7) (local.get $i)) (i32.const 8))))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $w_lp)
      )
    )

    (local.get $tag)
  )

  ;; AEAD Seal: encrypt plaintext and attach 16-byte GMAC authentication tag
  (func $aead_seal
    (param $ctx (ref $gcm_ctx))
    (param $pkt_id i32)
    (param $iv (ref $bytes))
    (param $aad (ref $bytes))
    (param $pt (ref $bytes))
    (result (ref $packet))
    (local $ct (ref $bytes))
    (local $tag (ref $bytes))

    (if (i32.ne (array.len (local.get $iv)) (i32.const 12))
      (then (throw $bad_param (i32.const 11)))
    )
    (local.set $ct (array.new $bytes (i32.const 0) (array.len (local.get $pt))))
    (call $gcm_gctr (local.get $ctx) (local.get $iv) (local.get $pt) (local.get $ct))
    (local.set $tag (call $gcm_compute_tag (local.get $ctx) (local.get $iv) (local.get $aad) (local.get $ct)))

    (struct.new $packet (local.get $pkt_id) (local.get $iv) (local.get $aad) (local.get $ct) (local.get $tag))
  )

  ;; Fail-Closed AEAD Open:
  ;; Decrypts into pt_out, verifies 16-byte GMAC tag in constant time, and upon
  ;; ANY mismatch ZEROS the entire pt_out buffer and throws typed `$tag_mismatch`!
  (func $aead_open
    (param $ctx (ref $gcm_ctx))
    (param $pkt (ref $packet))
    (param $pt_out (ref $bytes))
    (local $iv (ref $bytes))
    (local $aad (ref $bytes))
    (local $ct (ref $bytes))
    (local $rx_tag (ref $bytes))
    (local $exp_tag (ref $bytes))
    (local $i i32)
    (local $diff i32)

    (local.set $iv (struct.get $packet $iv (local.get $pkt)))
    (local.set $aad (struct.get $packet $aad (local.get $pkt)))
    (local.set $ct (struct.get $packet $ct (local.get $pkt)))
    (local.set $rx_tag (struct.get $packet $tag (local.get $pkt)))

    (if (i32.ne (array.len (local.get $iv)) (i32.const 12))
      (then (throw $bad_param (i32.const 21)))
    )
    (if (i32.ne (array.len (local.get $rx_tag)) (i32.const 16))
      (then (throw $bad_param (i32.const 22)))
    )
    (if (i32.ne (array.len (local.get $pt_out)) (array.len (local.get $ct)))
      (then (throw $bad_param (i32.const 23)))
    )

    ;; Decrypt ciphertext into plaintext buffer
    (call $gcm_gctr (local.get $ctx) (local.get $iv) (local.get $ct) (local.get $pt_out))

    ;; Compute expected GMAC tag and compare in constant time
    (local.set $exp_tag (call $gcm_compute_tag (local.get $ctx) (local.get $iv) (local.get $aad) (local.get $ct)))
    (local.set $diff (i32.const 0))
    (local.set $i (i32.const 0))
    (block $cmp_done
      (loop $cmp_lp
        (br_if $cmp_done (i32.ge_u (local.get $i) (i32.const 16)))
        (local.set $diff
          (i32.or (local.get $diff)
            (i32.xor
              (array.get_u $bytes (local.get $exp_tag) (local.get $i))
              (array.get_u $bytes (local.get $rx_tag) (local.get $i))
            )
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $cmp_lp)
      )
    )

    ;; Fail-closed tamper enforcement: zero plaintext buffer + throw typed exception
    (if (i32.ne (local.get $diff) (i32.const 0))
      (then
        (struct.set $gcm_ctx $tamper_cnt (local.get $ctx)
          (i32.add (struct.get $gcm_ctx $tamper_cnt (local.get $ctx)) (i32.const 1)))
        (array.fill $bytes (local.get $pt_out) (i32.const 0) (i32.const 0) (array.len (local.get $pt_out)))
        (throw $tag_mismatch
          (struct.new $tamper_report
            (struct.get $packet $id (local.get $pkt))
            (local.get $diff)
            (array.len (local.get $pt_out))
          )
        )
      )
    )

    (struct.set $gcm_ctx $ok_cnt (local.get $ctx)
      (i32.add (struct.get $gcm_ctx $ok_cnt (local.get $ctx)) (i32.const 1)))
  )

  ;; ==========================================================================
  ;; Deterministic PRNG & GC Byte Buffer Helpers
  ;; ==========================================================================
  (func $fill_prng (param $arr (ref $bytes)) (param $seed i32) (result i32)
    (local $len i32)
    (local $i i32)
    (local $x i32)
    (local.set $len (array.len (local.get $arr)))
    (local.set $x (local.get $seed))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 13))))
        (local.set $x (i32.xor (local.get $x) (i32.shr_u (local.get $x) (i32.const 17))))
        (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 5))))
        (array.set $bytes (local.get $arr) (local.get $i) (local.get $x))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $x)
  )

  (func $check_all_zero (param $arr (ref $bytes)) (result i32)
    (local $len i32)
    (local $i i32)
    (local $acc i32)
    (local.set $len (array.len (local.get $arr)))
    (local.set $acc (i32.const 0))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $acc (i32.or (local.get $acc) (array.get_u $bytes (local.get $arr) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (i32.eqz (local.get $acc))
  )

  (func $check_equal (param $a (ref $bytes)) (param $b (ref $bytes)) (result i32)
    (local $len i32)
    (local $i i32)
    (local $diff i32)
    (local.set $len (array.len (local.get $a)))
    (if (i32.ne (local.get $len) (array.len (local.get $b)))
      (then (return (i32.const 0)))
    )
    (local.set $diff (i32.const 0))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $diff
          (i32.or (local.get $diff)
            (i32.xor
              (array.get_u $bytes (local.get $a) (local.get $i))
              (array.get_u $bytes (local.get $b) (local.get $i))
            )
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (i32.eqz (local.get $diff))
  )

  (func $fnv_mix_u32 (param $h i32) (param $v i32) (result i32)
    (i32.mul (i32.xor (local.get $h) (local.get $v)) (i32.const 16777619))
  )

  (func $fnv_mix_bytes (param $h i32) (param $arr (ref $bytes)) (result i32)
    (local $len i32)
    (local $i i32)
    (local.set $len (array.len (local.get $arr)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $h
          (i32.mul
            (i32.xor (local.get $h) (array.get_u $bytes (local.get $arr) (local.get $i)))
            (i32.const 16777619)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )

  ;; ==========================================================================
  ;; NIST SP 800-38D Test Case 1 Self-Check (K=0, IV=0, AAD="", PT="")
  ;; Expected GMAC Tag: 58e2fccefa7e3061367f1d57a4e7455a
  ;; ==========================================================================
  (func $verify_nist_kat (result i32)
    (local $zkey (ref $bytes))
    (local $ziv (ref $bytes))
    (local $empty (ref $bytes))
    (local $ctx (ref $gcm_ctx))
    (local $pkt (ref $packet))
    (local $tag (ref $bytes))
    (local $i i32)

    (local.set $zkey (array.new $bytes (i32.const 0) (i32.const 16)))
    (local.set $ziv (array.new $bytes (i32.const 0) (i32.const 12)))
    (local.set $empty (array.new $bytes (i32.const 0) (i32.const 0)))
    (local.set $ctx (call $gcm_init (local.get $zkey)))
    (local.set $pkt (call $aead_seal (local.get $ctx) (i32.const 0) (local.get $ziv) (local.get $empty) (local.get $empty)))
    (local.set $tag (struct.get $packet $tag (local.get $pkt)))

    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 16)))
        (if
          (i32.ne
            (array.get_u $bytes (local.get $tag) (local.get $i))
            (i32.load8_u (i32.add (i32.const 272) (local.get $i)))
          )
          (then (return (i32.const 0)))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (i32.const 1)
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure, Idempotent, Zero Imports)
  ;; ==========================================================================
  (func (export "benchmark") (result i32)
    (local $key (ref $bytes))
    (local $ctx (ref $gcm_ctx))
    (local $iv (ref $bytes))
    (local $aad (ref $bytes))
    (local $pt (ref $bytes))
    (local $pt_out (ref $bytes))
    (local $bad_iv (ref $bytes))
    (local $pkt (ref $packet))
    (local $rep (ref $tamper_report))
    (local $rng i32)
    (local $acc i32)
    (local $round i32)
    (local $pidx i32)
    (local $pt_len i32)
    (local $aad_len i32)
    (local $mode i32)
    (local $bad_code i32)
    (local $pos i32)

    ;; Mandatory NIST SP 800-38D KAT verification
    (if (i32.eqz (call $verify_nist_kat))
      (then (return (i32.const 0xDEAD0001)))
    )

    (local.set $rng (i32.const 0xAEAD1280))
    (local.set $acc (i32.const 2166136261))
    (local.set $key (array.new $bytes (i32.const 0) (i32.const 16)))

    ;; 8 rounds x 10 packets (authentic + 4 tamper classes + bad-param exception)
    (local.set $round (i32.const 0))
    (block $rounds_done
      (loop $round_lp
        (br_if $rounds_done (i32.ge_u (local.get $round) (i32.const 8)))

        (local.set $rng (call $fill_prng (local.get $key) (local.get $rng)))
        (local.set $ctx (call $gcm_init (local.get $key)))

        (local.set $pidx (i32.const 0))
        (block $pkts_done
          (loop $pkt_lp
            (br_if $pkts_done (i32.ge_u (local.get $pidx) (i32.const 10)))

            ;; Vary plaintext length (16, 29, 48, 73, 113) and AAD length (0, 13, 24, 37)
            (local.set $pt_len
              (i32.add (i32.const 16) (i32.mul (i32.rem_u (local.get $pidx) (i32.const 5)) (i32.const 23))))
            (local.set $aad_len
              (i32.mul (i32.and (local.get $pidx) (i32.const 3)) (i32.const 13)))

            (local.set $iv (array.new $bytes (i32.const 0) (i32.const 12)))
            (local.set $aad (array.new $bytes (i32.const 0) (local.get $aad_len)))
            (local.set $pt (array.new $bytes (i32.const 0) (local.get $pt_len)))
            (local.set $pt_out (array.new $bytes (i32.const 0xAA) (local.get $pt_len)))

            (local.set $rng (call $fill_prng (local.get $iv) (local.get $rng)))
            (local.set $rng (call $fill_prng (local.get $aad) (local.get $rng)))
            (local.set $rng (call $fill_prng (local.get $pt) (local.get $rng)))

            ;; Seal authentic packet
            (local.set $pkt
              (call $aead_seal (local.get $ctx)
                (i32.add (i32.mul (local.get $round) (i32.const 16)) (local.get $pidx))
                (local.get $iv) (local.get $aad) (local.get $pt)
              )
            )

            ;; Mode 0..4: 0=authentic, 1=CT bit flip, 2=AAD tamper, 3=Tag tamper, 4=IV tamper
            (local.set $mode (i32.rem_u (local.get $pidx) (i32.const 5)))
            (if (i32.eq (local.get $mode) (i32.const 1))
              (then
                (local.set $pos (i32.rem_u (local.get $round) (local.get $pt_len)))
                (array.set $bytes (struct.get $packet $ct (local.get $pkt)) (local.get $pos)
                  (i32.xor (array.get_u $bytes (struct.get $packet $ct (local.get $pkt)) (local.get $pos)) (i32.const 0x01)))
              )
            )
            (if (i32.eq (local.get $mode) (i32.const 2))
              (then
                (if (i32.gt_u (local.get $aad_len) (i32.const 0))
                  (then
                    (local.set $pos (i32.rem_u (local.get $round) (local.get $aad_len)))
                    (array.set $bytes (struct.get $packet $aad (local.get $pkt)) (local.get $pos)
                      (i32.xor (array.get_u $bytes (struct.get $packet $aad (local.get $pkt)) (local.get $pos)) (i32.const 0x80)))
                  )
                  (else
                    ;; Empty AAD case: flip tag byte instead so mode 2 always tampers
                    (array.set $bytes (struct.get $packet $tag (local.get $pkt)) (i32.const 0)
                      (i32.xor (array.get_u $bytes (struct.get $packet $tag (local.get $pkt)) (i32.const 0)) (i32.const 0x40)))
                  )
                )
              )
            )
            (if (i32.eq (local.get $mode) (i32.const 3))
              (then
                (array.set $bytes (struct.get $packet $tag (local.get $pkt)) (i32.const 15)
                  (i32.xor (array.get_u $bytes (struct.get $packet $tag (local.get $pkt)) (i32.const 15)) (i32.const 0x04)))
              )
            )
            (if (i32.eq (local.get $mode) (i32.const 4))
              (then
                (array.set $bytes (struct.get $packet $iv (local.get $pkt)) (i32.const 0)
                  (i32.xor (array.get_u $bytes (struct.get $packet $iv (local.get $pkt)) (i32.const 0)) (i32.const 0x20)))
              )
            )

            ;; Verify & decrypt under Wasm 3.0 try_table exception handler
            (block $after_pkt
              (block $on_bad (result i32)
                (block $on_tamper (result (ref $tamper_report))
                  (try_table
                    (catch $tag_mismatch $on_tamper)
                    (catch $bad_param $on_bad)
                    (call $aead_open (local.get $ctx) (local.get $pkt) (local.get $pt_out))
                    ;; Must only succeed when mode == 0 (authentic packet)
                    (if (i32.ne (local.get $mode) (i32.const 0))
                      (then (return (i32.const 0xDEAD0002)))
                    )
                    ;; Assert exact plaintext round-trip match
                    (if (i32.eqz (call $check_equal (local.get $pt) (local.get $pt_out)))
                      (then (return (i32.const 0xDEAD0003)))
                    )
                    (local.set $acc (call $fnv_mix_bytes (local.get $acc) (local.get $pt_out)))
                    (local.set $acc (call $fnv_mix_bytes (local.get $acc) (struct.get $packet $tag (local.get $pkt))))
                    (br $after_pkt)
                  )
                  (unreachable)
                )
                ;; Caught $tag_mismatch (tamper_report)
                (local.set $rep)
                ;; Must only throw on tampered packets (mode != 0)
                (if (i32.eqz (local.get $mode))
                  (then (return (i32.const 0xDEAD0004)))
                )
                ;; Assert fail-closed zeroization of pt_out!
                (if (i32.eqz (call $check_all_zero (local.get $pt_out)))
                  (then (return (i32.const 0xDEAD0005)))
                )
                (local.set $acc (call $fnv_mix_u32 (local.get $acc) (struct.get $tamper_report $pkt_id (local.get $rep))))
                (local.set $acc (call $fnv_mix_u32 (local.get $acc) (struct.get $tamper_report $diff_mask (local.get $rep))))
                (local.set $acc (call $fnv_mix_u32 (local.get $acc) (struct.get $tamper_report $zeroed_len (local.get $rep))))
                (br $after_pkt)
              )
              ;; Caught $bad_param
              (local.set $bad_code)
              (return (i32.add (i32.const 0xDEAD0100) (local.get $bad_code)))
            )

            (local.set $pidx (i32.add (local.get $pidx) (i32.const 1)))
            (br $pkt_lp)
          )
        )

        ;; Exercise $bad_param handler with malformed 8-byte IV once per round
        (local.set $bad_iv (array.new $bytes (i32.const 7) (i32.const 8)))
        (block $after_bad
          (block $caught_bad (result i32)
            (try_table (catch $bad_param $caught_bad)
              (drop (call $aead_seal (local.get $ctx) (i32.const 999) (local.get $bad_iv) (local.get $key) (local.get $key)))
              (return (i32.const 0xDEAD0006))
            )
            (unreachable)
          )
          (local.set $bad_code)
          (local.set $acc (call $fnv_mix_u32 (local.get $acc) (local.get $bad_code)))
        )

        ;; Verify expected per-round authentic & tamper counts (2 ok, 8 tampered)
        (if
          (i32.or
            (i32.ne (struct.get $gcm_ctx $ok_cnt (local.get $ctx)) (i32.const 2))
            (i32.ne (struct.get $gcm_ctx $tamper_cnt (local.get $ctx)) (i32.const 8))
          )
          (then (return (i32.const 0xDEAD0007)))
        )
        (local.set $acc (call $fnv_mix_u32 (local.get $acc) (struct.get $gcm_ctx $ok_cnt (local.get $ctx))))
        (local.set $acc (call $fnv_mix_u32 (local.get $acc) (struct.get $gcm_ctx $tamper_cnt (local.get $ctx))))

        (local.set $round (i32.add (local.get $round) (i32.const 1)))
        (br $round_lp)
      )
    )

    (local.get $acc)
  )
)
