(module
  (import "env" "memory" (memory $mem0 1))
  ;; Auxiliary memory 1 ($eax_mem) for OMAC1 subkeys (L, B, P), rolling CBC state, N/H/C tags, and CTR scratch
  ;; Slot layout (16 bytes per slot):
  ;;   slot 0 (0..15):   L = AES_K(0^128)
  ;;   slot 1 (16..31):  B = 2*L in GF(2^128)
  ;;   slot 2 (32..47):  P = 4*L in GF(2^128)
  ;;   slot 3 (48..63):  OMAC rolling state X
  ;;   slot 4 (64..79):  Nonce tag N
  ;;   slot 5 (80..95):  Header tag H
  ;;   slot 6 (96..111): Ciphertext tag C
  ;;   slot 7 (112..127): Computed EAX tag T = N ^ H ^ C
  (memory $eax_mem 1)

  (func (export "eax_mem_reset")
    (memory.fill $eax_mem (i32.const 0) (i32.const 0) (i32.const 256))
  )

  ;; Copy 16 bytes from $mem0[ptr] -> $eax_mem[slot * 16]
  (func (export "eax_load_slot") (param $slot i32) (param $ptr i32)
    (local $dst i32)
    (local $i i32)
    (local.set $dst (i32.shl (local.get $slot) (i32.const 4)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 16)))
        (i32.store8 $eax_mem
          (i32.add (local.get $dst) (local.get $i))
          (i32.load8_u $mem0 (i32.add (local.get $ptr) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Copy 16 bytes from $eax_mem[slot * 16] -> $mem0[ptr]
  (func (export "eax_store_slot") (param $slot i32) (param $ptr i32)
    (local $src i32)
    (local $i i32)
    (local.set $src (i32.shl (local.get $slot) (i32.const 4)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 16)))
        (i32.store8 $mem0
          (i32.add (local.get $ptr) (local.get $i))
          (i32.load8_u $eax_mem (i32.add (local.get $src) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; GF(2^128) doubling: dst_slot = 2 * src_slot (big-endian, poly 0x87)
  (func (export "eax_gf128_double") (param $src_slot i32) (param $dst_slot i32)
    (local $src i32)
    (local $dst i32)
    (local $msb i32)
    (local $i i32)
    (local $b i32)
    (local $next i32)
    (local.set $src (i32.shl (local.get $src_slot) (i32.const 4)))
    (local.set $dst (i32.shl (local.get $dst_slot) (i32.const 4)))
    (local.set $msb (i32.shr_u (i32.load8_u $eax_mem (local.get $src)) (i32.const 7)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 15)))
        (local.set $b (i32.load8_u $eax_mem (i32.add (local.get $src) (local.get $i))))
        (local.set $next (i32.load8_u $eax_mem (i32.add (local.get $src) (i32.add (local.get $i) (i32.const 1)))))
        (i32.store8 $eax_mem
          (i32.add (local.get $dst) (local.get $i))
          (i32.and (i32.or (i32.shl (local.get $b) (i32.const 1)) (i32.shr_u (local.get $next) (i32.const 7))) (i32.const 255)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.set $b (i32.load8_u $eax_mem (i32.add (local.get $src) (i32.const 15))))
    (local.set $next (i32.and (i32.shl (local.get $b) (i32.const 1)) (i32.const 255)))
    (@metadata.code.branch_hint "\00")
    (if (local.get $msb)
      (then (local.set $next (i32.xor (local.get $next) (i32.const 0x87))))
    )
    (i32.store8 $eax_mem (i32.add (local.get $dst) (i32.const 15)) (local.get $next))
  )

  ;; XOR 16 bytes from $mem0[ptr] into $eax_mem[slot * 16]
  (func (export "eax_xor_m0_into_slot") (param $slot i32) (param $ptr i32)
    (local $dst i32)
    (local $i i32)
    (local.set $dst (i32.shl (local.get $slot) (i32.const 4)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 16)))
        (i32.store8 $eax_mem
          (i32.add (local.get $dst) (local.get $i))
          (i32.xor
            (i32.load8_u $eax_mem (i32.add (local.get $dst) (local.get $i)))
            (i32.load8_u $mem0 (i32.add (local.get $ptr) (local.get $i)))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; OMAC1 final block XOR with branch-hinting on block-aligned fast path vs partial-block 0x80 padding
  (func (export "eax_omac_pad_xor") (param $state_slot i32) (param $ptr i32) (param $rem i32)
    (local $st i32)
    (local $i i32)
    (local.set $st (i32.shl (local.get $state_slot) (i32.const 4)))
    (@metadata.code.branch_hint "\01")
    (if (i32.eq (local.get $rem) (i32.const 16))
      (then
        ;; Fast path: full 16-byte final block -> XOR data and subkey B (slot 1, offset 16)
        (local.set $i (i32.const 0))
        (block $d1
          (loop $l1
            (br_if $d1 (i32.ge_u (local.get $i) (i32.const 16)))
            (i32.store8 $eax_mem
              (i32.add (local.get $st) (local.get $i))
              (i32.xor
                (i32.xor
                  (i32.load8_u $eax_mem (i32.add (local.get $st) (local.get $i)))
                  (i32.load8_u $mem0 (i32.add (local.get $ptr) (local.get $i))))
                (i32.load8_u $eax_mem (i32.add (i32.const 16) (local.get $i)))))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $l1)
          )
        )
      )
      (else
        ;; Partial/empty final block -> XOR remaining bytes, 0x80 pad byte, and subkey P (slot 2, offset 32)
        (local.set $i (i32.const 0))
        (block $d2
          (loop $l2
            (br_if $d2 (i32.ge_u (local.get $i) (local.get $rem)))
            (i32.store8 $eax_mem
              (i32.add (local.get $st) (local.get $i))
              (i32.xor
                (i32.load8_u $eax_mem (i32.add (local.get $st) (local.get $i)))
                (i32.load8_u $mem0 (i32.add (local.get $ptr) (local.get $i)))))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $l2)
          )
        )
        (i32.store8 $eax_mem
          (i32.add (local.get $st) (local.get $rem))
          (i32.xor
            (i32.load8_u $eax_mem (i32.add (local.get $st) (local.get $rem)))
            (i32.const 0x80)))
        (local.set $i (i32.const 0))
        (block $d3
          (loop $l3
            (br_if $d3 (i32.ge_u (local.get $i) (i32.const 16)))
            (i32.store8 $eax_mem
              (i32.add (local.get $st) (local.get $i))
              (i32.xor
                (i32.load8_u $eax_mem (i32.add (local.get $st) (local.get $i)))
                (i32.load8_u $eax_mem (i32.add (i32.const 32) (local.get $i)))))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $l3)
          )
        )
      )
    )
  )

  ;; Compute T = N (slot 4) ^ H (slot 5) ^ C (slot 6) -> slot 7 and verify against $mem0[tag_ptr]
  ;; Returns 1 if tag matches, 0 on authentication failure (branch-hinted likely valid)
  (func (export "eax_finalize_and_verify_tag") (param $tag_ptr i32) (param $verify i32) (result i32)
    (local $i i32)
    (local $t i32)
    (local $diff i32)
    (local.set $diff (i32.const 0))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 16)))
        (local.set $t
          (i32.xor
            (i32.xor
              (i32.load8_u $eax_mem (i32.add (i32.const 64) (local.get $i)))
              (i32.load8_u $eax_mem (i32.add (i32.const 80) (local.get $i))))
            (i32.load8_u $eax_mem (i32.add (i32.const 96) (local.get $i)))))
        (i32.store8 $eax_mem (i32.add (i32.const 112) (local.get $i)) (local.get $t))
        (if (local.get $verify)
          (then
            (local.set $diff
              (i32.or (local.get $diff)
                (i32.xor (local.get $t) (i32.load8_u $mem0 (i32.add (local.get $tag_ptr) (local.get $i))))))
          )
          (else
            (i32.store8 $mem0 (i32.add (local.get $tag_ptr) (local.get $i)) (local.get $t))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (@metadata.code.branch_hint "\01")
    (if (result i32) (i32.eqz (local.get $diff))
      (then (i32.const 1))
      (else (i32.const 0))
    )
  )
)
