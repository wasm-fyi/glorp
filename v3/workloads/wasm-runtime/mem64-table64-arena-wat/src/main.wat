(module
  ;; ==========================================================================
  ;; mem64-table64-arena-wat
  ;; Handcrafted Wasm 3.0 memory64 + table64 arena slab allocator, multi-pass
  ;; record transformer, overlapping bulk-memory compactor, and 64-bit
  ;; open-addressed hash index.
  ;;
  ;; Exercises:
  ;;   - memory64: (memory $arena i64 2 8)
  ;;   - i64 load/store with small and large static offsets (offset=65536,
  ;;     offset=131072, offset=196608) across 8/16/32/64-bit widths
  ;;   - i64 memory.fill, memory.copy (including overlapping moves),
  ;;     memory.init, memory.size, memory.grow (growth, zero-grow, max-fail)
  ;;   - table64: (table $ops i64 8 32 funcref), (table $preds i64 4 16 funcref)
  ;;   - i64 table.init, table.copy, table.fill, table.get, table.set,
  ;;     table.size, table.grow, and call_indirect over i64 tables
  ;; ==========================================================================

  (type $op_sig (func (param i64 i64) (result i64)))
  (type $pred_sig (func (param i64 i64) (result i32)))

  ;; 64-bit linear memory: starts at 2 pages (128 KiB), grows to 4 pages (256 KiB), max 8 pages
  (memory $arena i64 2 8)

  ;; 64-bit funcref tables
  (table $ops i64 8 32 funcref)
  (table $preds i64 4 16 funcref)

  ;; Passive data segment: 64 bytes of seed keys + 32-byte pass schedule
  (data $seed_data
    "\9e\37\79\b9\7f\4a\7c\15\bf\58\47\6d\1c\e4\e5\b9"
    "\94\d0\49\bb\13\31\11\eb\51\7c\c1\b7\27\22\0a\95"
    "\62\a9\d9\ed\79\97\05\f5\cb\24\d0\a5\c8\8c\35\b3"
    "\d1\b5\4a\32\d1\92\ed\03\a0\76\1d\64\78\bd\64\2f"
    "\00\01\02\03\04\05\06\07\08\09\0a\0b\0c\0d\0e\0f"
    "\0a\03\07\01\0b\04\09\02\0e\05\00\08\0d\06\0c\0f"
  )

  ;; Passive element segments for table64 initialization
  (elem $ops_elem func
    $op_feistel_mix
    $op_rot_xor_fold
    $op_affine_mod
    $op_byte_permute
    $op_crc_step
    $op_neighbor_blend
    $op_tag_classify
    $op_merkle_pair
    $op_delta_encode
    $op_bit_reverse_fold
    $op_sip_quarter
    $op_mirror_verify
  )

  (elem $preds_elem func
    $pred_is_live
    $pred_high_entropy
    $pred_tag_even
    $pred_digest_above
  )

  ;; Arena layout constants (64-bit addresses)
  ;; Page 0 (0x00000..0x0FFFF): header, seed, 512 primary slab records, workspace
  ;; Page 1 (0x10000..0x1FFFF): mirror slab + delta shadow stream
  ;; Page 2 (0x20000..0x2FFFF): 1024-bucket open-addressed hash table (32 B/bucket)
  ;; Page 3 (0x30000..0x3FFFF): compacted archive + dispatch audit log
  (global $HDR_BASE i64 (i64.const 0))
  (global $SEED_BASE i64 (i64.const 256))        ;; 0x00100
  (global $REC_BASE i64 (i64.const 4096))        ;; 0x01000 (512 * 32 = 16384 B)
  (global $WORK_BASE i64 (i64.const 20480))      ;; 0x05000 (16384 B)
  (global $FREE_BASE i64 (i64.const 36864))      ;; 0x09000 (4096 B)
  (global $MIRROR_BASE i64 (i64.const 69632))    ;; 0x11000 = REC_BASE + 65536
  (global $SHADOW_BASE i64 (i64.const 86016))    ;; 0x15000 = WORK_BASE + 65536
  (global $HTAB_BASE i64 (i64.const 131072))     ;; 0x20000 (1024 * 32 = 32768 B)
  (global $ARCHIVE_BASE i64 (i64.const 196608))  ;; 0x30000 (16384 B)
  (global $AUDIT_BASE i64 (i64.const 212992))    ;; 0x34000 (8192 B)

  (global $REC_COUNT i64 (i64.const 512))
  (global $REC_SIZE i64 (i64.const 32))
  (global $HTAB_MASK i64 (i64.const 1023))

  (global $FNV_OFFSET i64 (i64.const -3750763034362895579)) ;; 0xcbf29ce484222325
  (global $FNV_PRIME i64 (i64.const 1099511628211))         ;; 0x00000100000001b3

  ;; ==========================================================================
  ;; Pure 64-bit mixing helpers
  ;; ==========================================================================
  (func $splitmix64 (param $x i64) (result i64)
    (local.set $x (i64.add (local.get $x) (i64.const -7046029254386353131))) ;; 0x9e3779b97f4a7c15
    (local.set $x
      (i64.mul
        (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 30)))
        (i64.const -4658895280553007687))) ;; 0xbf58476d1ce4e5b9
    (local.set $x
      (i64.mul
        (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 27)))
        (i64.const -7723592293110705685))) ;; 0x94d049bb133111eb
    (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 31)))
  )

  (func $fnv_mix64 (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (global.get $FNV_PRIME))
  )

  ;; ==========================================================================
  ;; 12 Record-Transformation Kernels invoked via call_indirect on $ops (i64)
  ;; Record layout (32 bytes at $ptr):
  ;;   +0  key     (i64)
  ;;   +8  val_a   (i64)
  ;;   +16 val_b   (i32)
  ;;   +20 tag     (u16)
  ;;   +22 flags   (u8)
  ;;   +23 op_hint (u8)
  ;;   +24 digest  (i64)
  ;; ==========================================================================

  ;; 0: 4-round 64-bit Feistel mix over val_a and digest
  (func $op_feistel_mix (type $op_sig) (param $ptr i64) (param $salt i64) (result i64)
    (local $l i64)
    (local $r i64)
    (local $k i64)
    (local $t i64)
    (local $i i32)
    (local.set $k (i64.load offset=0 (local.get $ptr)))
    (local.set $l (i64.load offset=8 (local.get $ptr)))
    (local.set $r (i64.load offset=24 (local.get $ptr)))
    (local.set $i (i32.const 0))
    (loop $rounds
      (local.set $t
        (i64.xor
          (i64.rotl (i64.add (local.get $r) (local.get $salt)) (i64.const 13))
          (i64.mul (i64.xor (local.get $r) (local.get $k)) (i64.const 2862933555777941757))))
      (local.set $l (i64.xor (local.get $l) (local.get $t)))
      ;; swap l and r
      (local.set $t (local.get $l))
      (local.set $l (local.get $r))
      (local.set $r (local.get $t))
      (local.set $salt (i64.add (local.get $salt) (i64.const 11400714819323198485)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $rounds (i32.lt_u (local.get $i) (i32.const 4)))
    )
    (i64.store offset=8 (local.get $ptr) (local.get $l))
    (i64.store offset=24 (local.get $ptr) (local.get $r))
    (i64.xor (local.get $l) (local.get $r))
  )

  ;; 1: Cross-field bit-rotation and narrow-load (u16/u8) folding
  (func $op_rot_xor_fold (type $op_sig) (param $ptr i64) (param $salt i64) (result i64)
    (local $vb i32)
    (local $tag i32)
    (local $fl i32)
    (local $va i64)
    (local $dg i64)
    (local.set $va (i64.load offset=8 (local.get $ptr)))
    (local.set $vb (i32.load offset=16 (local.get $ptr)))
    (local.set $tag (i32.load16_u offset=20 (local.get $ptr)))
    (local.set $fl (i32.load8_u offset=22 (local.get $ptr)))
    (local.set $dg (i64.load offset=24 (local.get $ptr)))
    (local.set $vb
      (i32.xor
        (i32.rotl (local.get $vb) (i32.and (local.get $tag) (i32.const 31)))
        (i32.add (i32.mul (local.get $tag) (i32.const 65599)) (local.get $fl))))
    (i32.store offset=16 (local.get $ptr) (local.get $vb))
    (local.set $dg
      (i64.xor
        (i64.rotr (local.get $dg) (i64.const 17))
        (i64.add (local.get $va) (i64.extend_i32_u (local.get $vb)))))
    (local.set $dg (i64.xor (local.get $dg) (local.get $salt)))
    (i64.store offset=24 (local.get $ptr) (local.get $dg))
    (local.get $dg)
  )

  ;; 2: Affine modular transform on val_a and val_b
  (func $op_affine_mod (type $op_sig) (param $ptr i64) (param $salt i64) (result i64)
    (local $k i64)
    (local $va i64)
    (local $vb i32)
    (local.set $k (i64.load offset=0 (local.get $ptr)))
    (local.set $va (i64.load offset=8 (local.get $ptr)))
    (local.set $va
      (i64.add
        (i64.mul (local.get $va) (i64.const 6364136223846793005))
        (i64.or (i64.xor (local.get $k) (local.get $salt)) (i64.const 1))))
    (local.set $vb (i32.wrap_i64 (i64.shr_u (local.get $va) (i64.const 29))))
    (i64.store offset=8 (local.get $ptr) (local.get $va))
    (i32.store offset=16 (local.get $ptr) (local.get $vb))
    (local.get $va)
  )

  ;; 3: In-place byte-level nibble swap & XOR across val_a (bytes +8..+15)
  (func $op_byte_permute (type $op_sig) (param $ptr i64) (param $salt i64) (result i64)
    (local $i i64)
    (local $b i32)
    (local $s i32)
    (local.set $s (i32.and (i32.wrap_i64 (local.get $salt)) (i32.const 255)))
    (local.set $i (i64.const 0))
    (loop $bytes
      (local.set $b (i32.load8_u offset=8 (i64.add (local.get $ptr) (local.get $i))))
      (local.set $b
        (i32.xor
          (i32.or
            (i32.and (i32.shl (local.get $b) (i32.const 4)) (i32.const 240))
            (i32.shr_u (local.get $b) (i32.const 4)))
          (i32.and (i32.add (local.get $s) (i32.mul (i32.wrap_i64 (local.get $i)) (i32.const 29))) (i32.const 255))))
      (i32.store8 offset=8 (i64.add (local.get $ptr) (local.get $i)) (local.get $b))
      (local.set $i (i64.add (local.get $i) (i64.const 1)))
      (br_if $bytes (i64.lt_u (local.get $i) (i64.const 8)))
    )
    (i64.load offset=8 (local.get $ptr))
  )

  ;; 4: Bitwise CRC-32C step over the 24 payload bytes folded into digest
  (func $op_crc_step (type $op_sig) (param $ptr i64) (param $salt i64) (result i64)
    (local $crc i32)
    (local $i i64)
    (local $bit i32)
    (local $dg i64)
    (local.set $crc (i32.xor (i32.wrap_i64 (local.get $salt)) (i32.const -1)))
    (local.set $i (i64.const 0))
    (loop $bloop
      (local.set $crc
        (i32.xor (local.get $crc) (i32.load8_u (i64.add (local.get $ptr) (local.get $i)))))
      (local.set $bit (i32.const 0))
      (loop $bits
        (if (i32.and (local.get $crc) (i32.const 1))
          (then
            (local.set $crc
              (i32.xor (i32.shr_u (local.get $crc) (i32.const 1)) (i32.const -2097792136)))) ;; 0x82f63b78
          (else
            (local.set $crc (i32.shr_u (local.get $crc) (i32.const 1)))))
        (local.set $bit (i32.add (local.get $bit) (i32.const 1)))
        (br_if $bits (i32.lt_u (local.get $bit) (i32.const 8)))
      )
      (local.set $i (i64.add (local.get $i) (i64.const 1)))
      (br_if $bloop (i64.lt_u (local.get $i) (i64.const 24)))
    )
    (local.set $crc (i32.xor (local.get $crc) (i32.const -1)))
    (local.set $dg
      (i64.xor
        (i64.rotl (i64.load offset=24 (local.get $ptr)) (i64.const 11))
        (i64.or
          (i64.shl (i64.extend_i32_u (local.get $crc)) (i64.const 32))
          (i64.extend_i32_u (i32.rotl (local.get $crc) (i32.const 13))))))
    (i64.store offset=24 (local.get $ptr) (local.get $dg))
    (local.get $dg)
  )

  ;; 5: Blend record with its Page-1 mirror using large static offset=65536
  (func $op_neighbor_blend (type $op_sig) (param $ptr i64) (param $salt i64) (result i64)
    (local $m_va i64)
    (local $m_dg i64)
    (local $cur i64)
    ;; Read directly from Page 1 via static offset=65544 (65536 + 8) and 65560 (65536 + 24)
    (local.set $m_va (i64.load offset=65544 (local.get $ptr)))
    (local.set $m_dg (i64.load offset=65560 (local.get $ptr)))
    (local.set $cur (i64.load offset=8 (local.get $ptr)))
    (local.set $cur
      (i64.xor
        (i64.add (local.get $cur) (i64.rotr (local.get $m_va) (i64.const 9)))
        (i64.xor (local.get $m_dg) (local.get $salt))))
    (i64.store offset=8 (local.get $ptr) (local.get $cur))
    (local.get $cur)
  )

  ;; 6: Reclassify tag (u16), flags (u8), and op_hint (u8)
  (func $op_tag_classify (type $op_sig) (param $ptr i64) (param $salt i64) (result i64)
    (local $dg i64)
    (local $tag i32)
    (local $fl i32)
    (local $hint i32)
    (local.set $dg (i64.xor (i64.load offset=24 (local.get $ptr)) (local.get $salt)))
    (local.set $tag (i32.and (i32.wrap_i64 (i64.shr_u (local.get $dg) (i64.const 16))) (i32.const 65535)))
    (local.set $fl (i32.load8_u offset=22 (local.get $ptr)))
    ;; Preserve live bit (bit 0) while updating tier/pinned bits
    (local.set $fl
      (i32.or
        (i32.and (local.get $fl) (i32.const 1))
        (i32.and (i32.wrap_i64 (i64.shr_u (local.get $dg) (i64.const 4))) (i32.const 14))))
    (local.set $hint (i32.and (i32.wrap_i64 (local.get $dg)) (i32.const 15)))
    (i32.store16 offset=20 (local.get $ptr) (local.get $tag))
    (i32.store8 offset=22 (local.get $ptr) (local.get $fl))
    (i32.store8 offset=23 (local.get $ptr) (local.get $hint))
    (i64.or (i64.extend_i32_u (local.get $tag)) (i64.shl (i64.extend_i32_u (local.get $fl)) (i64.const 16)))
  )

  ;; 7: Merkle-style SplitMix64 combine of key + val_a into digest
  (func $op_merkle_pair (type $op_sig) (param $ptr i64) (param $salt i64) (result i64)
    (local $a i64)
    (local $b i64)
    (local $h i64)
    (local.set $a (call $splitmix64 (i64.xor (i64.load offset=0 (local.get $ptr)) (local.get $salt))))
    (local.set $b (call $splitmix64 (i64.load offset=8 (local.get $ptr))))
    (local.set $h (call $splitmix64 (i64.xor (local.get $a) (i64.rotl (local.get $b) (i64.const 23)))))
    (i64.store offset=24 (local.get $ptr) (local.get $h))
    (local.get $h)
  )

  ;; 8: Delta-encode record against salt and store to Page-1 shadow buffer (offset=81920)
  (func $op_delta_encode (type $op_sig) (param $ptr i64) (param $salt i64) (result i64)
    (local $va i64)
    (local $dg i64)
    (local $delta i64)
    (local.set $va (i64.load offset=8 (local.get $ptr)))
    (local.set $dg (i64.load offset=24 (local.get $ptr)))
    (local.set $delta (i64.sub (local.get $va) (local.get $dg)))
    ;; Write delta into Page-1 shadow slot at $ptr + 81920 (0x14000)
    (i64.store offset=81920 (local.get $ptr) (local.get $delta))
    (i64.store offset=81928 (local.get $ptr) (i64.xor (local.get $delta) (local.get $salt)))
    (i64.store32 offset=16 (local.get $ptr) (local.get $delta))
    (local.get $delta)
  )

  ;; 9: Bit-feature extraction (popcnt, clz, ctz) folded into val_b & digest
  (func $op_bit_reverse_fold (type $op_sig) (param $ptr i64) (param $salt i64) (result i64)
    (local $k i64)
    (local $va i64)
    (local $feat i64)
    (local.set $k (i64.load offset=0 (local.get $ptr)))
    (local.set $va (i64.load offset=8 (local.get $ptr)))
    (local.set $feat
      (i64.add
        (i64.mul (i64.popcnt (local.get $va)) (i64.const 1000003))
        (i64.add
          (i64.mul (i64.clz (i64.xor (local.get $k) (local.get $salt))) (i64.const 257))
          (i64.ctz (i64.or (local.get $va) (i64.const 1))))))
    (local.set $va (i64.xor (local.get $va) (i64.mul (local.get $feat) (i64.const 2654435761))))
    (i64.store offset=8 (local.get $ptr) (local.get $va))
    (local.get $va)
  )

  ;; 10: SipHash-style ARX quarter-round across (key, val_a, digest, salt)
  (func $op_sip_quarter (type $op_sig) (param $ptr i64) (param $salt i64) (result i64)
    (local $v0 i64)
    (local $v1 i64)
    (local $v2 i64)
    (local $v3 i64)
    (local.set $v0 (i64.load offset=0 (local.get $ptr)))
    (local.set $v1 (i64.load offset=8 (local.get $ptr)))
    (local.set $v2 (i64.load offset=24 (local.get $ptr)))
    (local.set $v3 (local.get $salt))

    ;; Round 1
    (local.set $v0 (i64.add (local.get $v0) (local.get $v1)))
    (local.set $v1 (i64.rotl (local.get $v1) (i64.const 13)))
    (local.set $v1 (i64.xor (local.get $v1) (local.get $v0)))
    (local.set $v0 (i64.rotl (local.get $v0) (i64.const 32)))
    (local.set $v2 (i64.add (local.get $v2) (local.get $v3)))
    (local.set $v3 (i64.rotl (local.get $v3) (i64.const 16)))
    (local.set $v3 (i64.xor (local.get $v3) (local.get $v2)))
    ;; Round 2
    (local.set $v0 (i64.add (local.get $v0) (local.get $v3)))
    (local.set $v3 (i64.rotl (local.get $v3) (i64.const 21)))
    (local.set $v3 (i64.xor (local.get $v3) (local.get $v0)))
    (local.set $v2 (i64.add (local.get $v2) (local.get $v1)))
    (local.set $v1 (i64.rotl (local.get $v1) (i64.const 17)))
    (local.set $v1 (i64.xor (local.get $v1) (local.get $v2)))
    (local.set $v2 (i64.rotl (local.get $v2) (i64.const 32)))

    (i64.store offset=8 (local.get $ptr) (local.get $v1))
    (i64.store offset=24 (local.get $ptr) (i64.xor (local.get $v0) (local.get $v2)))
    (i64.xor (i64.xor (local.get $v0) (local.get $v1)) (i64.xor (local.get $v2) (local.get $v3)))
  )

  ;; 11: Compare record against Page-1 mirror (offset=65536) and fold diff
  (func $op_mirror_verify (type $op_sig) (param $ptr i64) (param $salt i64) (result i64)
    (local $k0 i64)
    (local $k1 i64)
    (local $d0 i64)
    (local $d1 i64)
    (local $res i64)
    (local.set $k0 (i64.load offset=0 (local.get $ptr)))
    (local.set $k1 (i64.load offset=65536 (local.get $ptr)))
    (local.set $d0 (i64.load offset=24 (local.get $ptr)))
    (local.set $d1 (i64.load offset=65560 (local.get $ptr)))
    (local.set $res
      (i64.xor
        (i64.sub (local.get $k0) (local.get $k1))
        (i64.add (i64.xor (local.get $d0) (local.get $d1)) (local.get $salt))))
    (i64.store offset=24 (local.get $ptr) (local.get $res))
    (local.get $res)
  )

  ;; ==========================================================================
  ;; 4 Predicate Kernels invoked via call_indirect on $preds (i64 table)
  ;; ==========================================================================
  (func $pred_is_live (type $pred_sig) (param $ptr i64) (param $thr i64) (result i32)
    (i32.and (i32.load8_u offset=22 (local.get $ptr)) (i32.const 1))
  )

  (func $pred_high_entropy (type $pred_sig) (param $ptr i64) (param $thr i64) (result i32)
    (i64.ge_u (i64.popcnt (i64.load offset=8 (local.get $ptr))) (i64.and (local.get $thr) (i64.const 31)))
  )

  (func $pred_tag_even (type $pred_sig) (param $ptr i64) (param $thr i64) (result i32)
    (i32.eqz (i32.and (i32.load16_u offset=20 (local.get $ptr)) (i32.const 1)))
  )

  (func $pred_digest_above (type $pred_sig) (param $ptr i64) (param $thr i64) (result i32)
    (i64.gt_u (i64.load offset=24 (local.get $ptr)) (local.get $thr))
  )

  ;; ==========================================================================
  ;; Stage 0: Idempotent memory64 + table64 provisioning & metadata check
  ;; ==========================================================================
  (func $provision_resources (result i64)
    (local $pages i64)
    (local $g_zero i64)
    (local $g_fail i64)
    (local $tsize i64)
    (local $tg_zero i64)
    (local $tg_fail i64)
    (local $psize i64)
    (local $null_cnt i64)
    (local $acc i64)

    ;; 1) Ensure $arena has exactly 4 pages (idempotent across repeat calls)
    (local.set $pages (memory.size $arena))
    (if (i64.lt_u (local.get $pages) (i64.const 4))
      (then
        (drop (memory.grow $arena (i64.sub (i64.const 4) (local.get $pages))))
      )
    )
    ;; Exercise i64 memory.grow(0) -> 4 and memory.grow(64) -> -1 (exceeds max=8)
    (local.set $g_zero (memory.grow $arena (i64.const 0)))
    (local.set $g_fail (memory.grow $arena (i64.const 64)))
    (local.set $pages (memory.size $arena))

    ;; 2) Ensure $ops table64 has 16 slots and $preds table64 has 8 slots
    (local.set $tsize (table.size $ops))
    (if (i64.lt_u (local.get $tsize) (i64.const 16))
      (then
        (drop (table.grow $ops (ref.null func) (i64.sub (i64.const 16) (local.get $tsize))))
      )
    )
    (local.set $tg_zero (table.grow $ops (ref.null func) (i64.const 0)))
    (local.set $tg_fail (table.grow $ops (ref.null func) (i64.const 64)))
    (local.set $tsize (table.size $ops))

    (local.set $psize (table.size $preds))
    (if (i64.lt_u (local.get $psize) (i64.const 8))
      (then
        (drop (table.grow $preds (ref.null func) (i64.sub (i64.const 8) (local.get $psize))))
      )
    )
    (local.set $psize (table.size $preds))

    ;; 3) Exercise i64 table.fill, table.init, table.copy, table.set, table.get
    (table.fill $ops (i64.const 0) (ref.null func) (i64.const 16))
    (local.set $null_cnt (i64.extend_i32_u (ref.is_null (table.get $ops (i64.const 7)))))
    ;; Populate slots 0..11 from passive element segment $ops_elem
    (table.init $ops $ops_elem (i64.const 0) (i32.const 0) (i32.const 12))
    ;; Copy slots 0..3 into 12..15 via i64 table.copy
    (table.copy $ops $ops (i64.const 12) (i64.const 0) (i64.const 4))
    ;; Override slot 15 via i64 table.set
    (table.set $ops (i64.const 15) (ref.func $op_sip_quarter))
    ;; Verify slot 15 is non-null
    (local.set $null_cnt
      (i64.add (local.get $null_cnt)
        (i64.extend_i32_u (i32.eqz (ref.is_null (table.get $ops (i64.const 15)))))))

    ;; Populate $preds slots 0..3 and mirror into 4..7
    (table.fill $preds (i64.const 0) (ref.null func) (i64.const 8))
    (table.init $preds $preds_elem (i64.const 0) (i32.const 0) (i32.const 4))
    (table.copy $preds $preds (i64.const 4) (i64.const 0) (i64.const 4))

    ;; 4) Clear all 4 pages deterministically using i64 memory.fill
    (memory.fill $arena (i64.const 0) (i32.const 0) (i64.const 262144))

    ;; 5) Load passive seed segment into $SEED_BASE via i64 memory.init
    (memory.init $arena $seed_data (global.get $SEED_BASE) (i32.const 0) (i32.const 96))

    ;; Record metadata into header at offset 0
    (i64.store offset=0 (global.get $HDR_BASE) (local.get $pages))
    (i64.store offset=8 (global.get $HDR_BASE) (local.get $g_zero))
    (i64.store offset=16 (global.get $HDR_BASE) (local.get $g_fail))
    (i64.store offset=24 (global.get $HDR_BASE) (local.get $tsize))
    (i64.store offset=32 (global.get $HDR_BASE) (local.get $tg_zero))
    (i64.store offset=40 (global.get $HDR_BASE) (local.get $tg_fail))
    (i64.store offset=48 (global.get $HDR_BASE) (local.get $psize))
    (i64.store offset=56 (global.get $HDR_BASE) (local.get $null_cnt))

    ;; Return deterministic summary of provisioning checks
    (local.set $acc (global.get $FNV_OFFSET))
    (local.set $acc (call $fnv_mix64 (local.get $acc) (local.get $pages)))
    (local.set $acc (call $fnv_mix64 (local.get $acc) (local.get $g_zero)))
    (local.set $acc (call $fnv_mix64 (local.get $acc) (local.get $g_fail)))
    (local.set $acc (call $fnv_mix64 (local.get $acc) (local.get $tsize)))
    (local.set $acc (call $fnv_mix64 (local.get $acc) (local.get $tg_zero)))
    (local.set $acc (call $fnv_mix64 (local.get $acc) (local.get $tg_fail)))
    (local.set $acc (call $fnv_mix64 (local.get $acc) (local.get $psize)))
    (call $fnv_mix64 (local.get $acc) (local.get $null_cnt))
  )

  ;; ==========================================================================
  ;; Stage 1: Populate 512 32-byte records in Page 0 & mirror to Page 1
  ;; ==========================================================================
  (func $populate_slab
    (local $i i64)
    (local $ptr i64)
    (local $s0 i64)
    (local $s1 i64)
    (local $k i64)
    (local $va i64)
    (local $dg i64)
    (local $live i32)

    (local.set $s0 (i64.load offset=0 (global.get $SEED_BASE)))
    (local.set $s1 (i64.load offset=8 (global.get $SEED_BASE)))
    (local.set $i (i64.const 0))
    (loop $init_loop
      (local.set $ptr (i64.add (global.get $REC_BASE) (i64.mul (local.get $i) (global.get $REC_SIZE))))
      (local.set $k (call $splitmix64 (i64.xor (local.get $s0) (i64.mul (local.get $i) (i64.const 1315423911)))))
      (local.set $va (call $splitmix64 (i64.xor (local.get $s1) (local.get $k))))
      (local.set $dg (i64.xor (local.get $k) (i64.rotl (local.get $va) (i64.const 19))))
      ;; ~75% of records start live (live = (i % 4) != 3)
      (local.set $live (i32.ne (i32.and (i32.wrap_i64 (local.get $i)) (i32.const 3)) (i32.const 3)))

      (i64.store offset=0 (local.get $ptr) (local.get $k))
      (i64.store offset=8 (local.get $ptr) (local.get $va))
      (i32.store offset=16 (local.get $ptr) (i32.wrap_i64 (i64.shr_u (local.get $va) (i64.const 32))))
      (i32.store16 offset=20 (local.get $ptr) (i32.and (i32.wrap_i64 (local.get $dg)) (i32.const 65535)))
      (i32.store8 offset=22 (local.get $ptr) (local.get $live))
      (i32.store8 offset=23 (local.get $ptr) (i32.and (i32.wrap_i64 (local.get $i)) (i32.const 15)))
      (i64.store offset=24 (local.get $ptr) (local.get $dg))

      ;; Record index in freelist/perm buffer
      (i32.store (i64.add (global.get $FREE_BASE) (i64.mul (local.get $i) (i64.const 4))) (i32.wrap_i64 (local.get $i)))

      (local.set $s0 (i64.add (local.get $s0) (i64.const 2654435761)))
      (local.set $i (i64.add (local.get $i) (i64.const 1)))
      (br_if $init_loop (i64.lt_u (local.get $i) (global.get $REC_COUNT)))
    )

    ;; Bulk copy entire 16 KiB slab from Page 0 ($REC_BASE) to Page 1 ($MIRROR_BASE)
    (memory.copy $arena $arena (global.get $MIRROR_BASE) (global.get $REC_BASE) (i64.const 16384))
  )

  ;; ==========================================================================
  ;; Stage 2: 8-pass table64 indirect dispatch across all 512 records
  ;; ==========================================================================
  (func $run_dispatch_passes (result i64)
    (local $pass i64)
    (local $i i64)
    (local $ptr i64)
    (local $op_idx i64)
    (local $pred_idx i64)
    (local $salt i64)
    (local $res i64)
    (local $acc i64)
    (local $sched_byte i64)
    (local $audit_off i64)

    (local.set $acc (global.get $FNV_OFFSET))
    (local.set $pass (i64.const 0))
    (loop $pass_loop
      ;; Salt from passive seed table (bytes 0..63)
      (local.set $salt
        (i64.load
          (i64.add (global.get $SEED_BASE) (i64.shl (i64.and (local.get $pass) (i64.const 7)) (i64.const 3)))))

      ;; Refresh Page-1 mirror on even passes
      (if (i64.eqz (i64.and (local.get $pass) (i64.const 1)))
        (then
          (memory.copy $arena $arena (global.get $MIRROR_BASE) (global.get $REC_BASE) (i64.const 16384))
        )
      )

      (local.set $i (i64.const 0))
      (loop $rec_loop
        (local.set $ptr (i64.add (global.get $REC_BASE) (i64.mul (local.get $i) (global.get $REC_SIZE))))

        ;; Predicate dispatch via 64-bit table $preds (slots 0..7)
        (local.set $pred_idx (i64.and (i64.add (local.get $pass) (local.get $i)) (i64.const 7)))
        (if (call_indirect $preds (type $pred_sig)
              (local.get $ptr)
              (i64.xor (local.get $salt) (local.get $i))
              (local.get $pred_idx))
          (then
            ;; Select op index from 32-byte bytecode schedule at SEED_BASE + 64
            (local.set $sched_byte
              (i64.extend_i32_u
                (i32.load8_u offset=64
                  (i64.add (global.get $SEED_BASE)
                    (i64.and (i64.add (i64.mul (local.get $pass) (i64.const 5)) (local.get $i)) (i64.const 31))))))
            (local.set $op_idx
              (i64.and
                (i64.xor (local.get $sched_byte) (i64.extend_i32_u (i32.load8_u offset=23 (local.get $ptr))))
                (i64.const 15)))
            ;; Indirect call over 64-bit table $ops
            (local.set $res
              (call_indirect $ops (type $op_sig)
                (local.get $ptr)
                (i64.xor (local.get $salt) (i64.mul (local.get $i) (i64.const 40503)))
                (local.get $op_idx)))
            (local.set $acc (call $fnv_mix64 (local.get $acc) (local.get $res)))

            ;; Log dispatch digest into Page 3 audit ring using static offset=212992 (0x34000)
            (local.set $audit_off (i64.shl (i64.and (i64.add (i64.mul (local.get $pass) (i64.const 512)) (local.get $i)) (i64.const 1023)) (i64.const 3)))
            (i64.store offset=212992 (local.get $audit_off) (local.get $res))
          )
          (else
            ;; Inactive/filtered records still get lightweight tag-hint rotation
            (local.set $res
              (call_indirect $ops (type $op_sig)
                (local.get $ptr)
                (local.get $salt)
                (i64.const 6))) ;; $op_tag_classify
            (local.set $acc (call $fnv_mix64 (local.get $acc) (local.get $res)))
          )
        )

        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br_if $rec_loop (i64.lt_u (local.get $i) (global.get $REC_COUNT)))
      )

      (local.set $pass (i64.add (local.get $pass) (i64.const 1)))
      (br_if $pass_loop (i64.lt_u (local.get $pass) (i64.const 8)))
    )

    (local.get $acc)
  )

  ;; ==========================================================================
  ;; Stage 3: Arena slab compaction + overlapping i64 memory.copy stress
  ;; ==========================================================================
  (func $compact_and_archive (result i64)
    (local $i i64)
    (local $src i64)
    (local $dst i64)
    (local $live_cnt i64)
    (local $bytes i64)

    ;; Compact all live records into $WORK_BASE (0x05000)
    (local.set $live_cnt (i64.const 0))
    (local.set $i (i64.const 0))
    (loop $scan
      (local.set $src (i64.add (global.get $REC_BASE) (i64.mul (local.get $i) (global.get $REC_SIZE))))
      (if (call_indirect $preds (type $pred_sig) (local.get $src) (i64.const 0) (i64.const 0))
        (then
          (local.set $dst (i64.add (global.get $WORK_BASE) (i64.mul (local.get $live_cnt) (global.get $REC_SIZE))))
          (memory.copy $arena $arena (local.get $dst) (local.get $src) (global.get $REC_SIZE))
          (local.set $live_cnt (i64.add (local.get $live_cnt) (i64.const 1)))
        )
      )
      (local.set $i (i64.add (local.get $i) (i64.const 1)))
      (br_if $scan (i64.lt_u (local.get $i) (global.get $REC_COUNT)))
    )

    (local.set $bytes (i64.mul (local.get $live_cnt) (global.get $REC_SIZE)))

    ;; Copy compacted slab to Page 3 archive ($ARCHIVE_BASE = 0x30000)
    (memory.copy $arena $arena (global.get $ARCHIVE_BASE) (global.get $WORK_BASE) (local.get $bytes))

    ;; Exercise OVERLAPPING memory.copy (forward shift +64 bytes, then backward shift -64 bytes)
    ;; This verifies memmove semantics on 64-bit addresses!
    (memory.copy $arena $arena
      (i64.add (global.get $WORK_BASE) (i64.const 64))
      (global.get $WORK_BASE)
      (local.get $bytes))
    (memory.copy $arena $arena
      (global.get $WORK_BASE)
      (i64.add (global.get $WORK_BASE) (i64.const 64))
      (local.get $bytes))

    ;; Zero trailing slack with i64 memory.fill
    (memory.fill $arena
      (i64.add (global.get $WORK_BASE) (local.get $bytes))
      (i32.const 0xA5)
      (i64.const 64))

    (local.get $live_cnt)
  )

  ;; ==========================================================================
  ;; Stage 4: Open-addressed 64-bit hash table in Page 2 (offset=131072)
  ;; ==========================================================================
  (func $build_and_probe_hashtable (param $live_cnt i64) (result i64)
    (local $i i64)
    (local $rec_ptr i64)
    (local $key i64)
    (local $dg i64)
    (local $slot i64)
    (local $b_off i64)
    (local $dist i32)
    (local $acc i64)
    (local $found_cnt i64)
    (local $probe_sum i64)

    ;; Insert all compacted live records from $WORK_BASE into Page 2 hash table
    (local.set $i (i64.const 0))
    (loop $ins_loop
      (local.set $rec_ptr (i64.add (global.get $WORK_BASE) (i64.mul (local.get $i) (global.get $REC_SIZE))))
      (local.set $key (i64.load offset=0 (local.get $rec_ptr)))
      (local.set $dg (i64.load offset=24 (local.get $rec_ptr)))
      (local.set $slot (i64.and (call $splitmix64 (local.get $key)) (global.get $HTAB_MASK)))
      (local.set $dist (i32.const 0))
      (loop $probe_ins
        (local.set $b_off (i64.shl (local.get $slot) (i64.const 5)))
        ;; Bucket state at offset=131100 (131072 + 28): 0 = empty, 1 = occupied
        (if (i32.eqz (i32.load offset=131100 (local.get $b_off)))
          (then
            (i64.store offset=131072 (local.get $b_off) (local.get $key))
            (i64.store offset=131080 (local.get $b_off) (local.get $rec_ptr))
            (i64.store offset=131088 (local.get $b_off) (local.get $dg))
            (i32.store offset=131096 (local.get $b_off) (local.get $dist))
            (i32.store offset=131100 (local.get $b_off) (i32.const 1))
          )
          (else
            (local.set $slot (i64.and (i64.add (local.get $slot) (i64.const 1)) (global.get $HTAB_MASK)))
            (local.set $dist (i32.add (local.get $dist) (i32.const 1)))
            (br $probe_ins)
          )
        )
      )
      (local.set $i (i64.add (local.get $i) (i64.const 1)))
      (br_if $ins_loop (i64.lt_u (local.get $i) (local.get $live_cnt)))
    )

    ;; Probe all 512 original records against the hash table (live hit, dead miss)
    (local.set $acc (global.get $FNV_OFFSET))
    (local.set $found_cnt (i64.const 0))
    (local.set $probe_sum (i64.const 0))
    (local.set $i (i64.const 0))
    (loop $qry_loop
      (local.set $rec_ptr (i64.add (global.get $REC_BASE) (i64.mul (local.get $i) (global.get $REC_SIZE))))
      (local.set $key (i64.load offset=0 (local.get $rec_ptr)))
      (local.set $slot (i64.and (call $splitmix64 (local.get $key)) (global.get $HTAB_MASK)))
      (block $done_probe
        (loop $probe_qry
          (local.set $b_off (i64.shl (local.get $slot) (i64.const 5)))
          (local.set $probe_sum (i64.add (local.get $probe_sum) (i64.const 1)))
          (br_if $done_probe (i32.eqz (i32.load offset=131100 (local.get $b_off))))
          (if (i64.eq (i64.load offset=131072 (local.get $b_off)) (local.get $key))
            (then
              (local.set $found_cnt (i64.add (local.get $found_cnt) (i64.const 1)))
              ;; Verify archived copy in Page 3 matches hash table digest
              (local.set $acc
                (call $fnv_mix64 (local.get $acc)
                  (i64.xor
                    (i64.load offset=131088 (local.get $b_off))
                    (i64.load offset=131080 (local.get $b_off)))))
              (br $done_probe)
            )
          )
          (local.set $slot (i64.and (i64.add (local.get $slot) (i64.const 1)) (global.get $HTAB_MASK)))
          (br $probe_qry)
        )
      )
      (local.set $i (i64.add (local.get $i) (i64.const 1)))
      (br_if $qry_loop (i64.lt_u (local.get $i) (global.get $REC_COUNT)))
    )

    ;; Fold archive parity (Page 3 offset=196608) & audit log (offset=212992)
    (local.set $i (i64.const 0))
    (loop $arch_fold
      (local.set $acc
        (call $fnv_mix64 (local.get $acc)
          (i64.xor
            (i64.load offset=196608 (i64.shl (local.get $i) (i64.const 3)))
            (i64.load offset=212992 (i64.shl (local.get $i) (i64.const 3))))))
      (local.set $i (i64.add (local.get $i) (i64.const 1)))
      (br_if $arch_fold (i64.lt_u (local.get $i) (i64.const 1024)))
    )

    (local.set $acc (call $fnv_mix64 (local.get $acc) (local.get $found_cnt)))
    (call $fnv_mix64 (local.get $acc) (local.get $probe_sum))
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (pure, idempotent, zero imports)
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $h_prov i64)
    (local $h_disp i64)
    (local $live_cnt i64)
    (local $h_htab i64)
    (local $out i64)

    (local.set $h_prov (call $provision_resources))
    (call $populate_slab)
    (local.set $h_disp (call $run_dispatch_passes))
    (local.set $live_cnt (call $compact_and_archive))
    (local.set $h_htab (call $build_and_probe_hashtable (local.get $live_cnt)))

    (local.set $out (global.get $FNV_OFFSET))
    (local.set $out (call $fnv_mix64 (local.get $out) (local.get $h_prov)))
    (local.set $out (call $fnv_mix64 (local.get $out) (local.get $h_disp)))
    (local.set $out (call $fnv_mix64 (local.get $out) (local.get $live_cnt)))
    (call $fnv_mix64 (local.get $out) (local.get $h_htab))
  )
)
