(module
  ;; ============================================================================
  ;; bulk-memory-table-ring (Wasm 2.0)
  ;; Exercises:
  ;;   - Multiple passive data segments + memory.init + data.drop
  ;;   - Overlapping forward (dst < src) and backward (dst > src) memory.copy
  ;;   - Unaligned / odd-length / page-edge memory.fill and zero-length edge cases
  ;;   - Dual funcref tables + boot table + passive elem segments
  ;;   - table.init, elem.drop, intra-table overlapping forward/backward table.copy,
  ;;     and cross-table table.copy + multi-table call_indirect
  ;; Pure, zero imports, strictly idempotent across repeated invocations.
  ;; ============================================================================

  (type $ring_op (func (param i32 i32 i32) (result i32)))

  ;; 1 page (65536 bytes):
  ;;   0x0000..0x0040 : Static ROM populated once via memory.init + data.drop
  ;;   0x0100..0x4100 : Primary ring buffer (16384 bytes)
  ;;   0x4100..0x8100 : Shadow ring buffer  (16384 bytes)
  ;;   0xF000..0x10000: High-end boundary zone (4096 bytes reaching exact 65536)
  (memory $mem 1)

  ;; Dual working dispatch tables + one-time boot table
  (table $tbl_a 32 funcref)
  (table $tbl_b 32 funcref)
  (table $tbl_boot 4 funcref)

  ;; Guards one-time passive segment drops for idempotency across calls
  (global $booted (mut i32) (i32.const 0))

  ;; Passive data segment 0: initialized once to 0x0000..0x0040 then dropped
  (data $boot_rom
    "\1f\8b\08\00\a1\b2\c3\d4\55\aa\33\cc\0f\f0\96\69"
    "\7e\e7\bd\db\42\24\18\81\63\36\c9\9c\5a\a5\f1\1f"
    "\01\23\45\67\89\ab\cd\ef\fe\dc\ba\98\76\54\32\10"
    "\d1\68\b4\5a\2d\96\4b\a5\d2\69\34\9a\cd\e6\73\39"
  )

  ;; Passive data segment 1 (128 bytes): reusable ring pattern A
  (data $seg_alpha
    "\00\11\22\33\44\55\66\77\88\99\aa\bb\cc\dd\ee\ff"
    "\13\27\3b\4f\63\77\8b\9f\b3\c7\db\ef\05\19\2d\41"
    "\f7\e3\cf\bb\a7\93\7f\6b\57\43\2f\1b\07\f3\df\cb"
    "\5d\71\85\99\ad\c1\d5\e9\fd\11\25\39\4d\61\75\89"
    "\a1\b5\c9\dd\f1\05\19\2d\41\55\69\7d\91\a5\b9\cd"
    "\3c\c3\5a\a5\69\96\0f\f0\1e\e1\2d\d2\4b\b4\78\87"
    "\80\81\83\87\8f\9f\bf\ff\7f\7e\7c\78\70\60\40\00"
    "\de\ad\be\ef\ca\fe\ba\be\ba\ad\f0\0d\13\37\c0\de"
  )

  ;; Passive data segment 2 (128 bytes): reusable ring pattern B
  (data $seg_beta
    "\9e\37\79\b9\7f\4a\7c\15\bf\58\47\6d\1c\e4\e5\b9"
    "\94\d0\49\bb\13\31\11\eb\51\7c\c1\b7\27\22\0a\95"
    "\24\3f\6a\88\85\a3\08\d3\13\19\8a\2e\03\70\73\44"
    "\a4\09\38\22\29\9f\31\d0\08\2e\fa\98\ec\4e\6c\89"
    "\45\28\21\e6\38\d0\13\77\be\54\66\cf\34\e9\0c\6c"
    "\c0\ac\29\b7\c9\7c\50\dd\3f\84\d5\b5\b5\47\09\17"
    "\92\16\d5\d9\89\79\fb\1b\d1\31\0b\a6\98\df\b5\ac"
    "\2f\fd\72\db\d0\1a\df\b7\b8\e1\af\ed\6a\26\7e\96"
  )

  ;; Passive data segment 3 (64 bytes): reusable ring pattern C
  (data $seg_gamma
    "\6a\09\e6\67\bb\67\ae\85\3c\6e\f3\72\a5\4f\f5\3a"
    "\51\0e\52\7f\9b\05\68\8c\1f\83\d9\ab\5b\e0\cd\19"
    "\42\8a\2f\98\71\37\44\91\b5\c0\fb\cf\e9\b5\db\a5"
    "\39\56\c2\5b\59\f1\11\f1\92\3f\82\a4\ab\1c\5e\d5"
  )

  ;; Passive element segments
  (elem $elem_boot func $op_xor_stride $op_add_rot $op_crc_step $op_byte_swap)
  (elem $elem_ops_a func
    $op_xor_stride $op_add_rot $op_crc_step $op_byte_swap
    $op_diff_fold  $op_nib_mix $op_weighted $op_feistel_word)
  (elem $elem_ops_b func
    $op_feistel_word $op_weighted $op_nib_mix $op_diff_fold
    $op_byte_swap    $op_crc_step $op_add_rot $op_xor_stride)

  ;; ----------------------------------------------------------------------------
  ;; 64-bit SplitMix/FNV mixer
  ;; ----------------------------------------------------------------------------
  (func $mix64 (param $h i64) (param $v i64) (result i64)
    (local.set $h (i64.xor (local.get $h) (local.get $v)))
    (local.set $h (i64.mul (local.get $h) (i64.const 0x100000001b3)))
    (i64.xor (local.get $h) (i64.shr_u (local.get $h) (i64.const 31)))
  )

  ;; ----------------------------------------------------------------------------
  ;; 8 Ring-buffer transformation kernels invoked via dual funcref tables
  ;; ----------------------------------------------------------------------------
  (func $op_xor_stride (type $ring_op) (param $base i32) (param $len i32) (param $seed i32) (result i32)
    (local $i i32)
    (local $w i32)
    (local $acc i32)
    (local.set $acc (local.get $seed))
    (local.set $i (i32.const 0))
    (loop $lp
      (if (i32.lt_u (i32.add (local.get $i) (i32.const 4)) (local.get $len))
        (then
          (local.set $w (i32.load (i32.add (local.get $base) (local.get $i))))
          (local.set $w (i32.xor (local.get $w) (i32.rotl (local.get $acc) (i32.const 5))))
          (i32.store (i32.add (local.get $base) (local.get $i)) (local.get $w))
          (local.set $acc (i32.add (local.get $acc) (local.get $w)))
          (local.set $i (i32.add (local.get $i) (i32.const 16)))
          (br $lp)
        )
      )
    )
    (local.get $acc)
  )

  (func $op_add_rot (type $ring_op) (param $base i32) (param $len i32) (param $seed i32) (result i32)
    (local $i i32)
    (local $w i32)
    (local $acc i32)
    (local.set $acc (i32.xor (local.get $seed) (i32.const 0x9e3779b9)))
    (local.set $i (i32.const 0))
    (loop $lp
      (if (i32.lt_u (i32.add (local.get $i) (i32.const 4)) (local.get $len))
        (then
          (local.set $w (i32.load (i32.add (local.get $base) (local.get $i))))
          (local.set $w (i32.rotl (i32.add (local.get $w) (local.get $acc)) (i32.const 7)))
          (i32.store (i32.add (local.get $base) (local.get $i)) (local.get $w))
          (local.set $acc (i32.xor (local.get $acc) (local.get $w)))
          (local.set $i (i32.add (local.get $i) (i32.const 20)))
          (br $lp)
        )
      )
    )
    (local.get $acc)
  )

  (func $op_crc_step (type $ring_op) (param $base i32) (param $len i32) (param $seed i32) (result i32)
    (local $i i32)
    (local $b i32)
    (local $crc i32)
    (local.set $crc (i32.xor (local.get $seed) (i32.const 0xffffffff)))
    (local.set $i (i32.const 0))
    (loop $lp
      (if (i32.lt_u (local.get $i) (local.get $len))
        (then
          (local.set $b (i32.load8_u (i32.add (local.get $base) (local.get $i))))
          (local.set $crc (i32.xor (local.get $crc) (local.get $b)))
          (local.set $crc
            (i32.xor
              (i32.shr_u (local.get $crc) (i32.const 1))
              (i32.mul (i32.and (local.get $crc) (i32.const 1)) (i32.const 0xedb88320))
            )
          )
          (local.set $i (i32.add (local.get $i) (i32.const 7)))
          (br $lp)
        )
      )
    )
    (i32.xor (local.get $crc) (i32.const 0xffffffff))
  )

  (func $op_byte_swap (type $ring_op) (param $base i32) (param $len i32) (param $seed i32) (result i32)
    (local $i i32)
    (local $w i32)
    (local $sw i32)
    (local $acc i32)
    (local.set $acc (local.get $seed))
    (local.set $i (i32.const 4))
    (loop $lp
      (if (i32.lt_u (i32.add (local.get $i) (i32.const 4)) (local.get $len))
        (then
          (local.set $w (i32.load (i32.add (local.get $base) (local.get $i))))
          (local.set $sw
            (i32.or
              (i32.or
                (i32.shl (i32.and (local.get $w) (i32.const 0xff)) (i32.const 24))
                (i32.shl (i32.and (local.get $w) (i32.const 0xff00)) (i32.const 8))
              )
              (i32.or
                (i32.shr_u (i32.and (local.get $w) (i32.const 0xff0000)) (i32.const 8))
                (i32.shr_u (local.get $w) (i32.const 24))
              )
            )
          )
          (i32.store (i32.add (local.get $base) (local.get $i)) (local.get $sw))
          (local.set $acc (i32.xor (i32.rotl (local.get $acc) (i32.const 3)) (local.get $sw)))
          (local.set $i (i32.add (local.get $i) (i32.const 24)))
          (br $lp)
        )
      )
    )
    (local.get $acc)
  )

  (func $op_diff_fold (type $ring_op) (param $base i32) (param $len i32) (param $seed i32) (result i32)
    (local $i i32)
    (local $prev i32)
    (local $cur i32)
    (local $acc i32)
    (local.set $prev (i32.and (local.get $seed) (i32.const 0xff)))
    (local.set $acc (local.get $seed))
    (local.set $i (i32.const 0))
    (loop $lp
      (if (i32.lt_u (local.get $i) (local.get $len))
        (then
          (local.set $cur (i32.load8_u (i32.add (local.get $base) (local.get $i))))
          (i32.store8 (i32.add (local.get $base) (local.get $i)) (i32.sub (local.get $cur) (local.get $prev)))
          (local.set $acc (i32.add (i32.mul (local.get $acc) (i32.const 33)) (local.get $cur)))
          (local.set $prev (local.get $cur))
          (local.set $i (i32.add (local.get $i) (i32.const 11)))
          (br $lp)
        )
      )
    )
    (local.get $acc)
  )

  (func $op_nib_mix (type $ring_op) (param $base i32) (param $len i32) (param $seed i32) (result i32)
    (local $i i32)
    (local $b i32)
    (local $m i32)
    (local $acc i32)
    (local.set $acc (local.get $seed))
    (local.set $i (i32.const 1))
    (loop $lp
      (if (i32.lt_u (local.get $i) (local.get $len))
        (then
          (local.set $b (i32.load8_u (i32.add (local.get $base) (local.get $i))))
          (local.set $m (i32.or (i32.shl (i32.and (local.get $b) (i32.const 0x0f)) (i32.const 4)) (i32.shr_u (local.get $b) (i32.const 4))))
          (i32.store8 (i32.add (local.get $base) (local.get $i)) (i32.xor (local.get $m) (i32.and (local.get $seed) (i32.const 0xff))))
          (local.set $acc (i32.xor (local.get $acc) (i32.shl (local.get $m) (i32.and (local.get $i) (i32.const 24)))))
          (local.set $i (i32.add (local.get $i) (i32.const 13)))
          (br $lp)
        )
      )
    )
    (local.get $acc)
  )

  (func $op_weighted (type $ring_op) (param $base i32) (param $len i32) (param $seed i32) (result i32)
    (local $i i32)
    (local $w i32)
    (local $rom i32)
    (local $acc i32)
    (local.set $acc (local.get $seed))
    (local.set $i (i32.const 0))
    (loop $lp
      (if (i32.lt_u (i32.add (local.get $i) (i32.const 4)) (local.get $len))
        (then
          (local.set $w (i32.load (i32.add (local.get $base) (local.get $i))))
          (local.set $rom (i32.load (i32.and (local.get $i) (i32.const 60))))
          (local.set $acc (i32.add (i32.rotl (local.get $acc) (i32.const 11)) (i32.mul (local.get $w) (i32.or (local.get $rom) (i32.const 1)))))
          (local.set $i (i32.add (local.get $i) (i32.const 28)))
          (br $lp)
        )
      )
    )
    (local.get $acc)
  )

  (func $op_feistel_word (type $ring_op) (param $base i32) (param $len i32) (param $seed i32) (result i32)
    (local $i i32)
    (local $l i32)
    (local $r i32)
    (local $t i32)
    (local $acc i32)
    (local.set $acc (local.get $seed))
    (local.set $i (i32.const 0))
    (loop $lp
      (if (i32.lt_u (i32.add (local.get $i) (i32.const 8)) (local.get $len))
        (then
          (local.set $l (i32.load (i32.add (local.get $base) (local.get $i))))
          (local.set $r (i32.load offset=4 (i32.add (local.get $base) (local.get $i))))
          (local.set $t (i32.xor (local.get $l) (i32.mul (i32.rotl (local.get $r) (i32.const 9)) (i32.const 0x85ebca6b))))
          (i32.store (i32.add (local.get $base) (local.get $i)) (local.get $r))
          (i32.store offset=4 (i32.add (local.get $base) (local.get $i)) (local.get $t))
          (local.set $acc (i32.xor (local.get $acc) (i32.add (local.get $r) (local.get $t))))
          (local.set $i (i32.add (local.get $i) (i32.const 32)))
          (br $lp)
        )
      )
    )
    (local.get $acc)
  )

  ;; ----------------------------------------------------------------------------
  ;; One-time passive ROM & boot-table init + data.drop / elem.drop
  ;; Also verifies zero-length init & idempotent re-drop on already-dropped segments
  ;; ----------------------------------------------------------------------------
  (func $ensure_boot
    (if (i32.eqz (global.get $booted))
      (then
        (memory.init $boot_rom (i32.const 0) (i32.const 0) (i32.const 64))
        (data.drop $boot_rom)

        (table.init $tbl_boot $elem_boot (i32.const 0) (i32.const 0) (i32.const 4))
        (elem.drop $elem_boot)

        (global.set $booted (i32.const 1))
      )
    )

    ;; Wasm 2.0 spec edge cases: zero-length init and repeated drop on dropped segments
    (memory.init $boot_rom (i32.const 0) (i32.const 0) (i32.const 0))
    (memory.init $boot_rom (i32.const 65536) (i32.const 0) (i32.const 0))
    (data.drop $boot_rom)

    (table.init $tbl_boot $elem_boot (i32.const 0) (i32.const 0) (i32.const 0))
    (table.init $tbl_boot $elem_boot (i32.const 4) (i32.const 0) (i32.const 0))
    (elem.drop $elem_boot)
  )

  ;; ----------------------------------------------------------------------------
  ;; Reset ring memory & dual tables cleanly for deterministic execution
  ;; ----------------------------------------------------------------------------
  (func $reset_state
    (local $off i32)

    ;; Clear primary ring (0x0100..0x4100), shadow ring (0x4100..0x8100), high zone (0xF000..0x10000)
    (memory.fill (i32.const 256) (i32.const 0x5a) (i32.const 16384))
    (memory.fill (i32.const 16640) (i32.const 0xa5) (i32.const 16384))
    (memory.fill (i32.const 61440) (i32.const 0x3c) (i32.const 4096))

    ;; Zero-length memory.fill & memory.copy right at exact end of linear memory (65536)
    (memory.fill (i32.const 65536) (i32.const 0xff) (i32.const 0))
    (memory.copy (i32.const 65536) (i32.const 65536) (i32.const 0))

    ;; Seed primary ring with repeating tiles from all 3 reusable passive data segments
    (local.set $off (i32.const 0))
    (loop $seed_lp
      (memory.init $seg_alpha (i32.add (i32.const 256) (local.get $off)) (i32.const 0) (i32.const 128))
      (memory.init $seg_beta  (i32.add (i32.const 384) (local.get $off)) (i32.const 0) (i32.const 128))
      (memory.init $seg_gamma (i32.add (i32.const 512) (local.get $off)) (i32.const 0) (i32.const 64))
      (memory.init $seg_gamma (i32.add (i32.const 576) (local.get $off)) (i32.const 0) (i32.const 64))
      (local.set $off (i32.add (local.get $off) (i32.const 384)))
      (br_if $seed_lp (i32.le_u (i32.add (local.get $off) (i32.const 384)) (i32.const 16384)))
    )

    ;; Copy tail of ROM into remaining ring tail
    (memory.copy (i32.add (i32.const 256) (local.get $off)) (i32.const 0) (i32.const 64))
    ;; Copy primary ring into shadow ring (non-overlapping 16 KiB bulk copy)
    (memory.copy (i32.const 16640) (i32.const 256) (i32.const 16384))

    ;; Initialize dual funcref tables from reusable passive elem segments (32 slots each)
    (table.init $tbl_a $elem_ops_a (i32.const 0)  (i32.const 0) (i32.const 8))
    (table.init $tbl_a $elem_ops_b (i32.const 8)  (i32.const 0) (i32.const 8))
    (table.init $tbl_a $elem_ops_a (i32.const 16) (i32.const 0) (i32.const 8))
    (table.init $tbl_a $elem_ops_b (i32.const 24) (i32.const 0) (i32.const 8))

    (table.init $tbl_b $elem_ops_b (i32.const 0)  (i32.const 0) (i32.const 8))
    (table.init $tbl_b $elem_ops_a (i32.const 8)  (i32.const 0) (i32.const 8))
    (table.init $tbl_b $elem_ops_b (i32.const 16) (i32.const 0) (i32.const 8))
    (table.init $tbl_b $elem_ops_a (i32.const 24) (i32.const 0) (i32.const 8))

    ;; Zero-length table.init and table.copy at exact end of table (index 32)
    (table.init $tbl_a $elem_ops_a (i32.const 32) (i32.const 8) (i32.const 0))
    (table.copy $tbl_a $tbl_b (i32.const 32) (i32.const 32) (i32.const 0))
  )

  ;; ----------------------------------------------------------------------------
  ;; Overlapping forward/backward ring-buffer shift + passive slice splice + fill
  ;; ----------------------------------------------------------------------------
  (func $ring_round (param $round i32) (param $hash i64) (result i64)
    (local $shift_fwd i32)
    (local $shift_bwd i32)
    (local $fill_off i32)
    (local $fill_len i32)
    (local $fill_val i32)
    (local $seg_off i32)
    (local $seg_len i32)
    (local $t_shift i32)
    (local $idx_a i32)
    (local $idx_b i32)
    (local $res_a i32)
    (local $res_b i32)
    (local $res_boot i32)

    ;; 1. Compute varied unaligned/aligned overlap distances:
    ;;    forward shift in [1..513], backward shift in [1..389]
    (local.set $shift_fwd (i32.add (i32.const 1) (i32.rem_u (i32.mul (i32.add (local.get $round) (i32.const 1)) (i32.const 37)) (i32.const 513))))
    (local.set $shift_bwd (i32.add (i32.const 1) (i32.rem_u (i32.mul (i32.add (local.get $round) (i32.const 3)) (i32.const 29)) (i32.const 389))))

    ;; Save leading bytes to high boundary scratch before forward overlapping shift
    (memory.copy (i32.const 61440) (i32.const 256) (local.get $shift_fwd))
    ;; OVERLAPPING FORWARD memory.copy: dst (256) < src (256 + shift_fwd) < dst + len
    (memory.copy
      (i32.const 256)
      (i32.add (i32.const 256) (local.get $shift_fwd))
      (i32.sub (i32.const 16384) (local.get $shift_fwd))
    )
    ;; Wrap saved leading bytes onto ring tail (true circular rotation!)
    (memory.copy
      (i32.sub (i32.const 16640) (local.get $shift_fwd))
      (i32.const 61440)
      (local.get $shift_fwd)
    )

    ;; Save trailing bytes of shadow ring before backward overlapping shift
    (memory.copy
      (i32.const 62464)
      (i32.sub (i32.const 33024) (local.get $shift_bwd))
      (local.get $shift_bwd)
    )
    ;; OVERLAPPING BACKWARD memory.copy: src (16640) < dst (16640 + shift_bwd) < src + len
    (memory.copy
      (i32.add (i32.const 16640) (local.get $shift_bwd))
      (i32.const 16640)
      (i32.sub (i32.const 16384) (local.get $shift_bwd))
    )
    ;; Wrap saved trailing bytes onto shadow ring head
    (memory.copy (i32.const 16640) (i32.const 62464) (local.get $shift_bwd))

    ;; Small-distance (1-byte, 3-byte, 7-byte) overlapping copies at high boundary reaching 65536
    (memory.copy (i32.const 64512) (i32.add (i32.const 256) (i32.shl (local.get $round) (i32.const 4))) (i32.const 1024))
    ;; Forward overlap by 1 byte up to 65535
    (memory.copy (i32.const 64512) (i32.const 64513) (i32.const 1023))
    ;; Backward overlap by 3 bytes right up to 65536 (64515 + 1021 == 65536)
    (memory.copy (i32.const 64515) (i32.const 64512) (i32.const 1021))
    ;; Self-copy (dst == src) edge case
    (memory.copy (i32.const 64512) (i32.const 64512) (i32.const 256))

    ;; 2. Unaligned / odd-length memory.fill on ring slices
    (local.set $fill_off (i32.rem_u (i32.mul (local.get $round) (i32.const 173)) (i32.const 15000)))
    (local.set $fill_len (i32.add (i32.const 17) (i32.and (i32.mul (local.get $round) (i32.const 19)) (i32.const 255))))
    (local.set $fill_val (i32.and (i32.add (i32.mul (local.get $round) (i32.const 53)) (i32.const 11)) (i32.const 255)))
    (memory.fill
      (i32.add (i32.const 256) (local.get $fill_off))
      (local.get $fill_val)
      (local.get $fill_len)
    )
    ;; Fill exact page tail (ending at 65536) with odd length
    (memory.fill (i32.const 65519) (i32.xor (local.get $fill_val) (i32.const 0xa5)) (i32.const 17))

    ;; 3. Partial-slice passive memory.init splices into both rings
    (local.set $seg_off (i32.and (i32.mul (local.get $round) (i32.const 7)) (i32.const 63)))
    (local.set $seg_len (i32.add (i32.const 13) (i32.and (i32.mul (local.get $round) (i32.const 5)) (i32.const 31))))
    (memory.init $seg_alpha
      (i32.add (i32.const 256) (i32.and (i32.mul (local.get $round) (i32.const 97)) (i32.const 15871)))
      (local.get $seg_off)
      (local.get $seg_len)
    )
    (memory.init $seg_beta
      (i32.add (i32.const 16640) (i32.and (i32.mul (local.get $round) (i32.const 131)) (i32.const 15871)))
      (local.get $seg_off)
      (local.get $seg_len)
    )
    (memory.init $seg_gamma
      (i32.const 64000)
      (i32.and (local.get $round) (i32.const 31))
      (i32.const 32)
    )

    ;; 4. Dual-table overlapping forward/backward table.copy, cross-table copy, and partial table.init
    (local.set $t_shift (i32.add (i32.const 1) (i32.and (local.get $round) (i32.const 7))))

    ;; Copy top slice of $tbl_a into $tbl_b[0..t_shift] as scratch
    (table.copy $tbl_b $tbl_a (i32.const 0) (i32.const 0) (local.get $t_shift))
    ;; OVERLAPPING FORWARD table.copy within $tbl_a (dst=0 < src=t_shift)
    (table.copy $tbl_a $tbl_a (i32.const 0) (local.get $t_shift) (i32.sub (i32.const 32) (local.get $t_shift)))
    ;; Restore tail of $tbl_a from $tbl_b scratch
    (table.copy $tbl_a $tbl_b (i32.sub (i32.const 32) (local.get $t_shift)) (i32.const 0) (local.get $t_shift))

    ;; OVERLAPPING BACKWARD table.copy within $tbl_b (src=0 < dst=t_shift)
    (table.copy $tbl_b $tbl_b (local.get $t_shift) (i32.const 0) (i32.sub (i32.const 32) (local.get $t_shift)))
    ;; Re-initialize front slice of $tbl_b from passive elem segment with non-zero src offset
    (table.init $tbl_b $elem_ops_a
      (i32.const 0)
      (i32.and (local.get $round) (i32.const 3))
      (i32.const 4)
    )
    ;; Cross-table slice swap between $tbl_a and $tbl_b
    (table.copy $tbl_a $tbl_b (i32.const 12) (i32.const 16) (i32.const 6))
    (table.copy $tbl_b $tbl_a (i32.const 20) (i32.const 4)  (i32.const 6))
    ;; Self-copy on $tbl_a
    (table.copy $tbl_a $tbl_a (i32.const 8) (i32.const 8) (i32.const 4))

    ;; 5. Dispatch through $tbl_a, $tbl_b, and $tbl_boot
    (local.set $idx_a (i32.and (i32.mul (local.get $round) (i32.const 5)) (i32.const 31)))
    (local.set $idx_b (i32.and (i32.add (i32.mul (local.get $round) (i32.const 7)) (i32.const 3)) (i32.const 31)))

    (local.set $res_a
      (call_indirect $tbl_a (type $ring_op)
        (i32.add (i32.const 256) (i32.shl (i32.and (local.get $round) (i32.const 15)) (i32.const 9)))
        (i32.const 2048)
        (i32.wrap_i64 (local.get $hash))
        (local.get $idx_a)
      )
    )
    (local.set $res_b
      (call_indirect $tbl_b (type $ring_op)
        (i32.add (i32.const 16640) (i32.shl (i32.and (local.get $round) (i32.const 15)) (i32.const 9)))
        (i32.const 2048)
        (i32.xor (local.get $res_a) (local.get $round))
        (local.get $idx_b)
      )
    )
    (local.set $res_boot
      (call_indirect $tbl_boot (type $ring_op)
        (i32.const 64512)
        (i32.const 1024)
        (i32.xor (local.get $res_a) (local.get $res_b))
        (i32.and (local.get $round) (i32.const 3))
      )
    )

    ;; Fold all three dispatch outputs into running 64-bit hash
    (local.set $hash (call $mix64 (local.get $hash) (i64.extend_i32_u (local.get $res_a))))
    (local.set $hash (call $mix64 (local.get $hash) (i64.extend_i32_u (local.get $res_b))))
    (call $mix64 (local.get $hash) (i64.extend_i32_u (local.get $res_boot)))
  )

  ;; ----------------------------------------------------------------------------
  ;; Exported benchmark entry point: 128 bulk-memory + dual-table ring rounds
  ;; ----------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $round i32)
    (local $ptr i32)
    (local $hash i64)

    (call $ensure_boot)
    (call $reset_state)

    (local.set $hash (i64.const 0xcbf29ce484222325))
    (local.set $round (i32.const 0))
    (loop $rounds
      (local.set $hash (call $ring_round (local.get $round) (local.get $hash)))
      (local.set $round (i32.add (local.get $round) (i32.const 1)))
      (br_if $rounds (i32.lt_u (local.get $round) (i32.const 128)))
    )

    ;; Hash primary ring + shadow ring (0x0100..0x8100 = 32768 bytes)
    (local.set $ptr (i32.const 256))
    (loop $hash_rings
      (local.set $hash (call $mix64 (local.get $hash) (i64.load (local.get $ptr))))
      (local.set $ptr (i32.add (local.get $ptr) (i32.const 8)))
      (br_if $hash_rings (i32.lt_u (local.get $ptr) (i32.const 33024)))
    )

    ;; Hash high-end boundary zone (0xF000..0x10000 = 4096 bytes)
    (local.set $ptr (i32.const 61440))
    (loop $hash_high
      (local.set $hash (call $mix64 (local.get $hash) (i64.load (local.get $ptr))))
      (local.set $ptr (i32.add (local.get $ptr) (i32.const 8)))
      (br_if $hash_high (i32.lt_u (local.get $ptr) (i32.const 65536)))
    )

    (local.get $hash)
  )
)
