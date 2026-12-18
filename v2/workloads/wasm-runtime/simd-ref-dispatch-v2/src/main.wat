(module
  ;; ============================================================================
  ;; Wasm 2.0 Packet-Processing & SIMD128 Reference-Dispatch Pipeline
  ;; Exercises:
  ;;   - Reference types: table.grow, table.fill, table.get, table.set,
  ;;     table.size, ref.func, ref.null, ref.is_null, typed select (funcref)
  ;;   - Bulk memory & tables: memory.init, data.drop, memory.copy, memory.fill,
  ;;     table.init, elem.drop, table.copy
  ;;   - Multi-value returns: (result i32 i32 i64), (result v128 i32)
  ;;   - Sign-extension: i32.extend8_s, i32.extend16_s,
  ;;     i64.extend8_s, i64.extend16_s, i64.extend32_s
  ;;   - Saturating float-to-int: all 8 i32/i64.trunc_sat_f32/f64_s/u
  ;;   - SIMD128: v128.load, v128.store, i8x16.swizzle, i8x16.shuffle,
  ;;     i16x8.q15mulr_sat_s, i8x16.popcnt, i32x4.dot_i16x8_s, etc.
  ;; Strictly pure & idempotent across repeated invocations on the same instance.
  ;; ============================================================================

  (type $handler_sig (func (param i32 i32) (result i32)))
  (type $parse_sig (func (param i32) (result i32 i32 i64)))
  (type $simd_blk_sig (func (param v128 v128 v128) (result v128 i32)))

  ;; Linear memory: 1 page (64 KiB)
  ;;   0x0000..0x0040 : Static ROM (populated once via memory.init + data.drop)
  ;;   0x0100..0x0140 : Per-call packet seed template (via memory.init every call)
  ;;   0x0200..0x1200 : Ingress ring (64 packets x 64 bytes)
  ;;   0x1200..0x2200 : Egress ring  (64 packets x 64 bytes)
  ;;   0x2200..0x2400 : Telemetry buffer
  (memory $mem 1)

  ;; Tables for dynamic funcref dispatch
  (table $handlers 4 funcref)
  (table $scratch 4 funcref)
  (table $boot_tbl 2 funcref)

  ;; Mutable global guarding one-time passive segment drops & table growth
  (global $inited (mut i32) (i32.const 0))

  ;; Passive data segment 0 ($boot_rom): 64 bytes — copied once to 0x0000 then dropped
  ;;   0x00..0x0F : 16-byte S-box LUT for i8x16.swizzle
  ;;   0x10..0x1F : 8x i16 Q15 weights for i16x8.q15mulr_sat_s
  ;;   0x20..0x2F : 8x i16 classifier weights for i32x4.dot_i16x8_s
  ;;   0x30..0x3F : 16-byte whitening IV
  (data $boot_rom
    "\0e\04\0d\01\02\0f\0b\08\03\0a\06\0c\05\09\00\07"
    "\00\40\cd\cc\33\33\99\d9\66\56\aa\ba\11\71\ee\8e"
    "\15\00\eb\ff\2a\00\d6\ff\0d\00\f3\ff\1f\00\e1\ff"
    "\5a\a5\3c\c3\96\69\f0\0f\1e\e1\78\87\b4\4b\d2\2d"
  )

  ;; Passive data segment 1 ($pkt_seed): 64 bytes — reused via memory.init on EVERY call
  (data $pkt_seed
    "\45\00\00\40\12\34\40\00\40\11\ab\cd\c0\a8\01\0a"
    "\de\ad\be\ef\ca\fe\ba\be\01\23\45\67\89\ab\cd\ef"
    "\10\20\30\40\50\60\70\80\90\a0\b0\c0\d0\e0\f0\ff"
    "\7f\80\01\fe\02\fd\03\fc\04\fb\05\fa\06\f9\07\f8"
  )

  ;; Passive element segment 0 ($boot_elems): initialized once into $boot_tbl then dropped
  (elem $boot_elems func $stage_sbox_sub $stage_dot_hash)

  ;; Passive element segment 1 ($core_handlers): re-initialized into $handlers every call
  (elem $core_handlers func $stage_sbox_sub $stage_q15_dsp $stage_dot_hash $stage_qos_meter)

  ;; Declare functions referenced by ref.func
  (elem declare func $stage_sbox_sub $stage_q15_dsp $stage_dot_hash $stage_qos_meter $stage_fallback)

  ;; ----------------------------------------------------------------------------
  ;; Helper: FNV-1a 32-bit mix
  ;; ----------------------------------------------------------------------------
  (func $fnv1a (param $h i32) (param $v i32) (result i32)
    (local.set $h (i32.mul (i32.xor (local.get $h) (i32.and (local.get $v) (i32.const 255))) (i32.const 16777619)))
    (local.set $h (i32.mul (i32.xor (local.get $h) (i32.and (i32.shr_u (local.get $v) (i32.const 8)) (i32.const 255))) (i32.const 16777619)))
    (local.set $h (i32.mul (i32.xor (local.get $h) (i32.and (i32.shr_u (local.get $v) (i32.const 16)) (i32.const 255))) (i32.const 16777619)))
    (i32.mul (i32.xor (local.get $h) (i32.and (i32.shr_u (local.get $v) (i32.const 24)) (i32.const 255))) (i32.const 16777619))
  )

  ;; ----------------------------------------------------------------------------
  ;; Multi-value helper: parse packet header fields with ALL 5 sign-extension ops
  ;; Returns (route_id: i32, flags: i32, signed_flow_sig: i64)
  ;; ----------------------------------------------------------------------------
  (func $parse_header (type $parse_sig) (param $ptr i32) (result i32 i32 i64)
    (local $b0 i32)
    (local $h16 i32)
    (local $w32 i32)
    (local $route i32)
    (local $flags i32)
    (local $sig64 i64)

    (local.set $b0 (i32.load8_u (local.get $ptr)))
    (local.set $h16 (i32.load16_u offset=2 (local.get $ptr)))
    (local.set $w32 (i32.load offset=4 (local.get $ptr)))

    ;; Sign-extend 8-bit QoS priority delta and 16-bit sequence delta (i32)
    (local.set $route (i32.and (i32.add (i32.extend8_s (local.get $b0)) (i32.extend16_s (local.get $h16))) (i32.const 7)))
    (local.set $flags (i32.and (i32.shr_u (local.get $w32) (i32.const 12)) (i32.const 255)))

    ;; Sign-extend 8-bit, 16-bit, and 32-bit fields into 64-bit flow signature
    (local.set $sig64
      (i64.add
        (i64.add
          (i64.extend8_s (i64.extend_i32_u (local.get $b0)))
          (i64.shl (i64.extend16_s (i64.extend_i32_u (local.get $h16))) (i64.const 8))
        )
        (i64.extend32_s (i64.extend_i32_u (local.get $w32)))
      )
    )

    (local.get $route)
    (local.get $flags)
    (local.get $sig64)
  )

  ;; ----------------------------------------------------------------------------
  ;; Multi-value SIMD128 block kernel:
  ;; Exercises i8x16.swizzle, i8x16.shuffle, i8x16.popcnt, v128.xor, v128.and
  ;; Returns (transformed_block: v128, byte_popcnt_sum: i32)
  ;; ----------------------------------------------------------------------------
  (func $simd_sbox_block (type $simd_blk_sig) (param $blk v128) (param $sbox v128) (param $iv v128) (result v128 i32)
    (local $lo_nib v128)
    (local $hi_nib v128)
    (local $sub_lo v128)
    (local $sub_hi v128)
    (local $mixed v128)
    (local $perm v128)
    (local $pc v128)
    (local $sum_v v128)

    ;; Split each byte into low/high nibbles and substitute via 16-entry S-box using i8x16.swizzle
    (local.set $lo_nib (v128.and (local.get $blk) (v128.const i8x16 15 15 15 15 15 15 15 15 15 15 15 15 15 15 15 15)))
    (local.set $hi_nib (i8x16.shr_u (local.get $blk) (i32.const 4)))
    (local.set $sub_lo (i8x16.swizzle (local.get $sbox) (local.get $lo_nib)))
    (local.set $sub_hi (i8x16.swizzle (local.get $sbox) (local.get $hi_nib)))

    ;; Recombine nibbles and XOR with IV
    (local.set $mixed
      (v128.xor
        (v128.or (local.get $sub_lo) (i8x16.shl (local.get $sub_hi) (i32.const 4)))
        (local.get $iv)
      )
    )

    ;; Permute lanes across $mixed and $blk using i8x16.shuffle
    (local.set $perm
      (i8x16.shuffle 3 18 1 16 7 22 5 20 11 26 9 24 15 30 13 28
        (local.get $mixed)
        (local.get $blk)
      )
    )

    ;; Compute per-byte bit-density via i8x16.popcnt and horizontally reduce
    (local.set $pc (i8x16.popcnt (local.get $perm)))
    (local.set $sum_v (i32x4.extadd_pairwise_i16x8_u (i16x8.extadd_pairwise_i8x16_u (local.get $pc))))

    (local.get $perm)
    (i32.add
      (i32.add (i32x4.extract_lane 0 (local.get $sum_v)) (i32x4.extract_lane 1 (local.get $sum_v)))
      (i32.add (i32x4.extract_lane 2 (local.get $sum_v)) (i32x4.extract_lane 3 (local.get $sum_v)))
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Stage 0: S-box + shuffle + popcnt payload cipher/mixer
  ;; ----------------------------------------------------------------------------
  (func $stage_sbox_sub (type $handler_sig) (param $pkt_ptr i32) (param $pkt_idx i32) (result i32)
    (local $sbox v128)
    (local $iv v128)
    (local $out v128)
    (local $pc_sum i32)
    (local $acc i32)

    (local.set $sbox (v128.load (i32.const 0)))
    (local.set $iv (v128.xor (v128.load (i32.const 48)) (i8x16.splat (local.get $pkt_idx))))

    ;; Transform payload blocks at offsets 16, 32, 48
    (call $simd_sbox_block (v128.load offset=16 (local.get $pkt_ptr)) (local.get $sbox) (local.get $iv))
    (local.set $pc_sum)
    (local.set $out)
    (v128.store offset=16 (local.get $pkt_ptr) (local.get $out))
    (local.set $acc (local.get $pc_sum))

    (call $simd_sbox_block (v128.load offset=32 (local.get $pkt_ptr)) (local.get $sbox) (local.get $out))
    (local.set $pc_sum)
    (local.set $out)
    (v128.store offset=32 (local.get $pkt_ptr) (local.get $out))
    (local.set $acc (i32.add (i32.shl (local.get $acc) (i32.const 7)) (local.get $pc_sum)))

    (call $simd_sbox_block (v128.load offset=48 (local.get $pkt_ptr)) (local.get $sbox) (local.get $out))
    (local.set $pc_sum)
    (local.set $out)
    (v128.store offset=48 (local.get $pkt_ptr) (local.get $out))
    (i32.add (i32.shl (local.get $acc) (i32.const 7)) (local.get $pc_sum))
  )

  ;; ----------------------------------------------------------------------------
  ;; Stage 1: Q15 fixed-point saturating DSP payload filter (i16x8.q15mulr_sat_s)
  ;; ----------------------------------------------------------------------------
  (func $stage_q15_dsp (type $handler_sig) (param $pkt_ptr i32) (param $pkt_idx i32) (result i32)
    (local $w v128)
    (local $v1 v128)
    (local $v2 v128)
    (local $q1 v128)
    (local $q2 v128)
    (local $comb v128)

    (local.set $w (v128.load (i32.const 16)))
    (local.set $v1 (v128.load offset=16 (local.get $pkt_ptr)))
    (local.set $v2 (v128.load offset=32 (local.get $pkt_ptr)))

    (local.set $q1 (i16x8.q15mulr_sat_s (local.get $v1) (local.get $w)))
    (local.set $q2 (i16x8.q15mulr_sat_s (local.get $v2) (i16x8.add (local.get $w) (i16x8.splat (i32.mul (local.get $pkt_idx) (i32.const 131))))))
    (local.set $comb (i16x8.add_sat_s (local.get $q1) (local.get $q2)))

    (v128.store offset=16 (local.get $pkt_ptr) (local.get $q1))
    (v128.store offset=32 (local.get $pkt_ptr) (local.get $comb))

    (i32.xor
      (i32.add (i32x4.extract_lane 0 (local.get $comb)) (i32x4.extract_lane 1 (local.get $comb)))
      (i32.add (i32x4.extract_lane 2 (local.get $comb)) (i32x4.extract_lane 3 (local.get $comb)))
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Stage 2: SIMD128 i32x4.dot_i16x8_s packet feature classifier
  ;; ----------------------------------------------------------------------------
  (func $stage_dot_hash (type $handler_sig) (param $pkt_ptr i32) (param $pkt_idx i32) (result i32)
    (local $cw v128)
    (local $b0 v128)
    (local $b1 v128)
    (local $d0 v128)
    (local $d1 v128)
    (local $sum v128)

    (local.set $cw (v128.load (i32.const 32)))
    (local.set $b0 (v128.load offset=16 (local.get $pkt_ptr)))
    (local.set $b1 (v128.load offset=48 (local.get $pkt_ptr)))

    (local.set $d0 (i32x4.dot_i16x8_s (i16x8.extend_low_i8x16_s (local.get $b0)) (local.get $cw)))
    (local.set $d1 (i32x4.dot_i16x8_s (i16x8.extend_high_i8x16_s (local.get $b0)) (local.get $cw)))
    (local.set $sum (i32x4.add (local.get $d0) (local.get $d1)))

    (local.set $d0 (i32x4.dot_i16x8_s (i16x8.extend_low_i8x16_s (local.get $b1)) (local.get $cw)))
    (local.set $d1 (i32x4.dot_i16x8_s (i16x8.extend_high_i8x16_s (local.get $b1)) (local.get $cw)))
    (local.set $sum (i32x4.add (local.get $sum) (i32x4.add (local.get $d0) (local.get $d1))))

    (v128.store offset=48 (local.get $pkt_ptr) (v128.xor (local.get $b1) (local.get $sum)))

    (i32.add
      (i32.add (i32x4.extract_lane 0 (local.get $sum)) (i32x4.extract_lane 1 (local.get $sum)))
      (i32.add
        (i32.add (i32x4.extract_lane 2 (local.get $sum)) (i32x4.extract_lane 3 (local.get $sum)))
        (local.get $pkt_idx)
      )
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Stage 3: QoS EWMA Congestion Meter exercising ALL 8 saturating trunc_sat ops
  ;; ----------------------------------------------------------------------------
  (func $stage_qos_meter (type $handler_sig) (param $pkt_ptr i32) (param $pkt_idx i32) (result i32)
    (local $raw i32)
    (local $f32_rate f32)
    (local $f32_neg f32)
    (local $f64_burst f64)
    (local $f64_spike f64)
    (local $a i32)
    (local $b i32)
    (local $c i32)
    (local $d i32)
    (local $e i64)
    (local $f i64)
    (local $g i64)
    (local $h i64)

    (local.set $raw (i32.load offset=8 (local.get $pkt_ptr)))

    ;; Scale signed/unsigned rates; periodically produce out-of-range values to exercise saturation
    (local.set $f32_rate (f32.mul (f32.convert_i32_s (local.get $raw)) (f32.const 4.25)))
    (local.set $f32_neg (f32.sub (f32.const -500.5) (f32.convert_i32_u (i32.mul (local.get $pkt_idx) (i32.const 100000000)))))
    (local.set $f64_burst (f64.mul (f64.convert_i32_u (local.get $raw)) (f64.const 1024.75)))
    (local.set $f64_spike (f64.mul (f64.convert_i32_s (i32.sub (local.get $pkt_idx) (i32.const 32))) (f64.const 1e19)))

    ;; All 8 Wasm 2.0 saturating float-to-int instructions:
    (local.set $a (i32.trunc_sat_f32_s (local.get $f32_rate)))
    (local.set $b (i32.trunc_sat_f32_u (local.get $f32_neg)))
    (local.set $c (i32.trunc_sat_f64_s (local.get $f64_burst)))
    (local.set $d (i32.trunc_sat_f64_u (local.get $f64_burst)))
    (local.set $e (i64.trunc_sat_f32_s (local.get $f32_rate)))
    (local.set $f (i64.trunc_sat_f32_u (local.get $f32_neg)))
    (local.set $g (i64.trunc_sat_f64_s (local.get $f64_spike)))
    (local.set $h (i64.trunc_sat_f64_u (local.get $f64_spike)))

    (i32.xor
      (i32.add (i32.xor (local.get $a) (local.get $b)) (i32.xor (local.get $c) (local.get $d)))
      (i32.wrap_i64
        (i64.xor
          (i64.add (local.get $e) (local.get $f))
          (i64.xor (local.get $g) (i64.rotr (local.get $h) (i64.const 17)))
        )
      )
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Fallback stage for null funcref slots (installed via ref.func + typed select)
  ;; ----------------------------------------------------------------------------
  (func $stage_fallback (type $handler_sig) (param $pkt_ptr i32) (param $pkt_idx i32) (result i32)
    (local $v v128)
    (local $pc v128)
    (local.set $v (v128.load offset=16 (local.get $pkt_ptr)))
    (local.set $v (i8x16.add (local.get $v) (i8x16.splat (i32.add (local.get $pkt_idx) (i32.const 17)))))
    (v128.store offset=16 (local.get $pkt_ptr) (local.get $v))
    (local.set $pc (i8x16.popcnt (local.get $v)))
    (i32.xor (i32x4.extract_lane 0 (local.get $pc)) (i32x4.extract_lane 3 (local.get $v)))
  )

  ;; ----------------------------------------------------------------------------
  ;; One-time static ROM & table capacity bootstrap (idempotent across calls)
  ;; ----------------------------------------------------------------------------
  (func $ensure_initialized
    (if (i32.eqz (global.get $inited))
      (then
        ;; Copy passive ROM segment once into 0x0000..0x0040, then drop passive segment
        (memory.init $boot_rom (i32.const 0) (i32.const 0) (i32.const 64))
        (data.drop $boot_rom)

        ;; Initialize one-time boot table from passive elem segment, then drop passive elem
        (table.init $boot_tbl $boot_elems (i32.const 0) (i32.const 0) (i32.const 2))
        (elem.drop $boot_elems)

        ;; Grow dispatch tables from 4 -> 8 entries via table.grow
        (drop (table.grow $handlers (ref.null func) (i32.const 4)))
        (drop (table.grow $scratch (ref.null func) (i32.const 4)))

        (global.set $inited (i32.const 1))
      )
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Rebuild per-call dispatch tables cleanly using table.fill, table.init,
  ;; table.copy, table.get, table.set, ref.func, ref.null, ref.is_null,
  ;; and typed select (result funcref)
  ;; ----------------------------------------------------------------------------
  (func $setup_dispatch_tables (result i32)
    (local $sz i32)
    (local $slot_fn funcref)
    (local $boot_fn funcref)
    (local $chosen funcref)

    (local.set $sz (table.size $handlers))

    ;; Reset both tables to null funcref
    (table.fill $handlers (i32.const 0) (ref.null func) (local.get $sz))
    (table.fill $scratch (i32.const 0) (ref.null func) (local.get $sz))

    ;; Populate slots 0..3 of $handlers from reusable passive elem segment $core_handlers
    (table.init $handlers $core_handlers (i32.const 0) (i32.const 0) (i32.const 4))

    ;; Install slot 4 explicitly with ref.func and slot 5 from $boot_tbl via table.get
    (table.set $handlers (i32.const 4) (ref.func $stage_fallback))
    (local.set $boot_fn (table.get $boot_tbl (i32.const 1)))
    (table.set $handlers (i32.const 5) (local.get $boot_fn))
    ;; Leave slots 6 and 7 as null in $handlers so $scratch resolution tests ref.is_null

    ;; Copy entire $handlers table into $scratch via table.copy
    (table.copy $scratch $handlers (i32.const 0) (i32.const 0) (local.get $sz))

    ;; Resolve null slot 6 in $scratch using ref.is_null + typed select (result funcref)
    (local.set $slot_fn (table.get $scratch (i32.const 6)))
    (local.set $chosen
      (select (result funcref)
        (ref.func $stage_q15_dsp)
        (local.get $slot_fn)
        (ref.is_null (local.get $slot_fn))
      )
    )
    (table.set $scratch (i32.const 6) (local.get $chosen))

    ;; Resolve null slot 7 using $boot_tbl[0] via typed select
    (local.set $slot_fn (table.get $scratch (i32.const 7)))
    (local.set $chosen
      (select (result funcref)
        (table.get $boot_tbl (i32.const 0))
        (local.get $slot_fn)
        (ref.is_null (local.get $slot_fn))
      )
    )
    (table.set $scratch (i32.const 7) (local.get $chosen))

    (local.get $sz)
  )

  ;; ----------------------------------------------------------------------------
  ;; Synthesize 64 deterministic 64-byte packets into ingress ring (0x0200..0x1200)
  ;; ----------------------------------------------------------------------------
  (func $synthesize_packets
    (local $i i32)
    (local $dst i32)
    (local $rng i32)
    (local $salt v128)

    ;; Clear ingress, egress, and telemetry buffers via memory.fill
    (memory.fill (i32.const 512) (i32.const 0) (i32.const 8704))

    ;; Load fresh packet seed template into 0x0100 via memory.init
    (memory.init $pkt_seed (i32.const 256) (i32.const 0) (i32.const 64))

    (local.set $rng (i32.const 0x2468ACE1))
    (local.set $i (i32.const 0))
    (loop $gen_loop
      ;; xorshift32
      (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 13))))
      (local.set $rng (i32.xor (local.get $rng) (i32.shr_u (local.get $rng) (i32.const 17))))
      (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 5))))

      (local.set $dst (i32.add (i32.const 512) (i32.shl (local.get $i) (i32.const 6))))
      ;; Copy 64-byte template to ingress packet slot
      (memory.copy (local.get $dst) (i32.const 256) (i32.const 64))

      ;; Mutate header and payload deterministically per packet
      (i32.store (local.get $dst) (i32.xor (i32.load (local.get $dst)) (local.get $rng)))
      (i32.store offset=4 (local.get $dst) (i32.add (i32.load offset=4 (local.get $dst)) (i32.mul (local.get $i) (i32.const 2654435761))))
      (i32.store offset=8 (local.get $dst) (i32.xor (i32.load offset=8 (local.get $dst)) (i32.rotl (local.get $rng) (i32.const 7))))

      (local.set $salt (i32x4.splat (local.get $rng)))
      (v128.store offset=16 (local.get $dst) (v128.xor (v128.load offset=16 (local.get $dst)) (local.get $salt)))
      (v128.store offset=32 (local.get $dst) (i8x16.add (v128.load offset=32 (local.get $dst)) (local.get $salt)))
      (v128.store offset=48 (local.get $dst) (v128.xor (v128.load offset=48 (local.get $dst)) (i32x4.splat (i32.mul (local.get $i) (i32.const 1664525)))))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $gen_loop (i32.lt_u (local.get $i) (i32.const 64)))
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Exported benchmark entry point: runs 8 passes over 64 packets through the
  ;; multi-stage SIMD128 + funcref dispatch pipeline and returns a u32 checksum.
  ;; ----------------------------------------------------------------------------
  (func (export "benchmark") (result i32)
    (local $tbl_sz i32)
    (local $pass i32)
    (local $i i32)
    (local $in_ptr i32)
    (local $out_ptr i32)
    (local $route i32)
    (local $flags i32)
    (local $flow64 i64)
    (local $slot i32)
    (local $res1 i32)
    (local $res2 i32)
    (local $hash i32)
    (local $j i32)

    ;; 1. Idempotent one-time init + fresh dispatch table setup
    (call $ensure_initialized)
    (local.set $tbl_sz (call $setup_dispatch_tables))

    ;; 2. Synthesize 64 deterministic packets into ingress ring
    (call $synthesize_packets)

    ;; 3. Bulk copy ingress ring -> egress ring (4096 bytes)
    (memory.copy (i32.const 4608) (i32.const 512) (i32.const 4096))

    (local.set $hash (call $fnv1a (i32.const 2166136261) (local.get $tbl_sz)))

    ;; 4. Execute 8 pipeline passes over all 64 packets
    (local.set $pass (i32.const 0))
    (loop $pass_loop
      (local.set $i (i32.const 0))
      (loop $pkt_loop
        (local.set $out_ptr (i32.add (i32.const 4608) (i32.shl (local.get $i) (i32.const 6))))

        ;; Parse header using multi-value return & sign-extension ops
        (call $parse_header (local.get $out_ptr))
        (local.set $flow64)
        (local.set $flags)
        (local.set $route)

        ;; Primary stage dispatch via $scratch table
        (local.set $slot (i32.rem_u (i32.add (local.get $route) (local.get $pass)) (local.get $tbl_sz)))
        (local.set $res1
          (call_indirect $scratch (type $handler_sig)
            (local.get $out_ptr)
            (i32.add (local.get $i) (i32.shl (local.get $pass) (i32.const 6)))
            (local.get $slot)
          )
        )

        ;; Secondary stage dispatch via $scratch table (different slot from flags)
        (local.set $slot (i32.rem_u (i32.xor (local.get $flags) (local.get $res1)) (local.get $tbl_sz)))
        (local.set $res2
          (call_indirect $scratch (type $handler_sig)
            (local.get $out_ptr)
            (local.get $i)
            (local.get $slot)
          )
        )

        ;; Record per-packet telemetry word
        (i32.store
          (i32.add (i32.const 8704) (i32.shl (local.get $i) (i32.const 2)))
          (i32.xor (local.get $res1) (local.get $res2))
        )

        ;; Fold stage results + 64-bit flow signature into checksum
        (local.set $hash (call $fnv1a (local.get $hash) (local.get $res1)))
        (local.set $hash (call $fnv1a (local.get $hash) (local.get $res2)))
        (local.set $hash (call $fnv1a (local.get $hash) (i32.wrap_i64 (i64.xor (local.get $flow64) (i64.shr_u (local.get $flow64) (i64.const 32))))))

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br_if $pkt_loop (i32.lt_u (local.get $i) (i32.const 64)))
      )

      (local.set $pass (i32.add (local.get $pass) (i32.const 1)))
      (br_if $pass_loop (i32.lt_u (local.get $pass) (i32.const 8)))
    )

    ;; 5. Final checksum fold over entire egress ring (4096 bytes) + telemetry (256 bytes)
    (local.set $j (i32.const 4608))
    (loop $hash_mem
      (local.set $hash (call $fnv1a (local.get $hash) (i32.load (local.get $j))))
      (local.set $j (i32.add (local.get $j) (i32.const 4)))
      (br_if $hash_mem (i32.lt_u (local.get $j) (i32.const 8960)))
    )

    (local.get $hash)
  )
)
