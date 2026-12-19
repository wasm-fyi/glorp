(module
  (import "env" "memory" (memory $mem0 1))
  ;; Isolated memory 1 for 16x256 LS tables (0x00000..0x0FFFF),
  ;; 16x256 InvLS tables (0x10000..0x1FFFF), round keys & S-box (0x20000..0x202FF).
  (memory $ls_mem 3)

  (global $tables_ready (mut i32) (i32.const 0))

  (func (export "kuz_mm_reset")
    (global.set $tables_ready (i32.const 0))
    (memory.fill $ls_mem (i32.const 0) (i32.const 0) (i32.const 0x20300))
  )

  (func (export "kuz_mm_set_ready") (param $v i32)
    (global.set $tables_ready (local.get $v))
  )

  (func (export "kuz_mm_write_ls_entry") (param $table_i i32) (param $byte_val i32) (param $lo i64) (param $hi i64)
    (local $off i32)
    (local.set $off (i32.shl (i32.or (i32.shl (local.get $table_i) (i32.const 8)) (local.get $byte_val)) (i32.const 4)))
    (i64.store $ls_mem (local.get $off) (local.get $lo))
    (i64.store $ls_mem (i32.add (local.get $off) (i32.const 8)) (local.get $hi))
  )

  (func (export "kuz_mm_write_inv_ls_entry") (param $table_i i32) (param $byte_val i32) (param $lo i64) (param $hi i64)
    (local $off i32)
    (local.set $off
      (i32.add
        (i32.const 0x10000)
        (i32.shl (i32.or (i32.shl (local.get $table_i) (i32.const 8)) (local.get $byte_val)) (i32.const 4))
      )
    )
    (i64.store $ls_mem (local.get $off) (local.get $lo))
    (i64.store $ls_mem (i32.add (local.get $off) (i32.const 8)) (local.get $hi))
  )

  (func (export "kuz_mm_write_rkey") (param $is_inv i32) (param $slot i32) (param $lo i64) (param $hi i64)
    (local $base i32)
    (local.set $base (select (i32.const 0x20100) (i32.const 0x20000) (local.get $is_inv)))
    (local.set $base (i32.add (local.get $base) (i32.shl (local.get $slot) (i32.const 4))))
    (i64.store $ls_mem (local.get $base) (local.get $lo))
    (i64.store $ls_mem (i32.add (local.get $base) (i32.const 8)) (local.get $hi))
  )

  (func (export "kuz_mm_write_pi_inv") (param $idx i32) (param $val i32)
    (i32.store8 $ls_mem (i32.add (i32.const 0x20200) (local.get $idx)) (local.get $val))
  )

  (func $ls_round (param $s_lo i64) (param $s_hi i64) (param $tbl_base i32) (result i64 i64)
    (local $n_lo i64)
    (local $n_hi i64)
    (local $i i32)
    (local $b i32)
    (local $off i32)

    ;; Bytes 0..7 from s_lo
    (local.set $i (i32.const 0))
    (loop $lp0
      (local.set $b (i32.and (i32.wrap_i64 (i64.shr_u (local.get $s_lo) (i64.extend_i32_u (i32.shl (local.get $i) (i32.const 3))))) (i32.const 0xff)))
      (local.set $off
        (i32.add
          (local.get $tbl_base)
          (i32.shl (i32.or (i32.shl (local.get $i) (i32.const 8)) (local.get $b)) (i32.const 4))
        )
      )
      (local.set $n_lo (i64.xor (local.get $n_lo) (i64.load $ls_mem (local.get $off))))
      (local.set $n_hi (i64.xor (local.get $n_hi) (i64.load $ls_mem (i32.add (local.get $off) (i32.const 8)))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (i32.const 8))
      (@metadata.code.branch_hint "\01")
      (br_if $lp0)
    )

    ;; Bytes 8..15 from s_hi
    (local.set $i (i32.const 0))
    (loop $lp1
      (local.set $b (i32.and (i32.wrap_i64 (i64.shr_u (local.get $s_hi) (i64.extend_i32_u (i32.shl (local.get $i) (i32.const 3))))) (i32.const 0xff)))
      (local.set $off
        (i32.add
          (local.get $tbl_base)
          (i32.shl (i32.or (i32.shl (i32.add (local.get $i) (i32.const 8)) (i32.const 8)) (local.get $b)) (i32.const 4))
        )
      )
      (local.set $n_lo (i64.xor (local.get $n_lo) (i64.load $ls_mem (local.get $off))))
      (local.set $n_hi (i64.xor (local.get $n_hi) (i64.load $ls_mem (i32.add (local.get $off) (i32.const 8)))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (i32.const 8))
      (@metadata.code.branch_hint "\01")
      (br_if $lp1)
    )

    (local.get $n_lo)
    (local.get $n_hi)
  )

  (func $encrypt_block_words (param $s_lo i64) (param $s_hi i64) (result i64 i64)
    (local $r i32)
    (local $rk_off i32)
    (local.set $r (i32.const 0))
    (loop $rounds
      (local.set $rk_off (i32.add (i32.const 0x20000) (i32.shl (local.get $r) (i32.const 4))))
      (local.set $s_lo (i64.xor (local.get $s_lo) (i64.load $ls_mem (local.get $rk_off))))
      (local.set $s_hi (i64.xor (local.get $s_hi) (i64.load $ls_mem (i32.add (local.get $rk_off) (i32.const 8)))))
      (call $ls_round (local.get $s_lo) (local.get $s_hi) (i32.const 0))
      (local.set $s_hi)
      (local.set $s_lo)
      (local.set $r (i32.add (local.get $r) (i32.const 1)))
      (i32.lt_u (local.get $r) (i32.const 9))
      (@metadata.code.branch_hint "\01")
      (br_if $rounds)
    )
    (i64.xor (local.get $s_lo) (i64.load $ls_mem (i32.const 0x20090)))
    (i64.xor (local.get $s_hi) (i64.load $ls_mem (i32.const 0x20098)))
  )

  (func (export "kuz_mm_encrypt_block") (param $in_ptr i32) (param $out_ptr i32) (result i32)
    (local $s_lo i64)
    (local $s_hi i64)
    (i32.eqz (global.get $tables_ready))
    (@metadata.code.branch_hint "\00")
    (if (then (return (i32.const -1))))

    (call $encrypt_block_words
      (i64.load $mem0 (local.get $in_ptr))
      (i64.load $mem0 (i32.add (local.get $in_ptr) (i32.const 8)))
    )
    (local.set $s_hi)
    (local.set $s_lo)
    (i64.store $mem0 (local.get $out_ptr) (local.get $s_lo))
    (i64.store $mem0 (i32.add (local.get $out_ptr) (i32.const 8)) (local.get $s_hi))
    (i32.const 0)
  )

  ;; Expects st_init = L_inv(ct ^ k9) already in in_ptr, runs 8 InvLS rounds + final PI_INV ^ k0
  (func (export "kuz_mm_decrypt_rounds") (param $in_ptr i32) (param $out_ptr i32) (result i32)
    (local $s_lo i64)
    (local $s_hi i64)
    (local $r i32)
    (local $rk_off i32)
    (local $i i32)
    (local $b i32)
    (local $out_lo i64)
    (local $out_hi i64)

    (i32.eqz (global.get $tables_ready))
    (@metadata.code.branch_hint "\00")
    (if (then (return (i32.const -1))))

    (local.set $s_lo (i64.load $mem0 (local.get $in_ptr)))
    (local.set $s_hi (i64.load $mem0 (i32.add (local.get $in_ptr) (i32.const 8))))

    (local.set $r (i32.const 8))
    (loop $rounds
      (call $ls_round (local.get $s_lo) (local.get $s_hi) (i32.const 0x10000))
      (local.set $s_hi)
      (local.set $s_lo)
      (local.set $rk_off (i32.add (i32.const 0x20100) (i32.shl (local.get $r) (i32.const 4))))
      (local.set $s_lo (i64.xor (local.get $s_lo) (i64.load $ls_mem (local.get $rk_off))))
      (local.set $s_hi (i64.xor (local.get $s_hi) (i64.load $ls_mem (i32.add (local.get $rk_off) (i32.const 8)))))
      (local.set $r (i32.sub (local.get $r) (i32.const 1)))
      (i32.ge_s (local.get $r) (i32.const 1))
      (@metadata.code.branch_hint "\01")
      (br_if $rounds)
    )

    ;; Apply PI_INV per byte and XOR k0
    (local.set $out_lo (i64.const 0))
    (local.set $out_hi (i64.const 0))
    (local.set $i (i32.const 0))
    (loop $sbox_lo
      (local.set $b (i32.and (i32.wrap_i64 (i64.shr_u (local.get $s_lo) (i64.extend_i32_u (i32.shl (local.get $i) (i32.const 3))))) (i32.const 0xff)))
      (local.set $b (i32.load8_u $ls_mem (i32.add (i32.const 0x20200) (local.get $b))))
      (local.set $out_lo (i64.or (local.get $out_lo) (i64.shl (i64.extend_i32_u (local.get $b)) (i64.extend_i32_u (i32.shl (local.get $i) (i32.const 3))))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (i32.const 8))
      (@metadata.code.branch_hint "\01")
      (br_if $sbox_lo)
    )
    (local.set $i (i32.const 0))
    (loop $sbox_hi
      (local.set $b (i32.and (i32.wrap_i64 (i64.shr_u (local.get $s_hi) (i64.extend_i32_u (i32.shl (local.get $i) (i32.const 3))))) (i32.const 0xff)))
      (local.set $b (i32.load8_u $ls_mem (i32.add (i32.const 0x20200) (local.get $b))))
      (local.set $out_hi (i64.or (local.get $out_hi) (i64.shl (i64.extend_i32_u (local.get $b)) (i64.extend_i32_u (i32.shl (local.get $i) (i32.const 3))))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (i32.const 8))
      (@metadata.code.branch_hint "\01")
      (br_if $sbox_hi)
    )

    (local.set $out_lo (i64.xor (local.get $out_lo) (i64.load $ls_mem (i32.const 0x20100))))
    (local.set $out_hi (i64.xor (local.get $out_hi) (i64.load $ls_mem (i32.const 0x20108))))
    (i64.store $mem0 (local.get $out_ptr) (local.get $out_lo))
    (i64.store $mem0 (i32.add (local.get $out_ptr) (i32.const 8)) (local.get $out_hi))
    (i32.const 0)
  )

  ;; CTR mode encryption/decryption over num_blocks 16-byte blocks in $mem0
  (func (export "kuz_mm_ctr_crypt") (param $iv_ptr i32) (param $in_ptr i32) (param $out_ptr i32) (param $num_blocks i32) (result i32)
    (local $ctr_lo i64)
    (local $ctr_hi i64)
    (local $ks_lo i64)
    (local $ks_hi i64)
    (local $blk i32)
    (local $off i32)

    (i32.eqz (global.get $tables_ready))
    (@metadata.code.branch_hint "\00")
    (if (then (return (i32.const -1))))

    (i32.le_s (local.get $num_blocks) (i32.const 0))
    (@metadata.code.branch_hint "\00")
    (if (then (return (i32.const 0))))

    (local.set $ctr_lo (i64.load $mem0 (local.get $iv_ptr)))
    (local.set $ctr_hi (i64.load $mem0 (i32.add (local.get $iv_ptr) (i32.const 8))))
    (local.set $blk (i32.const 0))

    (loop $ctr_lp
      (call $encrypt_block_words (local.get $ctr_lo) (local.get $ctr_hi))
      (local.set $ks_hi)
      (local.set $ks_lo)

      (local.set $off (i32.shl (local.get $blk) (i32.const 4)))
      (i64.store $mem0 (i32.add (local.get $out_ptr) (local.get $off))
        (i64.xor (local.get $ks_lo) (i64.load $mem0 (i32.add (local.get $in_ptr) (local.get $off))))
      )
      (i64.store $mem0 (i32.add (i32.add (local.get $out_ptr) (local.get $off)) (i32.const 8))
        (i64.xor (local.get $ks_hi) (i64.load $mem0 (i32.add (i32.add (local.get $in_ptr) (local.get $off)) (i32.const 8))))
      )

      ;; Increment 128-bit big-endian low/high counter
      (local.set $ctr_hi (i64.add (local.get $ctr_hi) (i64.const 1)))
      (i64.eqz (local.get $ctr_hi))
      (@metadata.code.branch_hint "\00")
      (if (then
        (local.set $ctr_lo (i64.add (local.get $ctr_lo) (i64.const 1)))
      ))

      (local.set $blk (i32.add (local.get $blk) (i32.const 1)))
      (i32.lt_u (local.get $blk) (local.get $num_blocks))
      (@metadata.code.branch_hint "\01")
      (br_if $ctr_lp)
    )
    (i32.const 0)
  )

  ;; CBC-MAC over num_blocks 16-byte blocks
  (func (export "kuz_mm_cbc_mac") (param $in_ptr i32) (param $num_blocks i32) (param $tag_ptr i32)
    (local $acc_lo i64)
    (local $acc_hi i64)
    (local $blk i32)
    (local $off i32)

    (local.set $acc_lo (i64.const 0))
    (local.set $acc_hi (i64.const 0))
    (local.set $blk (i32.const 0))

    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $blk) (local.get $num_blocks)))
        (local.set $off (i32.shl (local.get $blk) (i32.const 4)))
        (local.set $acc_lo (i64.xor (local.get $acc_lo) (i64.load $mem0 (i32.add (local.get $in_ptr) (local.get $off)))))
        (local.set $acc_hi (i64.xor (local.get $acc_hi) (i64.load $mem0 (i32.add (i32.add (local.get $in_ptr) (local.get $off)) (i32.const 8)))))
        (call $encrypt_block_words (local.get $acc_lo) (local.get $acc_hi))
        (local.set $acc_hi)
        (local.set $acc_lo)
        (local.set $blk (i32.add (local.get $blk) (i32.const 1)))
        (br $lp)
      )
    )
    (i64.store $mem0 (local.get $tag_ptr) (local.get $acc_lo))
    (i64.store $mem0 (i32.add (local.get $tag_ptr) (i32.const 8)) (local.get $acc_hi))
  )
)
