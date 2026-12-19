(module
  ;; ==========================================================================
  ;; multimem-reloc-ipc-ring
  ;; Handcrafted Wasm 3.0 dual-memory zero-trust guest/host IPC ring buffer:
  ;;   memory 0 ($guest) : untrusted guest memory (TX/RX rings + data apertures)
  ;;   memory 1 ($ctrl)  : isolated host control memory (TOCTOU-immune shadow
  ;;                       descriptors, routing policy, staging, & audit log)
  ;;
  ;; Exercises:
  ;;   - multi-memory: 2 isolated linear memories ($guest, $ctrl)
  ;;   - bulk-memory: cross-memory memory.copy ($ctrl<-$guest, $guest<-$ctrl),
  ;;     memory.init ($ctrl $route_policy), memory.fill (scrubbing sensitive
  ;;     control buffers after every frame)
  ;;   - sign-ext: i32.extend8_s, i32.extend16_s, i64.extend8_s, i64.extend16_s,
  ;;     i64.extend32_s for signed relocation deltas, wraparound-immune 64-bit
  ;;     bounds checks, signed priority credits, and delta-stream decoding
  ;; ==========================================================================

  (memory $guest 2 4)
  (memory $ctrl 2 4)

  ;; Passive data segment: 8 host channel routing/policy records (8 * 16 = 128 B)
  ;; Per-channel entry (16 bytes):
  ;;   +0: max_payload (u32)
  ;;   +4: op_mask     (u32) — allowed opcodes bitmask
  ;;   +8: base_credit (i32)
  ;;   +12: route_key  (u32)
  (data $route_policy
    ;; ch 0: max=1024, mask=0x3F, credit=64, key=0x11223344
    "\00\04\00\00\3f\00\00\00\40\00\00\00\44\33\22\11"
    ;; ch 1: max=1024, mask=0x3F, credit=64, key=0x22334455
    "\00\04\00\00\3f\00\00\00\40\00\00\00\55\44\33\22"
    ;; ch 2: max=768,  mask=0x3F, credit=48, key=0x33445566
    "\00\03\00\00\3f\00\00\00\30\00\00\00\66\55\44\33"
    ;; ch 3: max=1024, mask=0x3F, credit=64, key=0x44556677
    "\00\04\00\00\3f\00\00\00\40\00\00\00\77\66\55\44"
    ;; ch 4: max=512,  mask=0x3F, credit=32, key=0x55667788
    "\00\02\00\00\3f\00\00\00\20\00\00\00\88\77\66\55"
    ;; ch 5: max=1024, mask=0x3F, credit=64, key=0x66778899
    "\00\04\00\00\3f\00\00\00\40\00\00\00\99\88\77\66"
    ;; ch 6: max=1024, mask=0x3F, credit=64, key=0x778899AA
    "\00\04\00\00\3f\00\00\00\40\00\00\00\aa\99\88\77"
    ;; ch 7: max=1024, mask=0x3F, credit=64, key=0x8899AABB
    "\00\04\00\00\3f\00\00\00\40\00\00\00\bb\aa\99\88"
  )

  ;; Ring & aperture constants
  (global $RING_SLOTS i32 (i32.const 32))
  (global $RING_MASK i32 (i32.const 31))
  (global $DESC_SIZE i32 (i32.const 32))

  ;; $guest layout
  (global $G_TX_RING i32 (i32.const 256))        ;; 0x00100 (32 * 32 = 1024 B)
  (global $G_RX_RING i32 (i32.const 2048))       ;; 0x00800 (32 * 32 = 1024 B)
  (global $G_TX_DATA_LO i32 (i32.const 16384))   ;; 0x04000
  (global $G_TX_DATA_HI i32 (i32.const 98304))   ;; 0x18000 (80 KiB aperture)
  (global $G_RX_DATA_LO i32 (i32.const 98304))   ;; 0x18000 (32 KiB RX reply pool)

  ;; $ctrl layout
  (global $C_POLICY i32 (i32.const 256))         ;; 0x00100 (8 * 16 = 128 B)
  (global $C_CH_STATE i32 (i32.const 512))       ;; 0x00200 (8 * 32 = 256 B)
  (global $C_DESC_SNAP i32 (i32.const 1024))     ;; 0x00400 (32 B TOCTOU-safe snapshot)
  (global $C_COMP_BUILD i32 (i32.const 1056))    ;; 0x00420 (32 B completion builder)
  (global $C_STAGE_IN i32 (i32.const 4096))      ;; 0x01000 (4 KiB bounded payload intake)
  (global $C_STAGE_OUT i32 (i32.const 12288))    ;; 0x03000 (4 KiB reply staging)
  (global $C_AUDIT_LOG i32 (i32.const 32768))    ;; 0x08000 (32 KiB host-only audit log)

  (global $MAGIC_TX i32 (i32.const 0x52494E47))   ;; "RING"
  (global $MAGIC_RX i32 (i32.const 0x41434B33))   ;; "ACK3"

  (global $FNV64_OFFSET i64 (i64.const -3750763034362895579))
  (global $FNV64_PRIME i64 (i64.const 1099511628211))

  ;; Ring cursors & host counters (reset on every benchmark call)
  (global $g_tx_head (mut i32) (i32.const 0))
  (global $h_tx_tail (mut i32) (i32.const 0))
  (global $h_rx_head (mut i32) (i32.const 0))
  (global $g_rx_tail (mut i32) (i32.const 0))
  (global $audit_idx (mut i32) (i32.const 0))
  (global $accepted_cnt (mut i32) (i32.const 0))
  (global $rejected_cnt (mut i32) (i32.const 0))
  (global $host_credit_bal (mut i64) (i64.const 0))
  (global $host_energy_acc (mut i64) (i64.const 0))

  ;; ==========================================================================
  ;; Helpers: FNV hashes & PRNG
  ;; ==========================================================================
  (func $fnv64_mix (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (global.get $FNV64_PRIME))
  )

  (func $xorshift32 (param $x i32) (result i32)
    (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 13))))
    (local.set $x (i32.xor (local.get $x) (i32.shr_u (local.get $x) (i32.const 17))))
    (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 5)))
  )

  ;; Compute FNV-1a 32-bit checksum over bytes in $guest[off .. off+len]
  (func $guest_fnv32 (param $off i32) (param $len i32) (result i32)
    (local $h i32)
    (local $i i32)
    (local.set $h (i32.const -2128831035)) ;; 0x811c9dc5
    (local.set $i (i32.const 0))
    (loop $lp
      (if (i32.lt_u (local.get $i) (local.get $len))
        (then
          (local.set $h
            (i32.mul
              (i32.xor (local.get $h) (i32.load8_u $guest (i32.add (local.get $off) (local.get $i))))
              (i32.const 16777619)))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $lp)
        )
      )
    )
    (local.get $h)
  )

  ;; Compute FNV-1a 32-bit checksum over bytes in $ctrl[off .. off+len]
  (func $ctrl_fnv32 (param $off i32) (param $len i32) (result i32)
    (local $h i32)
    (local $i i32)
    (local.set $h (i32.const -2128831035))
    (local.set $i (i32.const 0))
    (loop $lp
      (if (i32.lt_u (local.get $i) (local.get $len))
        (then
          (local.set $h
            (i32.mul
              (i32.xor (local.get $h) (i32.load8_u $ctrl (i32.add (local.get $off) (local.get $i))))
              (i32.const 16777619)))
          (local.set $i (i32.add (local.get $i) (i32.const 1)))
          (br $lp)
        )
      )
    )
    (local.get $h)
  )

  ;; ==========================================================================
  ;; Stage 0: Reset both memories & load host routing policy via memory.init
  ;; ==========================================================================
  (func $init_ipc_system
    (memory.fill $guest (i32.const 0) (i32.const 0) (i32.const 131072))
    (memory.fill $ctrl (i32.const 0) (i32.const 0) (i32.const 131072))
    (memory.init $ctrl $route_policy (global.get $C_POLICY) (i32.const 0) (i32.const 128))

    (global.set $g_tx_head (i32.const 0))
    (global.set $h_tx_tail (i32.const 0))
    (global.set $h_rx_head (i32.const 0))
    (global.set $g_rx_tail (i32.const 0))
    (global.set $audit_idx (i32.const 0))
    (global.set $accepted_cnt (i32.const 0))
    (global.set $rejected_cnt (i32.const 0))
    (global.set $host_credit_bal (i64.const 1024))
    (global.set $host_energy_acc (i64.const 0))
  )

  ;; ==========================================================================
  ;; Guest Producer: Enqueue 1 frame (valid or adversarial) into $guest TX ring
  ;; ==========================================================================
  (func $guest_produce_frame (param $seq i32) (param $rng i32) (result i32)
    (local $slot i32)
    (local $dptr i32)
    (local $magic i32)
    (local $op i32)
    (local $ch i32)
    (local $prio i32)
    (local $segs i32)
    (local $len i32)
    (local $rel16 i32)
    (local $rel32 i32)
    (local $base i32)
    (local $eff_off i32)
    (local $i i32)
    (local $crc i32)
    (local $mod i32)

    (local.set $slot (i32.and (global.get $g_tx_head) (global.get $RING_MASK)))
    (local.set $dptr (i32.add (global.get $G_TX_RING) (i32.shl (local.get $slot) (i32.const 5))))

    (local.set $magic (global.get $MAGIC_TX))
    (local.set $op (i32.add (i32.rem_u (local.get $seq) (i32.const 5)) (i32.const 1))) ;; 1..5
    (local.set $ch (i32.and (local.get $seq) (i32.const 7)))
    ;; Signed 8-bit priority delta in [-16, +15]
    (local.set $prio (i32.sub (i32.and (local.get $rng) (i32.const 31)) (i32.const 16)))
    (local.set $segs (i32.add (i32.and (i32.shr_u (local.get $rng) (i32.const 5)) (i32.const 3)) (i32.const 1))) ;; 1..4
    ;; Valid payload length: 64..320 bytes (multiple of 16)
    (local.set $len (i32.add (i32.const 64) (i32.shl (i32.and (i32.shr_u (local.get $rng) (i32.const 8)) (i32.const 15)) (i32.const 4))))
    ;; Signed 16-bit relocation delta in [-256, +255]
    (local.set $rel16 (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 12)) (i32.const 511)) (i32.const 256)))
    ;; Signed 32-bit secondary relocation delta in [-128, +127]
    (local.set $rel32 (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 21)) (i32.const 255)) (i32.const 128)))

    ;; Choose safe interior base inside guest TX aperture [0x04000, 0x18000)
    ;; Spread across 32 slots * 2048 bytes = 65536 bytes starting at 0x05000 (20480)
    (local.set $base (i32.add (i32.const 20480) (i32.shl (local.get $slot) (i32.const 11))))
    (local.set $eff_off
      (i32.add (i32.add (local.get $base) (i32.extend16_s (local.get $rel16))) (local.get $rel32)))

    ;; Populate deterministic payload bytes at $eff_off inside $guest
    (local.set $i (i32.const 0))
    (loop $fill_pay
      (local.set $rng (call $xorshift32 (local.get $rng)))
      (i32.store $guest (i32.add (local.get $eff_off) (local.get $i)) (local.get $rng))
      (local.set $i (i32.add (local.get $i) (i32.const 4)))
      (br_if $fill_pay (i32.lt_u (local.get $i) (local.get $len)))
    )
    (local.set $crc (call $guest_fnv32 (local.get $eff_off) (local.get $len)))

    ;; Deterministically inject zero-trust adversarial frames on specific sequences
    (local.set $mod (i32.rem_u (local.get $seq) (i32.const 23)))
    (if (i32.eq (local.get $mod) (i32.const 3))
      (then (local.set $magic (i32.const 0xDEADBEEF))) ;; bad magic
    )
    (if (i32.eq (local.get $mod) (i32.const 7))
      (then (local.set $ch (i32.const 11))) ;; out-of-range channel
    )
    (if (i32.eq (local.get $mod) (i32.const 11))
      (then
        ;; Negative relocation underflow attack: base = 0x4020, rel16 = -256 -> < 0x4000!
        (local.set $base (i32.const 16416))
        (local.set $rel16 (i32.const -256))
      )
    )
    (if (i32.eq (local.get $mod) (i32.const 14))
      (then
        ;; Upper-bound OOB relocation attack via rel32 pushing past 0x18000!
        (local.set $base (i32.const 98000))
        (local.set $rel32 (i32.const 1024))
      )
    )
    (if (i32.eq (local.get $mod) (i32.const 17))
      (then (local.set $len (i32.const 2048))) ;; exceeds channel max_payload
    )
    (if (i32.eq (local.get $mod) (i32.const 19))
      (then (local.set $crc (i32.xor (local.get $crc) (i32.const 0x00FF00FF)))) ;; corrupted CRC
    )
    (if (i32.eq (local.get $mod) (i32.const 21))
      (then (local.set $segs (i32.const 7))) ;; invalid segment count
    )

    ;; Write 32-byte TX descriptor into untrusted $guest ring
    (i32.store $guest offset=0 (local.get $dptr) (local.get $magic))
    (i32.store $guest offset=4 (local.get $dptr) (local.get $seq))
    (i32.store8 $guest offset=8 (local.get $dptr) (local.get $op))
    (i32.store8 $guest offset=9 (local.get $dptr) (local.get $ch))
    (i32.store8 $guest offset=10 (local.get $dptr) (local.get $prio))
    (i32.store8 $guest offset=11 (local.get $dptr) (local.get $segs))
    (i32.store $guest offset=12 (local.get $dptr) (local.get $base))
    (i32.store16 $guest offset=16 (local.get $dptr) (local.get $rel16))
    (i32.store16 $guest offset=18 (local.get $dptr) (local.get $len))
    (i32.store $guest offset=20 (local.get $dptr) (local.get $rel32))
    (i32.store $guest offset=24 (local.get $dptr) (local.get $crc))
    (i32.store $guest offset=28 (local.get $dptr) (i32.const 1))

    (global.set $g_tx_head (i32.add (global.get $g_tx_head) (i32.const 1)))
    (local.get $rng)
  )

  ;; ==========================================================================
  ;; Host Consumer: Zero-Trust TOCTOU-Safe Intake, Validation, Relocation,
  ;;                Opcode Execution (strictly in $ctrl), Reply & Scrub
  ;; ==========================================================================
  (func $host_process_one_frame (result i64)
    (local $tx_slot i32)
    (local $rx_slot i32)
    (local $g_tx_ptr i32)
    (local $g_rx_ptr i32)
    (local $c_snap i32)
    (local $c_comp i32)

    ;; Snapshot descriptor fields (read ONLY from $ctrl!)
    (local $magic i32)
    (local $seq i32)
    (local $op i32)
    (local $ch i32)
    (local $prio_s32 i32)
    (local $prio_s64 i64)
    (local $segs i32)
    (local $base_u32 i32)
    (local $rel16_s32 i32)
    (local $rel16_s64 i64)
    (local $len i32)
    (local $rel32_raw i32)
    (local $rel32_s64 i64)
    (local $exp_crc i32)

    ;; Bounds-checked 64-bit relocated address
    (local $eff_addr64 i64)
    (local $end_addr64 i64)
    (local $eff_addr i32)
    (local $pol_ptr i32)
    (local $max_pay i32)
    (local $route_key i32)

    ;; Processing state
    (local $status i32)
    (local $act_crc i32)
    (local $reply_off i32)
    (local $reply_len i32)
    (local $signed_metric i32)
    (local $reply_digest i64)
    (local $i i32)
    (local $chunk_sz i32)
    (local $seg_i i32)
    (local $acc32 i32)
    (local $s_byte i32)
    (local $s_half i32)
    (local $aud_ptr i32)

    (local.set $tx_slot (i32.and (global.get $h_tx_tail) (global.get $RING_MASK)))
    (local.set $rx_slot (i32.and (global.get $h_rx_head) (global.get $RING_MASK)))
    (local.set $g_tx_ptr (i32.add (global.get $G_TX_RING) (i32.shl (local.get $tx_slot) (i32.const 5))))
    (local.set $g_rx_ptr (i32.add (global.get $G_RX_RING) (i32.shl (local.get $rx_slot) (i32.const 5))))
    (local.set $c_snap (global.get $C_DESC_SNAP))
    (local.set $c_comp (global.get $C_COMP_BUILD))

    ;; STEP 1: Copy untrusted descriptor ONCE from $guest into isolated $ctrl
    (memory.copy $ctrl $guest (local.get $c_snap) (local.get $g_tx_ptr) (global.get $DESC_SIZE))
    (global.set $h_tx_tail (i32.add (global.get $h_tx_tail) (i32.const 1)))

    ;; STEP 2: Read all fields exclusively from $ctrl snapshot (TOCTOU-immune)
    (local.set $magic (i32.load $ctrl offset=0 (local.get $c_snap)))
    (local.set $seq (i32.load $ctrl offset=4 (local.get $c_snap)))
    (local.set $op (i32.load8_u $ctrl offset=8 (local.get $c_snap)))
    (local.set $ch (i32.load8_u $ctrl offset=9 (local.get $c_snap)))
    ;; Explicit sign-ext instructions on wire-format signed fields!
    (local.set $prio_s32 (i32.extend8_s (i32.load8_u $ctrl offset=10 (local.get $c_snap))))
    (local.set $prio_s64 (i64.extend8_s (i64.extend_i32_u (i32.load8_u $ctrl offset=10 (local.get $c_snap)))))
    (local.set $segs (i32.load8_u $ctrl offset=11 (local.get $c_snap)))
    (local.set $base_u32 (i32.load $ctrl offset=12 (local.get $c_snap)))
    (local.set $rel16_s32 (i32.extend16_s (i32.load16_u $ctrl offset=16 (local.get $c_snap))))
    (local.set $rel16_s64 (i64.extend16_s (i64.extend_i32_u (i32.load16_u $ctrl offset=16 (local.get $c_snap)))))
    (local.set $len (i32.load16_u $ctrl offset=18 (local.get $c_snap)))
    (local.set $rel32_raw (i32.load $ctrl offset=20 (local.get $c_snap)))
    (local.set $rel32_s64 (i64.extend32_s (i64.extend_i32_u (local.get $rel32_raw))))
    (local.set $exp_crc (i32.load $ctrl offset=24 (local.get $c_snap)))

    (local.set $status (i32.const 0))
    (local.set $reply_off (i32.add (global.get $G_RX_DATA_LO) (i32.shl (local.get $rx_slot) (i32.const 10))))
    (local.set $reply_len (i32.const 0))
    (local.set $signed_metric (local.get $prio_s32))
    (local.set $reply_digest (global.get $FNV64_OFFSET))

    (block $done_validate
      ;; Check magic
      (if (i32.ne (local.get $magic) (global.get $MAGIC_TX))
        (then (local.set $status (i32.const -1)) (br $done_validate))
      )
      ;; Check channel in [0, 7]
      (if (i32.ge_u (local.get $ch) (i32.const 8))
        (then (local.set $status (i32.const -2)) (br $done_validate))
      )
      ;; Check scatter-gather segment count in [1, 4]
      (if (i32.or (i32.eqz (local.get $segs)) (i32.gt_u (local.get $segs) (i32.const 4)))
        (then (local.set $status (i32.const -6)) (br $done_validate))
      )
      ;; Check payload length against channel policy in $ctrl
      (local.set $pol_ptr (i32.add (global.get $C_POLICY) (i32.shl (local.get $ch) (i32.const 4))))
      (local.set $max_pay (i32.load $ctrl offset=0 (local.get $pol_ptr)))
      (local.set $route_key (i32.load $ctrl offset=12 (local.get $pol_ptr)))
      (if (i32.or (i32.eqz (local.get $len)) (i32.gt_u (local.get $len) (local.get $max_pay)))
        (then (local.set $status (i32.const -4)) (br $done_validate))
      )

      ;; STEP 3: Wraparound-immune 64-bit signed relocation bounds check
      ;; eff_addr64 = u64(base_u32) + sext16_64(rel16) + sext32_64(rel32)
      (local.set $eff_addr64
        (i64.add
          (i64.add (i64.extend_i32_u (local.get $base_u32)) (local.get $rel16_s64))
          (local.get $rel32_s64)))
      (local.set $end_addr64 (i64.add (local.get $eff_addr64) (i64.extend_i32_u (local.get $len))))
      (if (i32.or
            (i64.lt_s (local.get $eff_addr64) (i64.extend_i32_u (global.get $G_TX_DATA_LO)))
            (i64.gt_s (local.get $end_addr64) (i64.extend_i32_u (global.get $G_TX_DATA_HI))))
        (then (local.set $status (i32.const -3)) (br $done_validate))
      )
      (local.set $eff_addr (i32.wrap_i64 (local.get $eff_addr64)))

      ;; STEP 4: Bounded scatter-gather copy from untrusted $guest -> isolated $ctrl
      (local.set $chunk_sz (i32.div_u (local.get $len) (local.get $segs)))
      (local.set $seg_i (i32.const 0))
      (local.set $i (i32.const 0))
      (loop $sg_copy
        (if (i32.eq (i32.add (local.get $seg_i) (i32.const 1)) (local.get $segs))
          (then
            ;; Last segment copies exact remainder
            (memory.copy $ctrl $guest
              (i32.add (global.get $C_STAGE_IN) (local.get $i))
              (i32.add (local.get $eff_addr) (local.get $i))
              (i32.sub (local.get $len) (local.get $i)))
          )
          (else
            (memory.copy $ctrl $guest
              (i32.add (global.get $C_STAGE_IN) (local.get $i))
              (i32.add (local.get $eff_addr) (local.get $i))
              (local.get $chunk_sz))
            (local.set $i (i32.add (local.get $i) (local.get $chunk_sz)))
            (local.set $seg_i (i32.add (local.get $seg_i) (i32.const 1)))
            (br $sg_copy)
          )
        )
      )

      ;; STEP 5: Verify payload integrity CRC inside $ctrl
      (local.set $act_crc (call $ctrl_fnv32 (global.get $C_STAGE_IN) (local.get $len)))
      (if (i32.ne (local.get $act_crc) (local.get $exp_crc))
        (then (local.set $status (i32.const -5)) (br $done_validate))
      )

      ;; STEP 6: Update host channel credit balance using sign-extended 64-bit prio_delta
      (global.set $host_credit_bal (i64.add (global.get $host_credit_bal) (local.get $prio_s64)))

      ;; STEP 7: Execute IPC opcode handler strictly on isolated $ctrl staging buffer
      (local.set $acc32 (i32.add (local.get $rel16_s32) (local.get $prio_s32)))
      (local.set $reply_len (local.get $len))

      ;; Op 1: ECHO_CRC — XOR-keyed sanitized echo into $C_STAGE_OUT
      (if (i32.eq (local.get $op) (i32.const 1))
        (then
          (local.set $i (i32.const 0))
          (loop $op1
            (i32.store $ctrl
              (i32.add (global.get $C_STAGE_OUT) (local.get $i))
              (i32.xor
                (i32.load $ctrl (i32.add (global.get $C_STAGE_IN) (local.get $i)))
                (local.get $route_key)))
            (local.set $i (i32.add (local.get $i) (i32.const 4)))
            (br_if $op1 (i32.lt_u (local.get $i) (local.get $len)))
          )
        )
      )

      ;; Op 2: DELTA_DECODE — decode signed 8-bit delta stream via i32.extend8_s
      (if (i32.eq (local.get $op) (i32.const 2))
        (then
          (local.set $i (i32.const 0))
          (loop $op2
            (local.set $s_byte
              (i32.extend8_s (i32.load8_u $ctrl (i32.add (global.get $C_STAGE_IN) (local.get $i)))))
            (local.set $acc32 (i32.add (local.get $acc32) (local.get $s_byte)))
            (i32.store8 $ctrl (i32.add (global.get $C_STAGE_OUT) (local.get $i)) (local.get $acc32))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br_if $op2 (i32.lt_u (local.get $i) (local.get $len)))
          )
          (local.set $signed_metric (local.get $acc32))
        )
      )

      ;; Op 3: RELOC_PATCH — apply signed 16-bit relocation offsets via i32.extend16_s & i64.extend16_s
      (if (i32.eq (local.get $op) (i32.const 3))
        (then
          (local.set $i (i32.const 0))
          (loop $op3
            (local.set $s_half
              (i32.extend16_s (i32.load16_u $ctrl (i32.add (global.get $C_STAGE_IN) (local.get $i)))))
            (local.set $acc32 (i32.add (local.get $acc32) (local.get $s_half)))
            (global.set $host_energy_acc
              (i64.add (global.get $host_energy_acc)
                (i64.extend16_s (i64.extend_i32_u (i32.load16_u $ctrl (i32.add (global.get $C_STAGE_IN) (local.get $i)))))))
            (i32.store16 $ctrl
              (i32.add (global.get $C_STAGE_OUT) (local.get $i))
              (i32.add (local.get $s_half) (local.get $rel16_s32)))
            (local.set $i (i32.add (local.get $i) (i32.const 2)))
            (br_if $op3 (i32.lt_u (local.get $i) (local.get $len)))
          )
          (local.set $signed_metric (local.get $acc32))
        )
      )

      ;; Op 4: ROUTE_AGG — signed 32-bit telemetry aggregation via i64.extend32_s
      (if (i32.eq (local.get $op) (i32.const 4))
        (then
          (local.set $i (i32.const 0))
          (loop $op4
            (global.set $host_energy_acc
              (i64.add (global.get $host_energy_acc)
                (i64.extend32_s
                  (i64.extend_i32_u (i32.load $ctrl (i32.add (global.get $C_STAGE_IN) (local.get $i)))))))
            (i32.store $ctrl
              (i32.add (global.get $C_STAGE_OUT) (local.get $i))
              (i32.add
                (i32.load $ctrl (i32.add (global.get $C_STAGE_IN) (local.get $i)))
                (local.get $rel32_raw)))
            (local.set $i (i32.add (local.get $i) (i32.const 4)))
            (br_if $op4 (i32.lt_u (local.get $i) (local.get $len)))
          )
          (local.set $signed_metric (i32.wrap_i64 (global.get $host_energy_acc)))
        )
      )

      ;; Op 5: SCATTER_HASH — fold payload with channel route_key & reverse-copy chunks
      (if (i32.eq (local.get $op) (i32.const 5))
        (then
          (local.set $i (i32.const 0))
          (loop $op5
            (i32.store $ctrl
              (i32.add (global.get $C_STAGE_OUT) (local.get $i))
              (i32.rotl
                (i32.xor
                  (i32.load $ctrl (i32.add (global.get $C_STAGE_IN) (i32.sub (i32.sub (local.get $len) (i32.const 4)) (local.get $i))))
                  (local.get $route_key))
                (i32.const 7)))
            (local.set $i (i32.add (local.get $i) (i32.const 4)))
            (br_if $op5 (i32.lt_u (local.get $i) (local.get $len)))
          )
        )
      )

      ;; Compute reply digest strictly inside $ctrl
      (local.set $reply_digest (call $fnv64_mix (global.get $FNV64_OFFSET) (i64.extend_i32_u (local.get $act_crc))))
      (local.set $i (i32.const 0))
      (loop $hash_out
        (local.set $reply_digest
          (call $fnv64_mix (local.get $reply_digest)
            (i64.load $ctrl (i32.add (global.get $C_STAGE_OUT) (local.get $i)))))
        (local.set $i (i32.add (local.get $i) (i32.const 8)))
        (br_if $hash_out (i32.lt_u (local.get $i) (local.get $reply_len)))
      )

      ;; Copy sanitized reply payload from $ctrl -> $guest RX aperture
      (memory.copy $guest $ctrl (local.get $reply_off) (global.get $C_STAGE_OUT) (local.get $reply_len))
    )

    ;; Update accepted / rejected telemetry counters
    (if (i32.eqz (local.get $status))
      (then (global.set $accepted_cnt (i32.add (global.get $accepted_cnt) (i32.const 1))))
      (else (global.set $rejected_cnt (i32.add (global.get $rejected_cnt) (i32.const 1))))
    )

    ;; Build completion descriptor in $ctrl[$C_COMP_BUILD]
    (i32.store $ctrl offset=0 (local.get $c_comp) (global.get $MAGIC_RX))
    (i32.store $ctrl offset=4 (local.get $c_comp) (local.get $seq))
    (i32.store $ctrl offset=8 (local.get $c_comp) (local.get $status))
    (i32.store $ctrl offset=12 (local.get $c_comp) (local.get $reply_off))
    (i32.store $ctrl offset=16 (local.get $c_comp) (local.get $reply_len))
    (i32.store $ctrl offset=20 (local.get $c_comp) (local.get $signed_metric))
    (i64.store $ctrl offset=24 (local.get $c_comp) (local.get $reply_digest))

    ;; Record host-only audit entry in $ctrl[$C_AUDIT_LOG]
    (local.set $aud_ptr
      (i32.add (global.get $C_AUDIT_LOG)
        (i32.shl (i32.and (global.get $audit_idx) (i32.const 1023)) (i32.const 4))))
    (i32.store $ctrl offset=0 (local.get $aud_ptr) (local.get $seq))
    (i32.store $ctrl offset=4 (local.get $aud_ptr) (local.get $status))
    (i64.store $ctrl offset=8 (local.get $aud_ptr) (local.get $reply_digest))
    (global.set $audit_idx (i32.add (global.get $audit_idx) (i32.const 1)))

    ;; Commit completion descriptor from $ctrl -> $guest RX ring via memory.copy $guest $ctrl
    (memory.copy $guest $ctrl (local.get $g_rx_ptr) (local.get $c_comp) (global.get $DESC_SIZE))
    (global.set $h_rx_head (i32.add (global.get $h_rx_head) (i32.const 1)))

    ;; Zero-trust hygiene: scrub $ctrl staging buffers so zero residual data persists!
    (memory.fill $ctrl (global.get $C_STAGE_IN) (i32.const 0) (i32.const 1024))
    (memory.fill $ctrl (global.get $C_STAGE_OUT) (i32.const 0) (i32.const 1024))

    (local.get $reply_digest)
  )

  ;; ==========================================================================
  ;; Guest Consumer: Drain 1 completion from $guest RX ring and verify reply
  ;; ==========================================================================
  (func $guest_consume_completion (result i64)
    (local $slot i32)
    (local $rptr i32)
    (local $status i32)
    (local $roff i32)
    (local $rlen i32)
    (local $metric i32)
    (local $dg i64)
    (local $h i64)

    (local.set $slot (i32.and (global.get $g_rx_tail) (global.get $RING_MASK)))
    (local.set $rptr (i32.add (global.get $G_RX_RING) (i32.shl (local.get $slot) (i32.const 5))))
    (global.set $g_rx_tail (i32.add (global.get $g_rx_tail) (i32.const 1)))

    (local.set $status (i32.load $guest offset=8 (local.get $rptr)))
    (local.set $roff (i32.load $guest offset=12 (local.get $rptr)))
    (local.set $rlen (i32.load $guest offset=16 (local.get $rptr)))
    (local.set $metric (i32.load $guest offset=20 (local.get $rptr)))
    (local.set $dg (i64.load $guest offset=24 (local.get $rptr)))

    (local.set $h (call $fnv64_mix (global.get $FNV64_OFFSET) (i64.extend_i32_s (local.get $status))))
    (local.set $h (call $fnv64_mix (local.get $h) (i64.extend_i32_s (local.get $metric))))
    (local.set $h (call $fnv64_mix (local.get $h) (local.get $dg)))
    (if (i32.and (i32.eqz (local.get $status)) (i32.gt_u (local.get $rlen) (i32.const 0)))
      (then
        (local.set $h
          (call $fnv64_mix (local.get $h)
            (i64.extend_i32_u (call $guest_fnv32 (local.get $roff) (local.get $rlen)))))
      )
    )
    (local.get $h)
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (pure, idempotent, zero imports)
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $batch i32)
    (local $k i32)
    (local $seq i32)
    (local $rng i32)
    (local $acc i64)
    (local $i i32)

    (call $init_ipc_system)

    (local.set $rng (i32.const 0x243F6A88))
    (local.set $seq (i32.const 0))
    (local.set $acc (global.get $FNV64_OFFSET))

    ;; 16 batches * 16 frames = 256 frames (8 full wrap-arounds of 32-slot ring)
    (local.set $batch (i32.const 0))
    (loop $batches
      ;; Guest produces 16 frames into $guest TX ring
      (local.set $k (i32.const 0))
      (loop $prod
        (local.set $rng (call $guest_produce_frame (local.get $seq) (local.get $rng)))
        (local.set $seq (i32.add (local.get $seq) (i32.const 1)))
        (local.set $k (i32.add (local.get $k) (i32.const 1)))
        (br_if $prod (i32.lt_u (local.get $k) (i32.const 16)))
      )

      ;; Host drains all 16 frames through isolated $ctrl memory
      (local.set $k (i32.const 0))
      (loop $host_drain
        (local.set $acc (call $fnv64_mix (local.get $acc) (call $host_process_one_frame)))
        (local.set $k (i32.add (local.get $k) (i32.const 1)))
        (br_if $host_drain (i32.lt_u (local.get $k) (i32.const 16)))
      )

      ;; Guest drains all 16 completions from $guest RX ring
      (local.set $k (i32.const 0))
      (loop $guest_drain
        (local.set $acc (call $fnv64_mix (local.get $acc) (call $guest_consume_completion)))
        (local.set $k (i32.add (local.get $k) (i32.const 1)))
        (br_if $guest_drain (i32.lt_u (local.get $k) (i32.const 16)))
      )

      (local.set $batch (i32.add (local.get $batch) (i32.const 1)))
      (br_if $batches (i32.lt_u (local.get $batch) (i32.const 16)))
    )

    ;; Fold host-private audit log & telemetry from $ctrl
    (local.set $i (i32.const 0))
    (loop $fold_audit
      (local.set $acc
        (call $fnv64_mix (local.get $acc)
          (i64.load $ctrl (i32.add (global.get $C_AUDIT_LOG) (i32.shl (local.get $i) (i32.const 4))))))
      (local.set $acc
        (call $fnv64_mix (local.get $acc)
          (i64.load $ctrl (i32.add (i32.add (global.get $C_AUDIT_LOG) (i32.const 8)) (i32.shl (local.get $i) (i32.const 4))))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $fold_audit (i32.lt_u (local.get $i) (i32.const 256)))
    )

    (local.set $acc (call $fnv64_mix (local.get $acc) (i64.extend_i32_u (global.get $accepted_cnt))))
    (local.set $acc (call $fnv64_mix (local.get $acc) (i64.extend_i32_u (global.get $rejected_cnt))))
    (local.set $acc (call $fnv64_mix (local.get $acc) (global.get $host_credit_bal)))
    (call $fnv64_mix (local.get $acc) (global.get $host_energy_acc))
  )
)
