(module
  ;; ==========================================================================
  ;; Key-Isolated ChaCha20-Poly1305 AEAD Vault (RFC 8439)
  ;; Wasm 3.0 Features: multi-memory, branch-hinting
  ;;
  ;; Memory 0 ($io_mem, exported):
  ;;   Untrusted I/O linear memory holding plaintext, ciphertext, AAD, tags,
  ;;   and decrypted output buffers.
  ;;
  ;; Memory 1 ($vault_mem, NON-EXPORTED):
  ;;   Isolated cryptographic enclave confining the 16-slot key table,
  ;;   ChaCha20 state matrices, keystream blocks, and Poly1305 one-time keys.
  ;;   Out-of-bounds reads in memory 0 can never access memory 1.
  ;; ==========================================================================

  (memory $io_mem (export "memory") 2)
  (memory $vault_mem 1)

  ;; Memory 0 ($io_mem) layout:
  ;;   0x0000..0x00FF : RFC 8439 Section 2.8.2 test vector plaintext (114 B) & AAD (12 B)
  ;;   0x0100..0x01FF : RFC 8439 expected Poly1305 tag (16 B) & ciphertext/output scratch
  ;;   0x1000..0x1FFF : Plaintext buffer (up to 4096 B)
  ;;   0x2000..0x2FFF : Ciphertext buffer (up to 4096 B)
  ;;   0x3000..0x3FFF : Decrypted output buffer (up to 4096 B)
  ;;   0x4000..0x41FF : Associated Data (AAD) buffer (up to 512 B)
  ;;   0x4200..0x423F : Tag buffer (16 B) + scratch tag (16 B)
  ;;
  ;; Memory 1 ($vault_mem) layout (strictly non-exported):
  ;;   0x0000..0x03FF : 16 key slots x 64 bytes each:
  ;;                      [+0..+31]  256-bit ChaCha20 key (8 x u32 LE)
  ;;                      [+32..+43] 96-bit base nonce (3 x u32 LE)
  ;;                      [+44..+47] slot flags (bit 0 = active, bits 8..15 = version)
  ;;                      [+48..+63] rotation counter / domain tag
  ;;   0x0800..0x083F : ChaCha20 initial state (16 x u32)
  ;;   0x0840..0x087F : ChaCha20 working state (16 x u32)
  ;;   0x0880..0x08BF : ChaCha20 keystream output block (64 B)
  ;;   0x08C0..0x08FF : Poly1305 one-time key r||s (32 B) + 16-byte block staging buffer
  ;;   0x0900..0x091F : Poly1305 computed tag (16 B)

  ;; Official RFC 8439 Section 2.8.2 plaintext (114 bytes) at io_mem 0x0000
  (data (memory $io_mem) (i32.const 0)
    "Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it."
  )
  ;; Official RFC 8439 Section 2.8.2 AAD (12 bytes) at io_mem 0x0080
  (data (memory $io_mem) (i32.const 128)
    "\50\51\52\53\c0\c1\c2\c3\c4\c5\c6\c7"
  )
  ;; Official RFC 8439 Section 2.8.2 expected Poly1305 tag (16 bytes) at io_mem 0x00A0
  (data (memory $io_mem) (i32.const 160)
    "\1a\e1\0b\59\4f\09\e2\6a\7e\90\2e\cb\d0\60\06\91"
  )

  ;; Official RFC 8439 Section 2.8.2 key (32 B) + nonce (12 B) + active flag (1) in vault_mem slot 0
  (data (memory $vault_mem) (i32.const 0)
    "\80\81\82\83\84\85\86\87\88\89\8a\8b\8c\8d\8e\8f"
    "\90\91\92\93\94\95\96\97\98\99\9a\9b\9c\9d\9e\9f"
    "\07\00\00\00\40\41\42\43\44\45\46\47"
    "\01\00\00\00"
  )

  ;; ==========================================================================
  ;; ChaCha20 Quarter Round operating strictly on $vault_mem working state (0x0840)
  ;; ==========================================================================
  (func $qround (param $ia i32) (param $ib i32) (param $ic i32) (param $id i32)
    (local $a i32)
    (local $b i32)
    (local $c i32)
    (local $d i32)
    (local $pa i32)
    (local $pb i32)
    (local $pc i32)
    (local $pd i32)

    (local.set $pa (i32.add (i32.const 2112) (i32.shl (local.get $ia) (i32.const 2))))
    (local.set $pb (i32.add (i32.const 2112) (i32.shl (local.get $ib) (i32.const 2))))
    (local.set $pc (i32.add (i32.const 2112) (i32.shl (local.get $ic) (i32.const 2))))
    (local.set $pd (i32.add (i32.const 2112) (i32.shl (local.get $id) (i32.const 2))))

    (local.set $a (i32.load $vault_mem (local.get $pa)))
    (local.set $b (i32.load $vault_mem (local.get $pb)))
    (local.set $c (i32.load $vault_mem (local.get $pc)))
    (local.set $d (i32.load $vault_mem (local.get $pd)))

    ;; a += b; d ^= a; d <<<= 16
    (local.set $a (i32.add (local.get $a) (local.get $b)))
    (local.set $d (i32.rotl (i32.xor (local.get $d) (local.get $a)) (i32.const 16)))
    ;; c += d; b ^= c; b <<<= 12
    (local.set $c (i32.add (local.get $c) (local.get $d)))
    (local.set $b (i32.rotl (i32.xor (local.get $b) (local.get $c)) (i32.const 12)))
    ;; a += b; d ^= a; d <<<= 8
    (local.set $a (i32.add (local.get $a) (local.get $b)))
    (local.set $d (i32.rotl (i32.xor (local.get $d) (local.get $a)) (i32.const 8)))
    ;; c += d; b ^= c; b <<<= 7
    (local.set $c (i32.add (local.get $c) (local.get $d)))
    (local.set $b (i32.rotl (i32.xor (local.get $b) (local.get $c)) (i32.const 7)))

    (i32.store $vault_mem (local.get $pa) (local.get $a))
    (i32.store $vault_mem (local.get $pb) (local.get $b))
    (i32.store $vault_mem (local.get $pc) (local.get $c))
    (i32.store $vault_mem (local.get $pd) (local.get $d))
  )

  ;; ==========================================================================
  ;; ChaCha20 64-byte block generation inside $vault_mem
  ;; Reads key + base nonce from slot `slot_id`, XORs msg_seq into nonce[2],
  ;; runs 20 rounds (10 double-rounds), writes 64-byte keystream to 0x0880.
  ;; ==========================================================================
  (func $chacha20_block (param $slot_id i32) (param $counter i32) (param $msg_seq i32)
    (local $slot_off i32)
    (local $i i32)
    (local $off i32)
    (local $r i32)

    (local.set $slot_off (i32.shl (local.get $slot_id) (i32.const 6)))

    ;; "expand 32-byte k" constants -> initial state at 0x0800 (2048)
    (i32.store $vault_mem (i32.const 2048) (i32.const 0x61707865))
    (i32.store $vault_mem (i32.const 2052) (i32.const 0x3320646e))
    (i32.store $vault_mem (i32.const 2056) (i32.const 0x79622d32))
    (i32.store $vault_mem (i32.const 2060) (i32.const 0x6b206574))

    ;; Copy 8 key words (32 bytes) from slot into initial state [4..11]
    (local.set $i (i32.const 0))
    (loop $copy_key
      (local.set $off (i32.shl (local.get $i) (i32.const 2)))
      (i32.store $vault_mem
        (i32.add (i32.const 2064) (local.get $off))
        (i32.load $vault_mem (i32.add (local.get $slot_off) (local.get $off)))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $copy_key (i32.lt_u (local.get $i) (i32.const 8)))
    )

    ;; Counter at word 12 (2096) and 96-bit nonce at words 13..15 (2100..2108)
    (i32.store $vault_mem (i32.const 2096) (local.get $counter))
    (i32.store $vault_mem (i32.const 2100)
      (i32.load $vault_mem (i32.add (local.get $slot_off) (i32.const 32))))
    (i32.store $vault_mem (i32.const 2104)
      (i32.load $vault_mem (i32.add (local.get $slot_off) (i32.const 36))))
    (i32.store $vault_mem (i32.const 2108)
      (i32.xor
        (i32.load $vault_mem (i32.add (local.get $slot_off) (i32.const 40)))
        (local.get $msg_seq)))

    ;; Copy initial state (2048..2111) to working state (2112..2175)
    (local.set $i (i32.const 0))
    (loop $copy_init
      (local.set $off (i32.shl (local.get $i) (i32.const 2)))
      (i32.store $vault_mem
        (i32.add (i32.const 2112) (local.get $off))
        (i32.load $vault_mem (i32.add (i32.const 2048) (local.get $off)))
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $copy_init (i32.lt_u (local.get $i) (i32.const 16)))
    )

    ;; 10 double-rounds (20 rounds total)
    (local.set $r (i32.const 0))
    (loop $rounds
      ;; Column rounds
      (call $qround (i32.const 0) (i32.const 4) (i32.const 8)  (i32.const 12))
      (call $qround (i32.const 1) (i32.const 5) (i32.const 9)  (i32.const 13))
      (call $qround (i32.const 2) (i32.const 6) (i32.const 10) (i32.const 14))
      (call $qround (i32.const 3) (i32.const 7) (i32.const 11) (i32.const 15))
      ;; Diagonal rounds
      (call $qround (i32.const 0) (i32.const 5) (i32.const 10) (i32.const 15))
      (call $qround (i32.const 1) (i32.const 6) (i32.const 11) (i32.const 12))
      (call $qround (i32.const 2) (i32.const 7) (i32.const 8)  (i32.const 13))
      (call $qround (i32.const 3) (i32.const 4) (i32.const 9)  (i32.const 14))

      (local.set $r (i32.add (local.get $r) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $rounds (i32.lt_u (local.get $r) (i32.const 10)))
    )

    ;; Add initial state to working state -> keystream block at 0x0880 (2176)
    (local.set $i (i32.const 0))
    (loop $finalize
      (local.set $off (i32.shl (local.get $i) (i32.const 2)))
      (i32.store $vault_mem
        (i32.add (i32.const 2176) (local.get $off))
        (i32.add
          (i32.load $vault_mem (i32.add (i32.const 2112) (local.get $off)))
          (i32.load $vault_mem (i32.add (i32.const 2048) (local.get $off)))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $finalize (i32.lt_u (local.get $i) (i32.const 16)))
    )
  )

  ;; ==========================================================================
  ;; ChaCha20 Stream XOR between $io_mem[src..src+len] and $vault_mem keystream
  ;; Starts at RFC 8439 counter = 1 (counter = 0 is reserved for Poly1305 OTK).
  ;; ==========================================================================
  (func $chacha20_xor
    (param $slot_id i32) (param $msg_seq i32)
    (param $src_ptr i32) (param $dst_ptr i32) (param $len i32)
    (local $pos i32)
    (local $ctr i32)
    (local $rem i32)
    (local $i i32)

    (local.set $pos (i32.const 0))
    (local.set $ctr (i32.const 1))

    (block $done
      (loop $blk_loop
        (local.set $rem (i32.sub (local.get $len) (local.get $pos)))
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.eqz (local.get $rem)))

        (call $chacha20_block (local.get $slot_id) (local.get $ctr) (local.get $msg_seq))
        (local.set $ctr (i32.add (local.get $ctr) (i32.const 1)))

        ;; Fast 64-byte word-wide path when rem >= 64
        (@metadata.code.branch_hint "\01")
        (if (i32.ge_u (local.get $rem) (i32.const 64))
          (then
            (local.set $i (i32.const 0))
            (loop $full_words
              (i64.store $io_mem
                (i32.add (local.get $dst_ptr) (i32.add (local.get $pos) (local.get $i)))
                (i64.xor
                  (i64.load $io_mem
                    (i32.add (local.get $src_ptr) (i32.add (local.get $pos) (local.get $i))))
                  (i64.load $vault_mem
                    (i32.add (i32.const 2176) (local.get $i)))))
              (local.set $i (i32.add (local.get $i) (i32.const 8)))
              (@metadata.code.branch_hint "\01")
              (br_if $full_words (i32.lt_u (local.get $i) (i32.const 64)))
            )
            (local.set $pos (i32.add (local.get $pos) (i32.const 64)))
          )
          (else
            ;; Tail byte path
            (local.set $i (i32.const 0))
            (loop $tail_bytes
              (i32.store8 $io_mem
                (i32.add (local.get $dst_ptr) (i32.add (local.get $pos) (local.get $i)))
                (i32.xor
                  (i32.load8_u $io_mem
                    (i32.add (local.get $src_ptr) (i32.add (local.get $pos) (local.get $i))))
                  (i32.load8_u $vault_mem
                    (i32.add (i32.const 2176) (local.get $i)))))
              (local.set $i (i32.add (local.get $i) (i32.const 1)))
              (@metadata.code.branch_hint "\01")
              (br_if $tail_bytes (i32.lt_u (local.get $i) (local.get $rem)))
            )
            (local.set $pos (local.get $len))
          )
        )
        (@metadata.code.branch_hint "\01")
        (br $blk_loop)
      )
    )
  )

  ;; ==========================================================================
  ;; Poly1305 AEAD MAC (RFC 8439 Section 2.5 & 2.8)
  ;; Uses 5x26-bit limbs in i64 arithmetic. One-time key r||s is generated
  ;; inside $vault_mem (at 0x08C0) via ChaCha20 counter=0 and never leaks to
  ;; $io_mem. Writes the 16-byte authentication tag to $vault_mem[0x0900].
  ;; ==========================================================================
  (func $poly1305_aead_mac
    (param $slot_id i32) (param $msg_seq i32)
    (param $aad_ptr i32) (param $aad_len i32)
    (param $ct_ptr i32)  (param $ct_len i32)

    ;; Clamped r limbs (26-bit) and s_i = 5 * r_i
    (local $r0 i64) (local $r1 i64) (local $r2 i64) (local $r3 i64) (local $r4 i64)
    (local $s1 i64) (local $s2 i64) (local $s3 i64) (local $s4 i64)
    ;; Accumulator limbs h0..h4
    (local $h0 i64) (local $h1 i64) (local $h2 i64) (local $h3 i64) (local $h4 i64)
    ;; Products & carries
    (local $d0 i64) (local $d1 i64) (local $d2 i64) (local $d3 i64) (local $d4 i64)
    (local $c i64)
    ;; Block staging & loop variables
    (local $t0 i64) (local $t1 i64) (local $t2 i64) (local $t3 i64)
    (local $phase i32)
    (local $src i32) (local $rem i32) (local $n i32) (local $i i32)
    ;; Finalization
    (local $g0 i64) (local $g1 i64) (local $g2 i64) (local $g3 i64) (local $g4 i64)
    (local $mask i64)
    (local $f0 i64) (local $f1 i64) (local $f2 i64) (local $f3 i64)

    ;; Generate one-time Poly1305 key via ChaCha20 block counter = 0 inside $vault_mem
    (call $chacha20_block (local.get $slot_id) (i32.const 0) (local.get $msg_seq))

    ;; Copy first 32 bytes from keystream (2176) to OTK slot (2240)
    (i64.store $vault_mem (i32.const 2240) (i64.load $vault_mem (i32.const 2176)))
    (i64.store $vault_mem (i32.const 2248) (i64.load $vault_mem (i32.const 2184)))
    (i64.store $vault_mem (i32.const 2256) (i64.load $vault_mem (i32.const 2192)))
    (i64.store $vault_mem (i32.const 2264) (i64.load $vault_mem (i32.const 2200)))

    ;; Load and clamp r (RFC 8439: top 4 bits of bytes 3,7,11,15 clear; bottom 2 bits of 4,8,12 clear)
    (local.set $t0 (i64.and (i64.load32_u $vault_mem (i32.const 2240)) (i64.const 0x0fffffff)))
    (local.set $t1 (i64.and (i64.load32_u $vault_mem (i32.const 2244)) (i64.const 0x0ffffffc)))
    (local.set $t2 (i64.and (i64.load32_u $vault_mem (i32.const 2248)) (i64.const 0x0ffffffc)))
    (local.set $t3 (i64.and (i64.load32_u $vault_mem (i32.const 2252)) (i64.const 0x0ffffffc)))

    ;; Split clamped 128-bit r into five 26-bit limbs
    (local.set $r0 (i64.and (local.get $t0) (i64.const 0x3ffffff)))
    (local.set $r1 (i64.and
      (i64.or (i64.shr_u (local.get $t0) (i64.const 26)) (i64.shl (local.get $t1) (i64.const 6)))
      (i64.const 0x3ffffff)))
    (local.set $r2 (i64.and
      (i64.or (i64.shr_u (local.get $t1) (i64.const 20)) (i64.shl (local.get $t2) (i64.const 12)))
      (i64.const 0x3ffffff)))
    (local.set $r3 (i64.and
      (i64.or (i64.shr_u (local.get $t2) (i64.const 14)) (i64.shl (local.get $t3) (i64.const 18)))
      (i64.const 0x3ffffff)))
    (local.set $r4 (i64.shr_u (local.get $t3) (i64.const 8)))

    (local.set $s1 (i64.mul (local.get $r1) (i64.const 5)))
    (local.set $s2 (i64.mul (local.get $r2) (i64.const 5)))
    (local.set $s3 (i64.mul (local.get $r3) (i64.const 5)))
    (local.set $s4 (i64.mul (local.get $r4) (i64.const 5)))

    ;; Initialize accumulator h = 0
    (local.set $h0 (i64.const 0))
    (local.set $h1 (i64.const 0))
    (local.set $h2 (i64.const 0))
    (local.set $h3 (i64.const 0))
    (local.set $h4 (i64.const 0))

    ;; Process 3 AEAD MAC phases:
    ;;   phase 0: AAD (padded to 16 bytes with zero bytes)
    ;;   phase 1: Ciphertext (padded to 16 bytes with zero bytes)
    ;;   phase 2: 16-byte length block (le64(aad_len) || le64(ct_len))
    (local.set $phase (i32.const 0))
    (loop $phase_loop
      (if (i32.eqz (local.get $phase))
        (then
          (local.set $src (local.get $aad_ptr))
          (local.set $rem (local.get $aad_len))
        )
        (else
          (if (i32.eq (local.get $phase) (i32.const 1))
            (then
              (local.set $src (local.get $ct_ptr))
              (local.set $rem (local.get $ct_len))
            )
            (else
              ;; Stage length block into $vault_mem[2272..2287]
              (i64.store $vault_mem (i32.const 2272) (i64.extend_i32_u (local.get $aad_len)))
              (i64.store $vault_mem (i32.const 2280) (i64.extend_i32_u (local.get $ct_len)))
              (local.set $rem (i32.const 16))
            )
          )
        )
      )

      (block $phase_done
        (loop $block_loop
          (@metadata.code.branch_hint "\00")
          (br_if $phase_done (i32.eqz (local.get $rem)))

          ;; Fill staging block $vault_mem[2272..2287] unless phase == 2 (already staged)
          (@metadata.code.branch_hint "\01")
          (if (i32.lt_u (local.get $phase) (i32.const 2))
            (then
              (@metadata.code.branch_hint "\01")
              (if (i32.ge_u (local.get $rem) (i32.const 16))
                (then
                  (i64.store $vault_mem (i32.const 2272) (i64.load $io_mem (local.get $src)))
                  (i64.store $vault_mem (i32.const 2280)
                    (i64.load $io_mem (i32.add (local.get $src) (i32.const 8))))
                  (local.set $src (i32.add (local.get $src) (i32.const 16)))
                  (local.set $rem (i32.sub (local.get $rem) (i32.const 16)))
                )
                (else
                  ;; Partial block: zero-pad to 16 bytes (per RFC 8439 AEAD construction)
                  (i64.store $vault_mem (i32.const 2272) (i64.const 0))
                  (i64.store $vault_mem (i32.const 2280) (i64.const 0))
                  (local.set $n (local.get $rem))
                  (local.set $i (i32.const 0))
                  (loop $pad_copy
                    (i32.store8 $vault_mem
                      (i32.add (i32.const 2272) (local.get $i))
                      (i32.load8_u $io_mem (i32.add (local.get $src) (local.get $i))))
                    (local.set $i (i32.add (local.get $i) (i32.const 1)))
                    (@metadata.code.branch_hint "\01")
                    (br_if $pad_copy (i32.lt_u (local.get $i) (local.get $n)))
                  )
                  (local.set $rem (i32.const 0))
                )
              )
            )
            (else
              (local.set $rem (i32.const 0))
            )
          )

          ;; Load 16-byte block as 4 x u32 LE from $vault_mem[2272..2287]
          (local.set $t0 (i64.load32_u $vault_mem (i32.const 2272)))
          (local.set $t1 (i64.load32_u $vault_mem (i32.const 2276)))
          (local.set $t2 (i64.load32_u $vault_mem (i32.const 2280)))
          (local.set $t3 (i64.load32_u $vault_mem (i32.const 2284)))

          ;; h += block + 2^128 (hibits = 1 << 24 in limb 4 since every AEAD block is 16 bytes)
          (local.set $h0 (i64.add (local.get $h0) (i64.and (local.get $t0) (i64.const 0x3ffffff))))
          (local.set $h1 (i64.add (local.get $h1)
            (i64.and
              (i64.or (i64.shr_u (local.get $t0) (i64.const 26)) (i64.shl (local.get $t1) (i64.const 6)))
              (i64.const 0x3ffffff))))
          (local.set $h2 (i64.add (local.get $h2)
            (i64.and
              (i64.or (i64.shr_u (local.get $t1) (i64.const 20)) (i64.shl (local.get $t2) (i64.const 12)))
              (i64.const 0x3ffffff))))
          (local.set $h3 (i64.add (local.get $h3)
            (i64.and
              (i64.or (i64.shr_u (local.get $t2) (i64.const 14)) (i64.shl (local.get $t3) (i64.const 18)))
              (i64.const 0x3ffffff))))
          (local.set $h4 (i64.add (local.get $h4)
            (i64.or (i64.shr_u (local.get $t3) (i64.const 8)) (i64.const 0x1000000))))

          ;; h *= r (mod 2^130 - 5)
          (local.set $d0
            (i64.add
              (i64.add
                (i64.add (i64.mul (local.get $h0) (local.get $r0)) (i64.mul (local.get $h1) (local.get $s4)))
                (i64.add (i64.mul (local.get $h2) (local.get $s3)) (i64.mul (local.get $h3) (local.get $s2))))
              (i64.mul (local.get $h4) (local.get $s1))))
          (local.set $d1
            (i64.add
              (i64.add
                (i64.add (i64.mul (local.get $h0) (local.get $r1)) (i64.mul (local.get $h1) (local.get $r0)))
                (i64.add (i64.mul (local.get $h2) (local.get $s4)) (i64.mul (local.get $h3) (local.get $s3))))
              (i64.mul (local.get $h4) (local.get $s2))))
          (local.set $d2
            (i64.add
              (i64.add
                (i64.add (i64.mul (local.get $h0) (local.get $r2)) (i64.mul (local.get $h1) (local.get $r1)))
                (i64.add (i64.mul (local.get $h2) (local.get $r0)) (i64.mul (local.get $h3) (local.get $s4))))
              (i64.mul (local.get $h4) (local.get $s3))))
          (local.set $d3
            (i64.add
              (i64.add
                (i64.add (i64.mul (local.get $h0) (local.get $r3)) (i64.mul (local.get $h1) (local.get $r2)))
                (i64.add (i64.mul (local.get $h2) (local.get $r1)) (i64.mul (local.get $h3) (local.get $r0))))
              (i64.mul (local.get $h4) (local.get $s4))))
          (local.set $d4
            (i64.add
              (i64.add
                (i64.add (i64.mul (local.get $h0) (local.get $r4)) (i64.mul (local.get $h1) (local.get $r3)))
                (i64.add (i64.mul (local.get $h2) (local.get $r2)) (i64.mul (local.get $h3) (local.get $r1))))
              (i64.mul (local.get $h4) (local.get $r0))))

          ;; Partial carry propagation
          (local.set $c (i64.shr_u (local.get $d0) (i64.const 26)))
          (local.set $h0 (i64.and (local.get $d0) (i64.const 0x3ffffff)))
          (local.set $d1 (i64.add (local.get $d1) (local.get $c)))
          (local.set $c (i64.shr_u (local.get $d1) (i64.const 26)))
          (local.set $h1 (i64.and (local.get $d1) (i64.const 0x3ffffff)))
          (local.set $d2 (i64.add (local.get $d2) (local.get $c)))
          (local.set $c (i64.shr_u (local.get $d2) (i64.const 26)))
          (local.set $h2 (i64.and (local.get $d2) (i64.const 0x3ffffff)))
          (local.set $d3 (i64.add (local.get $d3) (local.get $c)))
          (local.set $c (i64.shr_u (local.get $d3) (i64.const 26)))
          (local.set $h3 (i64.and (local.get $d3) (i64.const 0x3ffffff)))
          (local.set $d4 (i64.add (local.get $d4) (local.get $c)))
          (local.set $c (i64.shr_u (local.get $d4) (i64.const 26)))
          (local.set $h4 (i64.and (local.get $d4) (i64.const 0x3ffffff)))
          (local.set $h0 (i64.add (local.get $h0) (i64.mul (local.get $c) (i64.const 5))))
          (local.set $c (i64.shr_u (local.get $h0) (i64.const 26)))
          (local.set $h0 (i64.and (local.get $h0) (i64.const 0x3ffffff)))
          (local.set $h1 (i64.add (local.get $h1) (local.get $c)))

          (@metadata.code.branch_hint "\01")
          (br $block_loop)
        )
      )

      (local.set $phase (i32.add (local.get $phase) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $phase_loop (i32.lt_u (local.get $phase) (i32.const 3)))
    )

    ;; Full carry chain
    (local.set $c (i64.shr_u (local.get $h1) (i64.const 26)))
    (local.set $h1 (i64.and (local.get $h1) (i64.const 0x3ffffff)))
    (local.set $h2 (i64.add (local.get $h2) (local.get $c)))
    (local.set $c (i64.shr_u (local.get $h2) (i64.const 26)))
    (local.set $h2 (i64.and (local.get $h2) (i64.const 0x3ffffff)))
    (local.set $h3 (i64.add (local.get $h3) (local.get $c)))
    (local.set $c (i64.shr_u (local.get $h3) (i64.const 26)))
    (local.set $h3 (i64.and (local.get $h3) (i64.const 0x3ffffff)))
    (local.set $h4 (i64.add (local.get $h4) (local.get $c)))
    (local.set $c (i64.shr_u (local.get $h4) (i64.const 26)))
    (local.set $h4 (i64.and (local.get $h4) (i64.const 0x3ffffff)))
    (local.set $h0 (i64.add (local.get $h0) (i64.mul (local.get $c) (i64.const 5))))
    (local.set $c (i64.shr_u (local.get $h0) (i64.const 26)))
    (local.set $h0 (i64.and (local.get $h0) (i64.const 0x3ffffff)))
    (local.set $h1 (i64.add (local.get $h1) (local.get $c)))

    ;; Compute g = h + 5 - 2^130 to conditionally reduce mod (2^130 - 5)
    (local.set $g0 (i64.add (local.get $h0) (i64.const 5)))
    (local.set $c (i64.shr_u (local.get $g0) (i64.const 26)))
    (local.set $g0 (i64.and (local.get $g0) (i64.const 0x3ffffff)))
    (local.set $g1 (i64.add (local.get $h1) (local.get $c)))
    (local.set $c (i64.shr_u (local.get $g1) (i64.const 26)))
    (local.set $g1 (i64.and (local.get $g1) (i64.const 0x3ffffff)))
    (local.set $g2 (i64.add (local.get $h2) (local.get $c)))
    (local.set $c (i64.shr_u (local.get $g2) (i64.const 26)))
    (local.set $g2 (i64.and (local.get $g2) (i64.const 0x3ffffff)))
    (local.set $g3 (i64.add (local.get $h3) (local.get $c)))
    (local.set $c (i64.shr_u (local.get $g3) (i64.const 26)))
    (local.set $g3 (i64.and (local.get $g3) (i64.const 0x3ffffff)))
    (local.set $g4 (i64.sub (i64.add (local.get $h4) (local.get $c)) (i64.const 0x4000000)))

    ;; Constant-time select: mask = (g4 >> 63) - 1  (all 1s if h >= p, else 0)
    (local.set $mask (i64.sub (i64.shr_u (local.get $g4) (i64.const 63)) (i64.const 1)))
    (local.set $h0 (i64.or (i64.and (local.get $g0) (local.get $mask))
                           (i64.and (local.get $h0) (i64.xor (local.get $mask) (i64.const -1)))))
    (local.set $h1 (i64.or (i64.and (local.get $g1) (local.get $mask))
                           (i64.and (local.get $h1) (i64.xor (local.get $mask) (i64.const -1)))))
    (local.set $h2 (i64.or (i64.and (local.get $g2) (local.get $mask))
                           (i64.and (local.get $h2) (i64.xor (local.get $mask) (i64.const -1)))))
    (local.set $h3 (i64.or (i64.and (local.get $g3) (local.get $mask))
                           (i64.and (local.get $h3) (i64.xor (local.get $mask) (i64.const -1)))))
    (local.set $h4 (i64.or (i64.and (local.get $g4) (local.get $mask))
                           (i64.and (local.get $h4) (i64.xor (local.get $mask) (i64.const -1)))))

    ;; Pack 26-bit limbs back to 4 x 32-bit words and add s (from $vault_mem[2256..2271])
    (local.set $f0 (i64.and
      (i64.or (local.get $h0) (i64.shl (local.get $h1) (i64.const 26)))
      (i64.const 0xffffffff)))
    (local.set $f1 (i64.and
      (i64.or (i64.shr_u (local.get $h1) (i64.const 6)) (i64.shl (local.get $h2) (i64.const 20)))
      (i64.const 0xffffffff)))
    (local.set $f2 (i64.and
      (i64.or (i64.shr_u (local.get $h2) (i64.const 12)) (i64.shl (local.get $h3) (i64.const 14)))
      (i64.const 0xffffffff)))
    (local.set $f3 (i64.and
      (i64.or (i64.shr_u (local.get $h3) (i64.const 18)) (i64.shl (local.get $h4) (i64.const 8)))
      (i64.const 0xffffffff)))

    (local.set $f0 (i64.add (local.get $f0) (i64.load32_u $vault_mem (i32.const 2256))))
    (local.set $f1 (i64.add (local.get $f1)
      (i64.add (i64.load32_u $vault_mem (i32.const 2260)) (i64.shr_u (local.get $f0) (i64.const 32)))))
    (local.set $f2 (i64.add (local.get $f2)
      (i64.add (i64.load32_u $vault_mem (i32.const 2264)) (i64.shr_u (local.get $f1) (i64.const 32)))))
    (local.set $f3 (i64.add (local.get $f3)
      (i64.add (i64.load32_u $vault_mem (i32.const 2268)) (i64.shr_u (local.get $f2) (i64.const 32)))))

    ;; Store 16-byte authentication tag in $vault_mem[0x0900..0x090F] (2304)
    (i32.store $vault_mem (i32.const 2304) (i32.wrap_i64 (local.get $f0)))
    (i32.store $vault_mem (i32.const 2308) (i32.wrap_i64 (local.get $f1)))
    (i32.store $vault_mem (i32.const 2312) (i32.wrap_i64 (local.get $f2)))
    (i32.store $vault_mem (i32.const 2316) (i32.wrap_i64 (local.get $f3)))
  )

  ;; ==========================================================================
  ;; Vault Slot Check: verify 0 <= slot_id < 16 and slot active bit set
  ;; ==========================================================================
  (func $slot_is_active (param $slot_id i32) (result i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.ge_u (local.get $slot_id) (i32.const 16))
      (then (return (i32.const 0)))
    )
    (i32.and
      (i32.load $vault_mem (i32.add (i32.shl (local.get $slot_id) (i32.const 6)) (i32.const 44)))
      (i32.const 1))
  )

  ;; ==========================================================================
  ;; Vault AEAD Seal: encrypt plaintext in $io_mem and emit 16-byte tag
  ;; Returns 0 on success, -1 if key slot is invalid/revoked.
  ;; ==========================================================================
  (func $vault_seal
    (param $slot_id i32) (param $msg_seq i32)
    (param $aad_ptr i32) (param $aad_len i32)
    (param $pt_ptr i32)  (param $pt_len i32)
    (param $ct_ptr i32)  (param $tag_ptr i32)
    (result i32)

    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (call $slot_is_active (local.get $slot_id)))
      (then (return (i32.const -1)))
    )

    ;; Encrypt plaintext -> ciphertext
    (call $chacha20_xor
      (local.get $slot_id) (local.get $msg_seq)
      (local.get $pt_ptr) (local.get $ct_ptr) (local.get $pt_len))

    ;; Authenticate AAD || Ciphertext -> $vault_mem[2304..2319]
    (call $poly1305_aead_mac
      (local.get $slot_id) (local.get $msg_seq)
      (local.get $aad_ptr) (local.get $aad_len)
      (local.get $ct_ptr) (local.get $pt_len))

    ;; Copy 16-byte tag out to $io_mem[tag_ptr]
    (i64.store $io_mem (local.get $tag_ptr) (i64.load $vault_mem (i32.const 2304)))
    (i64.store $io_mem (i32.add (local.get $tag_ptr) (i32.const 8))
      (i64.load $vault_mem (i32.const 2312)))
    (i32.const 0)
  )

  ;; ==========================================================================
  ;; Vault AEAD Open: verify 16-byte tag in constant time before decrypting.
  ;; Returns 0 on valid authentication, -1 on tag mismatch or inactive slot.
  ;; ==========================================================================
  (func $vault_open
    (param $slot_id i32) (param $msg_seq i32)
    (param $aad_ptr i32) (param $aad_len i32)
    (param $ct_ptr i32)  (param $ct_len i32)
    (param $tag_ptr i32) (param $out_ptr i32)
    (result i32)
    (local $diff i64)
    (local $i i32)

    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (call $slot_is_active (local.get $slot_id)))
      (then (return (i32.const -1)))
    )

    ;; Recompute expected Poly1305 tag inside $vault_mem[2304..2319]
    (call $poly1305_aead_mac
      (local.get $slot_id) (local.get $msg_seq)
      (local.get $aad_ptr) (local.get $aad_len)
      (local.get $ct_ptr) (local.get $ct_len))

    ;; Constant-time 128-bit tag comparison across memories
    (local.set $diff
      (i64.or
        (i64.xor (i64.load $io_mem (local.get $tag_ptr))
                 (i64.load $vault_mem (i32.const 2304)))
        (i64.xor (i64.load $io_mem (i32.add (local.get $tag_ptr) (i32.const 8)))
                 (i64.load $vault_mem (i32.const 2312)))))

    (@metadata.code.branch_hint "\00")
    (if (i64.ne (local.get $diff) (i64.const 0))
      (then
        ;; Zero output buffer on authentication failure
        (local.set $i (i32.const 0))
        (block $zero_done
          (loop $zero_loop
            (@metadata.code.branch_hint "\00")
            (br_if $zero_done (i32.ge_u (local.get $i) (local.get $ct_len)))
            (i32.store8 $io_mem (i32.add (local.get $out_ptr) (local.get $i)) (i32.const 0))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (br $zero_loop)
          )
        )
        (return (i32.const -1))
      )
    )

    ;; Decrypt authenticated ciphertext -> out_ptr
    (call $chacha20_xor
      (local.get $slot_id) (local.get $msg_seq)
      (local.get $ct_ptr) (local.get $out_ptr) (local.get $ct_len))
    (i32.const 0)
  )

  ;; ==========================================================================
  ;; Derive / Rotate Key Slot inside $vault_mem using ChaCha20 keystream
  ;; (Zero key material ever touches $io_mem!)
  ;; ==========================================================================
  (func $vault_derive_slot (param $parent_slot i32) (param $dst_slot i32) (param $domain i32)
    (local $dst_off i32)
    (local $i i32)
    (local $off i32)

    ;; Generate 64 pseudorandom bytes from parent_slot inside $vault_mem[2176..2239]
    (call $chacha20_block (local.get $parent_slot) (i32.add (i32.const 100) (local.get $domain)) (local.get $dst_slot))

    (local.set $dst_off (i32.shl (local.get $dst_slot) (i32.const 6)))
    ;; Write 32-byte key + 12-byte base nonce (11 u32 words) from keystream to dst_slot
    (local.set $i (i32.const 0))
    (loop $write_slot
      (local.set $off (i32.shl (local.get $i) (i32.const 2)))
      (i32.store $vault_mem
        (i32.add (local.get $dst_off) (local.get $off))
        (i32.load $vault_mem (i32.add (i32.const 2176) (local.get $off))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $write_slot (i32.lt_u (local.get $i) (i32.const 11)))
    )
    ;; Mark slot active with version = (domain << 8) | 1
    (i32.store $vault_mem
      (i32.add (local.get $dst_off) (i32.const 44))
      (i32.or (i32.shl (local.get $domain) (i32.const 8)) (i32.const 1)))
    (i32.store $vault_mem
      (i32.add (local.get $dst_off) (i32.const 48))
      (local.get $domain))
  )

  ;; ==========================================================================
  ;; FNV-1a 64-bit hash over $io_mem buffer
  ;; ==========================================================================
  (func $fnv1a64_io (param $h i64) (param $ptr i32) (param $len i32) (result i64)
    (local $i i32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.extend_i32_u (i32.load8_u $io_mem (i32.add (local.get $ptr) (local.get $i)))))
            (i64.const 1099511628211)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $lp)
      )
    )
    (local.get $h)
  )

  ;; ==========================================================================
  ;; Deterministic byte generator into $io_mem
  ;; ==========================================================================
  (func $fill_pattern (param $ptr i32) (param $len i32) (param $seed i32)
    (local $i i32)
    (local $s i32)
    (local.set $s (local.get $seed))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $s (i32.add (i32.mul (local.get $s) (i32.const 1664525)) (i32.const 1013904223)))
        (i32.store8 $io_mem
          (i32.add (local.get $ptr) (local.get $i))
          (i32.shr_u (local.get $s) (i32.const 24)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $lp)
      )
    )
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure, Idempotent, Zero Imports)
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $h i64)
    (local $slot i32)
    (local $round i32)
    (local $msg_len i32)
    (local $aad_len i32)
    (local $rc i32)
    (local $i i32)
    (local $mismatch i32)

    ;; FNV-1a 64-bit offset basis
    (local.set $h (i64.const 0xcbf29ce484222325))

    ;; Step 1: Verify RFC 8439 Section 2.8.2 AEAD test vector using vault slot 0
    ;; (msg_seq = 0 preserves exact RFC 8439 nonce 070000004041424344454647)
    (local.set $rc
      (call $vault_seal
        (i32.const 0) (i32.const 0)
        (i32.const 128) (i32.const 12)     ;; AAD
        (i32.const 0)   (i32.const 114)    ;; Plaintext
        (i32.const 8192) (i32.const 16896) ;; Ciphertext & Tag
      ))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (local.get $rc))) (i64.const 1099511628211)))

    ;; Compare computed tag at 16896 with RFC 8439 expected tag at 160
    (if (i64.ne
          (i64.or
            (i64.xor (i64.load $io_mem (i32.const 16896)) (i64.load $io_mem (i32.const 160)))
            (i64.xor (i64.load $io_mem (i32.const 16904)) (i64.load $io_mem (i32.const 168))))
          (i64.const 0))
      (then (return (i64.const 0xdeadbeef00000001)))
    )

    ;; Open RFC 8439 test vector and verify exact plaintext recovery
    (local.set $rc
      (call $vault_open
        (i32.const 0) (i32.const 0)
        (i32.const 128) (i32.const 12)
        (i32.const 8192) (i32.const 114)
        (i32.const 16896) (i32.const 12288)
      ))
    (@metadata.code.branch_hint "\00")
    (if (i32.ne (local.get $rc) (i32.const 0))
      (then (return (i64.const 0xdeadbeef00000002)))
    )
    (local.set $h (call $fnv1a64_io (local.get $h) (i32.const 8192) (i32.const 114)))
    (local.set $h (call $fnv1a64_io (local.get $h) (i32.const 16896) (i32.const 16)))

    ;; Step 2: Populate key slots 1..15 inside isolated $vault_mem (derived from slot 0)
    (local.set $slot (i32.const 1))
    (loop $init_slots
      (call $vault_derive_slot (i32.const 0) (local.get $slot) (i32.add (i32.const 10) (local.get $slot)))
      (local.set $slot (i32.add (local.get $slot) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $init_slots (i32.lt_u (local.get $slot) (i32.const 16)))
    )

    ;; Step 3: Multi-slot AEAD seal, open, tamper-check, and key-rotation workload
    ;; 64 rounds across 15 isolated tenant key slots with varying message & AAD lengths
    (local.set $round (i32.const 0))
    (loop $workload_loop
      (local.set $slot (i32.add (i32.rem_u (local.get $round) (i32.const 15)) (i32.const 1)))
      ;; Message lengths 193..1473 bytes (non-multiple of 16 and 64 to stress tail paths)
      (local.set $msg_len
        (i32.add (i32.const 193)
          (i32.mul (i32.and (local.get $round) (i32.const 15)) (i32.const 85))))
      (local.set $aad_len (i32.add (i32.const 17) (i32.and (local.get $round) (i32.const 31))))

      ;; Synthesize plaintext at 0x1000 (4096) and AAD at 0x4000 (16384)
      (call $fill_pattern (i32.const 4096) (local.get $msg_len)
        (i32.add (i32.mul (local.get $round) (i32.const 7919)) (i32.const 1337)))
      (call $fill_pattern (i32.const 16384) (local.get $aad_len)
        (i32.add (i32.mul (local.get $round) (i32.const 3571)) (i32.const 9001)))

      ;; Seal plaintext -> ciphertext (0x2000 = 8192) + tag (0x4200 = 16896)
      (local.set $rc
        (call $vault_seal
          (local.get $slot) (i32.add (local.get $round) (i32.const 1))
          (i32.const 16384) (local.get $aad_len)
          (i32.const 4096)  (local.get $msg_len)
          (i32.const 8192)  (i32.const 16896)
        ))
      (@metadata.code.branch_hint "\00")
      (if (i32.ne (local.get $rc) (i32.const 0))
        (then (return (i64.const 0xdeadbeef00000003)))
      )

      ;; Open ciphertext -> decrypted output (0x3000 = 12288)
      (local.set $rc
        (call $vault_open
          (local.get $slot) (i32.add (local.get $round) (i32.const 1))
          (i32.const 16384) (local.get $aad_len)
          (i32.const 8192)  (local.get $msg_len)
          (i32.const 16896) (i32.const 12288)
        ))
      (@metadata.code.branch_hint "\00")
      (if (i32.ne (local.get $rc) (i32.const 0))
        (then (return (i64.const 0xdeadbeef00000004)))
      )

      ;; Verify decrypted output == original plaintext byte-for-byte
      (local.set $mismatch (i32.const 0))
      (local.set $i (i32.const 0))
      (loop $cmp_pt
        (local.set $mismatch
          (i32.or (local.get $mismatch)
            (i32.xor
              (i32.load8_u $io_mem (i32.add (i32.const 4096) (local.get $i)))
              (i32.load8_u $io_mem (i32.add (i32.const 12288) (local.get $i))))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $cmp_pt (i32.lt_u (local.get $i) (local.get $msg_len)))
      )
      (@metadata.code.branch_hint "\00")
      (if (i32.ne (local.get $mismatch) (i32.const 0))
        (then (return (i64.const 0xdeadbeef00000005)))
      )

      ;; Mix ciphertext & tag into checksum
      (local.set $h (call $fnv1a64_io (local.get $h) (i32.const 8192) (local.get $msg_len)))
      (local.set $h (call $fnv1a64_io (local.get $h) (i32.const 16896) (i32.const 16)))

      ;; Every 4th round: flip 1 bit in ciphertext and confirm vault_open rejects (-1)
      (@metadata.code.branch_hint "\00")
      (if (i32.eqz (i32.and (local.get $round) (i32.const 3)))
        (then
          (i32.store8 $io_mem (i32.const 8192)
            (i32.xor (i32.load8_u $io_mem (i32.const 8192)) (i32.const 1)))
          (local.set $rc
            (call $vault_open
              (local.get $slot) (i32.add (local.get $round) (i32.const 1))
              (i32.const 16384) (local.get $aad_len)
              (i32.const 8192)  (local.get $msg_len)
              (i32.const 16896) (i32.const 12288)
            ))
          (@metadata.code.branch_hint "\00")
          (if (i32.ne (local.get $rc) (i32.const -1))
            (then (return (i64.const 0xdeadbeef00000006)))
          )
          ;; Rotate the slot key in-place inside $vault_mem
          (call $vault_derive_slot (local.get $slot) (local.get $slot)
            (i32.add (i32.const 200) (local.get $round)))
          (local.set $h (i64.mul (i64.xor (local.get $h) (i64.const 0xa5)) (i64.const 1099511628211)))
        )
      )

      (local.set $round (i32.add (local.get $round) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $workload_loop (i32.lt_u (local.get $round) (i32.const 64)))
    )

    ;; Step 4: Verify revoked/out-of-range slot rejection
    (local.set $rc
      (call $vault_seal
        (i32.const 16) (i32.const 0)
        (i32.const 16384) (i32.const 16)
        (i32.const 4096)  (i32.const 64)
        (i32.const 8192)  (i32.const 16896)
      ))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (local.get $rc))) (i64.const 1099511628211)))

    (local.get $h)
  )
)
