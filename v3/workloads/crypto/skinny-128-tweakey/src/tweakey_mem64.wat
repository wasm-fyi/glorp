(module
  (import "main" "memory" (memory $m0 i64 1))
  ;; Auxiliary memory64 segment 1: isolated 3x128-bit tweakey round-schedule & S-box bank
  (memory $tweakey_mem i64 1)

  ;; Layout in $tweakey_mem (i64 addressed, 64 KiB):
  ;;   0x0000..0x00FF : 8-bit SKINNY S-box S8 (256 bytes)
  ;;   0x0100..0x01FF : 8-bit inverse S-box S8^-1 (256 bytes)
  ;;   0x0200..0x022F : 40-byte round constants RC[0..39]
  ;;   0x0400..0x43FF : 32 tweakey schedule slots * 512 bytes each:
  ;;     +0..319 : 40 rounds * 8-byte combined round tweakey (TK1^TK2^TK3 rows 0..1)
  ;;     +320..367: 48-byte initial (TK1 || TK2 || TK3) fingerprint
  (func (export "tk_mem_reset")
    (memory.fill $tweakey_mem (i64.const 0) (i32.const 0) (i64.const 65536))
  )

  (func (export "tk_upload_tables") (param $sbox_ptr i64) (param $inv_ptr i64) (param $rc_ptr i64)
    (memory.copy $tweakey_mem $m0 (i64.const 0) (local.get $sbox_ptr) (i64.const 256))
    (memory.copy $tweakey_mem $m0 (i64.const 256) (local.get $inv_ptr) (i64.const 256))
    (memory.copy $tweakey_mem $m0 (i64.const 512) (local.get $rc_ptr) (i64.const 40))
  )

  (func (export "tk_store_schedule") (param $slot i32) (param $rk_ptr i64)
    (local $dst i64)
    (local.set $dst (i64.add (i64.const 1024) (i64.mul (i64.extend_i32_u (local.get $slot)) (i64.const 512))))
    (memory.copy $tweakey_mem $m0 (local.get $dst) (local.get $rk_ptr) (i64.const 320))
    ;; Wipe staging copy in memory 0
    (memory.fill $m0 (local.get $rk_ptr) (i32.const 0) (i64.const 320))
  )

  (func (export "tk_load_round_keys") (param $slot i32) (param $dst_ptr i64)
    (local $src i64)
    (local.set $src (i64.add (i64.const 1024) (i64.mul (i64.extend_i32_u (local.get $slot)) (i64.const 512))))
    (memory.copy $m0 $tweakey_mem (local.get $dst_ptr) (local.get $src) (i64.const 320))
  )

  (func (export "tk_sub_bytes_mem") (param $state_ptr i64) (param $inv i32)
    (local $i i32)
    (local $b i32)
    (local $tbl i64)
    (local.set $tbl (if (result i64) (local.get $inv) (then (i64.const 256)) (else (i64.const 0))))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 16)))
        (local.set $b (i32.load8_u $m0 (i64.add (local.get $state_ptr) (i64.extend_i32_u (local.get $i)))))
        (local.set $b (i32.load8_u $tweakey_mem (i64.add (local.get $tbl) (i64.extend_i32_u (local.get $b)))))
        (i32.store8 $m0 (i64.add (local.get $state_ptr) (i64.extend_i32_u (local.get $i))) (local.get $b))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  (func (export "tk_add_round_tweakey") (param $state_ptr i64) (param $slot i32) (param $round i32)
    (local $rk_off i64)
    (local $rc i32)
    (local $s0 i64)
    (local $k0 i64)
    (local.set $rk_off
      (i64.add
        (i64.add (i64.const 1024) (i64.mul (i64.extend_i32_u (local.get $slot)) (i64.const 512)))
        (i64.extend_i32_u (i32.shl (local.get $round) (i32.const 3)))
      )
    )
    (local.set $s0 (i64.load $m0 (local.get $state_ptr)))
    (local.set $k0 (i64.load $tweakey_mem (local.get $rk_off)))
    (i64.store $m0 (local.get $state_ptr) (i64.xor (local.get $s0) (local.get $k0)))
    ;; Add round constant RC[round] to bytes 0, 4, 8
    (local.set $rc (i32.load8_u $tweakey_mem (i64.add (i64.const 512) (i64.extend_i32_u (local.get $round)))))
    (i32.store8 $m0 (local.get $state_ptr)
      (i32.xor (i32.load8_u $m0 (local.get $state_ptr)) (i32.and (local.get $rc) (i32.const 0x0f))))
    (i32.store8 $m0 (i64.add (local.get $state_ptr) (i64.const 4))
      (i32.xor (i32.load8_u $m0 (i64.add (local.get $state_ptr) (i64.const 4))) (i32.and (i32.shr_u (local.get $rc) (i32.const 4)) (i32.const 0x03))))
    (i32.store8 $m0 (i64.add (local.get $state_ptr) (i64.const 8))
      (i32.xor (i32.load8_u $m0 (i64.add (local.get $state_ptr) (i64.const 8))) (i32.const 0x02)))
  )

  (func (export "tk_bank_digest") (result i64)
    (local $h i64)
    (local $i i64)
    (local.set $h (i64.const 0x9e3779b97f4a7c15))
    (local.set $i (i64.const 0))
    (block $done
      (loop $lp
        (br_if $done (i64.ge_u (local.get $i) (i64.const 2048)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.load $tweakey_mem (i64.shl (local.get $i) (i64.const 3))))
            (i64.const 0x100000001b3)))
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )
)
