(module
  ;; ==========================================================================
  ;; gc-array-data-elem-init (Wasm 3.0)
  ;;
  ;; Columnar sensor telemetry & multi-stage DSP pipeline exercising EVERY
  ;; WasmGC array opcode:
  ;;   array.new, array.new_default, array.new_fixed,
  ;;   array.new_data, array.new_elem,
  ;;   array.get, array.get_s, array.get_u, array.set, array.len,
  ;;   array.fill, array.copy (cross-array + overlapping forward/backward),
  ;;   array.init_data, array.init_elem
  ;; over packed i8/i16 arrays, unpacked i32/i64 arrays, typed funcref arrays,
  ;; and generic funcref arrays, backed by passive data/elem pools.
  ;; ==========================================================================

  (rec
    (type $i8_arr      (array (mut i8)))
    (type $i16_arr     (array (mut i16)))
    (type $i32_arr     (array (mut i32)))
    (type $i64_arr     (array (mut i64)))
    (type $stage_fn    (func (param i32 i32 i32) (result i32)))
    (type $stage_arr   (array (mut (ref null $stage_fn))))
    (type $funcref_arr (array (mut funcref)))
  )

  ;; Linear memory for bulk-memory digest staging (1 page = 65536 B)
  (memory $mem 1)

  ;; Funcref table for reference-types / table bulk ops
  (table $dispatch_tbl 16 funcref)
  (table $once_tbl 4 funcref)
  (global $once_inited (mut i32) (i32.const 0))
  (data $seg_once_data "\47\4c\4f\52\50\56\33\21\aa\55\cc\33\f0\0f\96\69")
  (elem $seg_once_elem func $st_rectify $st_quant4 $st_saturate $st_wavefold)

  ;; ==========================================================================
  ;; Passive Data Pools (never dropped -> 100% idempotent across calls)
  ;; ==========================================================================

  ;; 128 bytes: telemetry headers, S-box bytes, signed/unsigned 8-bit offsets
  (data $seg_header_bytes
    "\13\f7\29\e4\5b\8c\3d\a1\72\c6\0f\95\48\db\6e\b2"
    "\81\37\fc\4a\63\d9\1e\a8\54\eb\20\9c\75\cf\06\be"
    "\42\99\e1\18\7f\c3\35\ad\64\f2\0b\87\59\d0\2c\a6"
    "\b5\0e\73\ca\31\8f\e8\46\92\1d\6b\f4\28\a3\5e\d7"
    "\27\d4\68\9f\11\ec\53\b8\40\a5\7c\f1\09\82\3e\cb"
    "\94\51\e6\2b\7a\0d\c8\3f\61\ba\17\8e\45\fd\22\ac"
    "\5d\a9\04\7e\c2\39\f0\67\1b\84\de\43\97\2e\b1\6c"
    "\f8\34\8b\12\69\d5\4e\a0\25\71\e3\58\bc\0a\91\4f"
  )

  ;; 256 bytes = 128 little-endian i16 delta-PCM samples (signed & unsigned)
  (data $seg_pcm_deltas
    "\14\00\ec\ff\38\00\c0\ff\72\00\9a\ff\05\01\e0\fe"
    "\4c\00\b8\ff\91\00\64\ff\2a\01\d2\fe\f8\ff\10\00"
    "\60\00\a4\ff\18\01\dc\fe\3c\00\cc\ff\80\00\78\ff"
    "\e4\ff\22\00\55\00\ab\ff\0e\01\e6\fe\44\00\bc\ff"
    "\7c\00\88\ff\1f\01\d9\fe\f0\ff\16\00\68\00\94\ff"
    "\28\01\ce\fe\34\00\d0\ff\8c\00\70\ff\dc\ff\2c\00"
    "\5e\00\a0\ff\02\01\f4\fe\48\00\b0\ff\74\00\90\ff"
    "\12\01\e8\fe\ec\ff\1c\00\6c\00\98\ff\20\01\d4\fe"
    "\30\00\d4\ff\84\00\7c\ff\e8\ff\1e\00\5a\00\a8\ff"
    "\0a\01\ec\fe\40\00\c4\ff\78\00\8c\ff\1a\01\de\fe"
    "\f4\ff\12\00\64\00\9c\ff\24\01\d0\fe\38\00\c8\ff"
    "\88\00\74\ff\e0\ff\26\00\52\00\ae\ff\06\01\f0\fe"
    "\4e\00\b4\ff\70\00\92\ff\16\01\e4\fe\f2\ff\18\00"
    "\62\00\9e\ff\2c\01\ca\fe\36\00\ce\ff\8e\00\6e\ff"
    "\da\ff\2e\00\56\00\aa\ff\0c\01\ea\fe\42\00\be\ff"
    "\7a\00\8a\ff\1e\01\da\fe\ee\ff\1a\00\66\00\9a\ff"
  )

  ;; 256 bytes = 64 little-endian i32 CRC/mixing LUT words
  (data $seg_crc_lut
    "\9e\37\79\b9\85\eb\ca\6b\c2\b2\ae\35\27\d4\eb\2f"
    "\16\56\67\b1\94\d0\49\bb\bf\58\47\6d\7f\eb\35\2d"
    "\84\6c\a6\8b\ed\b8\83\20\1d\87\2b\41\45\d9\f3\b0"
    "\cc\9e\2d\51\1b\87\35\93\e6\54\6b\64\01\00\01\93"
    "\24\3f\6a\88\85\a3\08\d3\13\19\8a\2e\03\70\73\44"
    "\a4\09\38\22\29\9f\31\d0\08\2e\fa\98\ec\4e\6c\89"
    "\45\28\21\e6\38\d0\13\77\be\54\66\cf\34\e9\0c\6c"
    "\c0\ac\29\b7\c9\7c\50\dd\3f\84\d5\b5\b5\47\09\17"
    "\92\16\d5\d9\89\79\fb\1b\d1\31\0b\a6\98\df\b5\ac"
    "\2f\fd\72\db\d0\1a\df\b7\b8\e1\af\ed\6a\26\7e\96"
    "\ba\7c\90\45\f1\2c\7f\99\24\a1\99\47\b3\91\6c\f7"
    "\08\01\f2\e2\85\8e\fc\16\63\69\20\d8\71\57\4e\69"
    "\a4\58\fe\a3\f4\93\3d\7e\0d\95\74\8f\72\8e\b6\58"
    "\71\8b\cd\58\82\15\4a\ee\7b\54\a4\1d\c2\5a\59\b5"
    "\9c\30\d5\39\2a\f2\60\13\c5\d1\b0\23\28\60\85\f0"
    "\ca\41\79\18\b8\db\38\ef\8e\79\dc\b0\60\3a\18\0e"
  )

  ;; ==========================================================================
  ;; Passive Elem Pools for array.new_elem / array.init_elem / table.init
  ;; ==========================================================================

  (elem $elem_dsp_base (ref $stage_fn)
    (ref.func $st_gain)    (ref.func $st_bias)
    (ref.func $st_clamp)   (ref.func $st_diff)
    (ref.func $st_smooth)  (ref.func $st_fold)
    (ref.func $st_bitmix)  (ref.func $st_rectify)
  )

  (elem $elem_dsp_alt (ref $stage_fn)
    (ref.func $st_quant4)   (ref.func $st_saturate)
    (ref.func $st_wavefold) (ref.func $st_xor_key)
    (ref.func $st_rot_mix)  (ref.func $st_median3)
    (ref.func $st_dither)   (ref.func $st_compand)
  )

  (elem $elem_generic funcref
    (ref.func $st_gain)     (ref.func $st_quant4)
    (ref.func $st_clamp)    (ref.func $st_wavefold)
    (ref.func $st_smooth)   (ref.func $st_rot_mix)
    (ref.func $st_bitmix)   (ref.func $st_compand)
  )

  ;; ==========================================================================
  ;; 16 Real DSP / Signal-Processing Stage Kernels
  ;; (param $x i32: sample, $ctx i32: neighbor/key, $gain i32: scale/param)
  ;; ==========================================================================

  (func $st_gain (type $stage_fn) (param $x i32) (param $ctx i32) (param $p i32) (result i32)
    (i32.shr_s (i32.mul (local.get $x) (i32.add (i32.and (local.get $p) (i32.const 15)) (i32.const 5))) (i32.const 3))
  )

  (func $st_bias (type $stage_fn) (param $x i32) (param $ctx i32) (param $p i32) (result i32)
    (i32.add (local.get $x) (i32.sub (i32.and (local.get $ctx) (i32.const 255)) (i32.const 128)))
  )

  (func $st_clamp (type $stage_fn) (param $x i32) (param $ctx i32) (param $p i32) (result i32)
    (local $v i32)
    (local.set $v (i32.add (local.get $x) (i32.shr_s (local.get $ctx) (i32.const 4))))
    (if (result i32) (i32.gt_s (local.get $v) (i32.const 32767))
      (then (i32.const 32767))
      (else
        (if (result i32) (i32.lt_s (local.get $v) (i32.const -32768))
          (then (i32.const -32768))
          (else (local.get $v)))))
  )

  (func $st_diff (type $stage_fn) (param $x i32) (param $ctx i32) (param $p i32) (result i32)
    (i32.sub (local.get $x) (i32.shr_s (local.get $ctx) (i32.const 2)))
  )

  (func $st_smooth (type $stage_fn) (param $x i32) (param $ctx i32) (param $p i32) (result i32)
    (i32.shr_s (i32.add (i32.mul (local.get $x) (i32.const 3)) (local.get $ctx)) (i32.const 2))
  )

  (func $st_fold (type $stage_fn) (param $x i32) (param $ctx i32) (param $p i32) (result i32)
    (i32.xor (local.get $x) (i32.rotl (local.get $ctx) (i32.const 5)))
  )

  (func $st_bitmix (type $stage_fn) (param $x i32) (param $ctx i32) (param $p i32) (result i32)
    (local $v i32)
    (local.set $v (i32.xor (local.get $x) (i32.mul (local.get $p) (i32.const 0x9e3779b9))))
    (i32.xor (local.get $v) (i32.shr_u (local.get $v) (i32.const 11)))
  )

  (func $st_rectify (type $stage_fn) (param $x i32) (param $ctx i32) (param $p i32) (result i32)
    (local $abs i32)
    (local.set $abs
      (if (result i32) (i32.lt_s (local.get $x) (i32.const 0))
        (then (i32.sub (i32.const 0) (local.get $x)))
        (else (local.get $x))))
    (i32.sub (local.get $abs) (i32.and (local.get $p) (i32.const 63)))
  )

  (func $st_quant4 (type $stage_fn) (param $x i32) (param $ctx i32) (param $p i32) (result i32)
    (i32.add (i32.and (local.get $x) (i32.const -16)) (i32.and (local.get $ctx) (i32.const 15)))
  )

  (func $st_saturate (type $stage_fn) (param $x i32) (param $ctx i32) (param $p i32) (result i32)
    (local $v i32)
    (local.set $v (i32.sub (i32.shl (local.get $x) (i32.const 1)) (local.get $ctx)))
    (if (result i32) (i32.gt_s (local.get $v) (i32.const 16384))
      (then (i32.const 16384))
      (else
        (if (result i32) (i32.lt_s (local.get $v) (i32.const -16384))
          (then (i32.const -16384))
          (else (local.get $v)))))
  )

  (func $st_wavefold (type $stage_fn) (param $x i32) (param $ctx i32) (param $p i32) (result i32)
    (local $lim i32)
    (local.set $lim (i32.const 8192))
    (if (result i32) (i32.gt_s (local.get $x) (local.get $lim))
      (then (i32.sub (i32.shl (local.get $lim) (i32.const 1)) (local.get $x)))
      (else
        (if (result i32) (i32.lt_s (local.get $x) (i32.sub (i32.const 0) (local.get $lim)))
          (then (i32.sub (i32.const -16384) (local.get $x)))
          (else (i32.add (local.get $x) (i32.and (local.get $p) (i32.const 31)))))))
  )

  (func $st_xor_key (type $stage_fn) (param $x i32) (param $ctx i32) (param $p i32) (result i32)
    (i32.xor (local.get $x) (i32.add (local.get $ctx) (i32.mul (local.get $p) (i32.const 2654435761))))
  )

  (func $st_rot_mix (type $stage_fn) (param $x i32) (param $ctx i32) (param $p i32) (result i32)
    (i32.add (i32.rotl (local.get $x) (i32.and (local.get $p) (i32.const 7))) (local.get $ctx))
  )

  (func $st_median3 (type $stage_fn) (param $x i32) (param $ctx i32) (param $p i32) (result i32)
    ;; Median of (x, ctx, p)
    (local $a i32) (local $b i32) (local $c i32) (local $t i32)
    (local.set $a (local.get $x))
    (local.set $b (local.get $ctx))
    (local.set $c (local.get $p))
    (if (i32.gt_s (local.get $a) (local.get $b))
      (then (local.set $t (local.get $a)) (local.set $a (local.get $b)) (local.set $b (local.get $t))))
    (if (i32.gt_s (local.get $b) (local.get $c))
      (then (local.set $t (local.get $b)) (local.set $b (local.get $c)) (local.set $c (local.get $t))))
    (if (i32.gt_s (local.get $a) (local.get $b))
      (then (local.set $t (local.get $a)) (local.set $a (local.get $b)) (local.set $b (local.get $t))))
    (local.get $b)
  )

  (func $st_dither (type $stage_fn) (param $x i32) (param $ctx i32) (param $p i32) (result i32)
    (local $n i32)
    (local.set $n (i32.and (i32.mul (i32.xor (local.get $ctx) (local.get $p)) (i32.const 1103515245)) (i32.const 31)))
    (i32.add (local.get $x) (i32.sub (local.get $n) (i32.const 16)))
  )

  (func $st_compand (type $stage_fn) (param $x i32) (param $ctx i32) (param $p i32) (result i32)
    (i32.add
      (i32.shr_s (local.get $x) (i32.const 1))
      (i32.shr_s (i32.mul (local.get $x) (i32.const 3)) (i32.const 3)))
  )

  ;; ==========================================================================
  ;; 64-bit FNV-1a Fold Helper
  ;; ==========================================================================
  (func $fnv64 (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 0x100000001b3))
  )

  ;; ==========================================================================
  ;; Stage A: Packed i8 Frame Assembly & Signed/Unsigned Inspection
  ;; Exercises: array.new_data, array.new_default, array.new_fixed,
  ;;            array.copy, array.fill, array.init_data,
  ;;            array.get_u, array.get_s, array.set, array.len
  ;; ==========================================================================
  (func $process_header_bytes (param $frame i32) (result (ref $i8_arr) i32)
    (local $src_bytes (ref $i8_arr))
    (local $dst_bytes (ref $i8_arr))
    (local $mask_fix  (ref $i8_arr))
    (local $i i32)
    (local $n i32)
    (local $u i32)
    (local $s i32)
    (local $m i32)
    (local $meta_acc i32)
    (local $off i32)

    ;; 1. array.new_data: materialize 64 packed i8 bytes from passive pool
    (local.set $off (i32.and (i32.mul (local.get $frame) (i32.const 7)) (i32.const 63)))
    (local.set $src_bytes (array.new_data $i8_arr $seg_header_bytes (local.get $off) (i32.const 64)))

    ;; 2. array.new_default: 128 zeroed bytes
    (local.set $dst_bytes (array.new_default $i8_arr (i32.const 128)))

    ;; 3. array.new_fixed: 4-byte lane permutation/mask
    (local.set $mask_fix
      (array.new_fixed $i8_arr 4
        (i32.const 0x5a) (i32.const 0xa5) (i32.const 0x3c) (i32.const 0xc3)))

    ;; 4. array.copy: copy 64 bytes from src_bytes -> dst_bytes[0..64)
    (array.copy $i8_arr $i8_arr
      (local.get $dst_bytes) (i32.const 0)
      (local.get $src_bytes) (i32.const 0)
      (array.len (local.get $src_bytes)))

    ;; 5. array.fill: stamp guard band dst_bytes[64..80) with frame-dependent tag
    (array.fill $i8_arr
      (local.get $dst_bytes) (i32.const 64)
      (i32.add (i32.mul (local.get $frame) (i32.const 13)) (i32.const 0x21))
      (i32.const 16))

    ;; 6. array.init_data: stream 48 bytes from passive pool into dst_bytes[80..128)
    (array.init_data $i8_arr $seg_header_bytes
      (local.get $dst_bytes) (i32.const 80)
      (i32.and (i32.mul (local.get $frame) (i32.const 11)) (i32.const 63))
      (i32.const 48))

    ;; 7. Overlapping backward copy within dst_bytes: [16..48) -> [24..56)
    (array.copy $i8_arr $i8_arr
      (local.get $dst_bytes) (i32.const 24)
      (local.get $dst_bytes) (i32.const 16)
      (i32.const 32))

    ;; 8. Walk array with array.len, array.get_u, array.get_s, array.set
    (local.set $n (array.len (local.get $dst_bytes)))
    (local.set $meta_acc (i32.const 0x811c9dc5))
    (local.set $i (i32.const 0))
    (loop $walk_i8
      (local.set $u (array.get_u $i8_arr (local.get $dst_bytes) (local.get $i)))
      (local.set $s (array.get_s $i8_arr (local.get $dst_bytes) (local.get $i)))
      (local.set $m (array.get_u $i8_arr (local.get $mask_fix) (i32.and (local.get $i) (i32.const 3))))
      ;; Update byte in place with mixed unsigned/signed value
      (array.set $i8_arr (local.get $dst_bytes) (local.get $i)
        (i32.xor (i32.add (local.get $u) (local.get $frame)) (local.get $m)))
      ;; Accumulate both signed and unsigned readings
      (local.set $meta_acc
        (i32.mul
          (i32.xor (local.get $meta_acc) (i32.add (i32.shl (local.get $u) (i32.const 8)) (local.get $s)))
          (i32.const 16777619)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $walk_i8 (i32.lt_u (local.get $i) (local.get $n)))
    )

    (local.get $dst_bytes)
    (local.get $meta_acc)
  )

  ;; ==========================================================================
  ;; Stage B: Packed i16 Delta-PCM Ring Buffer & FIR Convolution
  ;; Exercises: array.new, array.new_data (i16 & i32), array.new_fixed (i32),
  ;;            array.init_data (i16 & i32), array.fill (i16),
  ;;            array.copy (i16 overlapping forward & backward),
  ;;            array.get_s/u (i16), array.get/set (i32)
  ;; ==========================================================================
  (func $decode_and_filter_pcm (param $frame i32) (param $hdr (ref $i8_arr)) (result (ref $i32_arr))
    (local $pcm_ring  (ref $i16_arr))
    (local $pcm_snap  (ref $i16_arr))
    (local $samples   (ref $i32_arr))
    (local $filtered  (ref $i32_arr))
    (local $fir_taps  (ref $i32_arr))
    (local $crc_lut   (ref $i32_arr))
    (local $i i32)
    (local $n i32)
    (local $acc i32)
    (local $ds i32)
    (local $du i32)
    (local $byte_off i32)
    (local $sum i32)
    (local $k i32)
    (local $idx i32)

    ;; 1. array.new: allocate 256-element packed i16 ring initialized to frame bias
    (local.set $pcm_ring
      (array.new $i16_arr
        (i32.sub (i32.mul (local.get $frame) (i32.const 19)) (i32.const 200))
        (i32.const 256)))

    ;; 2. array.new_data: 64 i16 samples (= 128 bytes) directly from passive segment
    (local.set $byte_off (i32.shl (i32.and (i32.mul (local.get $frame) (i32.const 5)) (i32.const 63)) (i32.const 1)))
    (local.set $pcm_snap (array.new_data $i16_arr $seg_pcm_deltas (local.get $byte_off) (i32.const 64)))

    ;; 3. array.init_data: populate two 64-element i16 chunks into pcm_ring
    (array.init_data $i16_arr $seg_pcm_deltas
      (local.get $pcm_ring) (i32.const 0)
      (i32.const 0) (i32.const 64))
    (array.init_data $i16_arr $seg_pcm_deltas
      (local.get $pcm_ring) (i32.const 64)
      (i32.const 128) (i32.const 64))

    ;; 4. Cross-array copy from pcm_snap -> pcm_ring[128..192)
    (array.copy $i16_arr $i16_arr
      (local.get $pcm_ring) (i32.const 128)
      (local.get $pcm_snap) (i32.const 0)
      (i32.const 64))

    ;; 5. Overlapping backward copy in pcm_ring: [16..160) -> [32..176)
    (array.copy $i16_arr $i16_arr
      (local.get $pcm_ring) (i32.const 32)
      (local.get $pcm_ring) (i32.const 16)
      (i32.const 144))

    ;; 6. Overlapping forward copy in pcm_ring: [40..200) -> [24..184)
    (array.copy $i16_arr $i16_arr
      (local.get $pcm_ring) (i32.const 24)
      (local.get $pcm_ring) (i32.const 40)
      (i32.const 160))

    ;; 7. array.fill: clear tail guard band [224..256)
    (array.fill $i16_arr (local.get $pcm_ring) (i32.const 224) (i32.const 17) (i32.const 32))

    ;; 8. Unpacked i32 LUT via array.new_data + partial refresh via array.init_data
    (local.set $crc_lut (array.new_data $i32_arr $seg_crc_lut (i32.const 0) (i32.const 64)))
    (array.init_data $i32_arr $seg_crc_lut
      (local.get $crc_lut) (i32.const 32)
      (i32.shl (i32.and (local.get $frame) (i32.const 31)) (i32.const 2))
      (i32.const 16))

    ;; 9. Decode signed i16 deltas & unsigned i16 tags into unpacked i32 samples
    (local.set $samples (array.new_default $i32_arr (i32.const 256)))
    (local.set $acc (i32.mul (local.get $frame) (i32.const 73)))
    (local.set $n (array.len (local.get $pcm_ring)))
    (local.set $i (i32.const 0))
    (loop $decode_loop
      (local.set $ds (array.get_s $i16_arr (local.get $pcm_ring) (local.get $i)))
      (local.set $du (array.get_u $i16_arr (local.get $pcm_ring) (local.get $i)))
      ;; Combine signed delta with header byte and LUT twist
      (local.set $acc
        (i32.add
          (i32.add (local.get $acc) (local.get $ds))
          (i32.and
            (i32.xor
              (local.get $du)
              (array.get $i32_arr (local.get $crc_lut) (i32.and (local.get $i) (i32.const 63))))
            (i32.const 63))))
      ;; Soft clamp accumulator to prevent unbounded drift
      (if (i32.gt_s (local.get $acc) (i32.const 24000))
        (then (local.set $acc (i32.sub (local.get $acc) (i32.const 16384)))))
      (if (i32.lt_s (local.get $acc) (i32.const -24000))
        (then (local.set $acc (i32.add (local.get $acc) (i32.const 16384)))))
      ;; Modulate with packed header i8
      (array.set $i32_arr (local.get $samples) (local.get $i)
        (i32.add
          (local.get $acc)
          (array.get_s $i8_arr (local.get $hdr) (i32.and (local.get $i) (i32.const 127)))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $decode_loop (i32.lt_u (local.get $i) (local.get $n)))
    )

    ;; 10. Fixed 5-tap FIR filter kernel via array.new_fixed
    (local.set $fir_taps
      (array.new_fixed $i32_arr 5
        (i32.const 1) (i32.const 4) (i32.const 6) (i32.const 4) (i32.const 1)))
    (local.set $filtered (array.new_default $i32_arr (i32.const 256)))

    (local.set $i (i32.const 0))
    (loop $fir_loop
      (local.set $sum (i32.const 0))
      (local.set $k (i32.const 0))
      (loop $tap_loop
        (local.set $idx (i32.and (i32.sub (i32.add (local.get $i) (local.get $k)) (i32.const 2)) (i32.const 255)))
        (local.set $sum
          (i32.add (local.get $sum)
            (i32.mul
              (array.get $i32_arr (local.get $samples) (local.get $idx))
              (array.get $i32_arr (local.get $fir_taps) (local.get $k)))))
        (local.set $k (i32.add (local.get $k) (i32.const 1)))
        (br_if $tap_loop (i32.lt_u (local.get $k) (array.len (local.get $fir_taps))))
      )
      (array.set $i32_arr (local.get $filtered) (local.get $i) (i32.shr_s (local.get $sum) (i32.const 4)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $fir_loop (i32.lt_u (local.get $i) (array.len (local.get $filtered))))
    )

    (local.get $filtered)
  )

  ;; ==========================================================================
  ;; Stage C: Dynamic GC Reference-Array Dispatch Pipeline
  ;; Exercises: array.new_elem, array.init_elem, array.copy (ref arrays),
  ;;            array.fill (ref arrays), ref.cast, call_ref, table.init/copy,
  ;;            array.new (i64), array.copy (i64), memory.copy/fill
  ;; ==========================================================================
  (func $run_stage_pipeline
    (param $frame i32)
    (param $samples (ref $i32_arr))
    (param $hdr (ref $i8_arr))
    (param $seed_acc i64)
    (result i64)
    (local $pipe      (ref $stage_arr))
    (local $alt_pipe  (ref $stage_arr))
    (local $gen_arr   (ref $funcref_arr))
    (local $gen_copy  (ref $funcref_arr))
    (local $accum64   (ref $i64_arr))
    (local $i i32)
    (local $s i32)
    (local $n i32)
    (local $x i32)
    (local $prev i32)
    (local $p i32)
    (local $fn_ref (ref null $stage_fn))
    (local $raw_fn funcref)
    (local $h i64)
    (local $slot i32)

    ;; 1. array.new_elem: build 8-stage typed funcref pipeline from passive elem pool
    (local.set $pipe (array.new_elem $stage_arr $elem_dsp_base (i32.const 0) (i32.const 8)))

    ;; 2. array.new_default + array.fill + array.init_elem on alternate pipeline
    (local.set $alt_pipe (array.new_default $stage_arr (i32.const 8)))
    (array.fill $stage_arr (local.get $alt_pipe) (i32.const 0) (ref.null $stage_fn) (i32.const 8))
    (array.init_elem $stage_arr $elem_dsp_alt
      (local.get $alt_pipe) (i32.const 0)
      (i32.and (local.get $frame) (i32.const 3))
      (i32.const 4))
    (array.init_elem $stage_arr $elem_dsp_base
      (local.get $alt_pipe) (i32.const 4)
      (i32.and (i32.add (local.get $frame) (i32.const 2)) (i32.const 3))
      (i32.const 4))

    ;; 3. Splice 4 stages from alt_pipe into pipe at frame-selected offset via array.copy
    (local.set $slot (i32.and (local.get $frame) (i32.const 3)))
    (array.copy $stage_arr $stage_arr
      (local.get $pipe) (local.get $slot)
      (local.get $alt_pipe) (i32.const 0)
      (i32.const 4))

    ;; 4. Generic funcref array: array.new_elem + array.init_elem + array.copy + array.fill
    (local.set $gen_arr (array.new_elem $funcref_arr $elem_generic (i32.const 0) (i32.const 8)))
    (local.set $gen_copy (array.new_default $funcref_arr (i32.const 8)))
    (array.fill $funcref_arr (local.get $gen_copy) (i32.const 0) (ref.null func) (i32.const 8))
    (array.copy $funcref_arr $funcref_arr
      (local.get $gen_copy) (i32.const 0)
      (local.get $gen_arr) (i32.const 2)
      (i32.const 4))
    (array.init_elem $funcref_arr $elem_generic
      (local.get $gen_copy) (i32.const 4)
      (i32.and (local.get $frame) (i32.const 3))
      (i32.const 4))

    ;; 5. Exercise reference-types bulk table.init + table.copy on $dispatch_tbl
    (table.init $dispatch_tbl $elem_generic (i32.const 0) (i32.const 0) (i32.const 8))
    (table.copy $dispatch_tbl $dispatch_tbl (i32.const 8) (i32.const 0) (i32.const 8))

    ;; 6. Allocate 64-bit accumulation array via array.new $i64_arr
    (local.set $accum64 (array.new $i64_arr (local.get $seed_acc) (i32.const 64)))

    ;; 7. Run all 256 samples through the 8-stage GC pipeline + generic funcref post-stage
    (local.set $n (array.len (local.get $samples)))
    (local.set $prev (i32.mul (local.get $frame) (i32.const 31)))
    (local.set $i (i32.const 0))
    (loop $sample_loop
      (local.set $x (array.get $i32_arr (local.get $samples) (local.get $i)))
      (local.set $p (array.get_u $i8_arr (local.get $hdr) (i32.and (local.get $i) (i32.const 127))))

      ;; Execute active typed stages from $pipe
      (local.set $s (i32.const 0))
      (loop $stage_loop
        (local.set $fn_ref (array.get $stage_arr (local.get $pipe) (local.get $s)))
        (if (i32.eqz (ref.is_null (local.get $fn_ref)))
          (then
            (local.set $x
              (call_ref $stage_fn
                (local.get $x)
                (local.get $prev)
                (i32.add (local.get $p) (local.get $s))
                (ref.as_non_null (local.get $fn_ref))))))
        (local.set $s (i32.add (local.get $s) (i32.const 1)))
        (br_if $stage_loop (i32.lt_u (local.get $s) (array.len (local.get $pipe))))
      )

      ;; Post-stage via generic funcref array with ref.cast to (ref $stage_fn)
      (local.set $raw_fn (array.get $funcref_arr (local.get $gen_copy) (i32.and (local.get $i) (i32.const 7))))
      (local.set $x
        (call_ref $stage_fn
          (local.get $x)
          (local.get $prev)
          (local.get $frame)
          (ref.cast (ref $stage_fn) (local.get $raw_fn))))

      ;; Also invoke table-copied dispatch slot via call_indirect on every 4th sample
      (if (i32.eqz (i32.and (local.get $i) (i32.const 3)))
        (then
          (local.set $x
            (call_indirect $dispatch_tbl (type $stage_fn)
              (local.get $x)
              (local.get $prev)
              (local.get $p)
              (i32.add (i32.const 8) (i32.and (i32.shr_u (local.get $i) (i32.const 2)) (i32.const 7)))))))

      (array.set $i32_arr (local.get $samples) (local.get $i) (local.get $x))
      (local.set $prev (local.get $x))

      ;; Fold into $accum64 bucket
      (local.set $slot (i32.and (local.get $i) (i32.const 63)))
      (array.set $i64_arr (local.get $accum64) (local.get $slot)
        (call $fnv64
          (array.get $i64_arr (local.get $accum64) (local.get $slot))
          (i64.extend_i32_u (local.get $x))))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $sample_loop (i32.lt_u (local.get $i) (local.get $n)))
    )

    ;; 8. Overlapping array.copy on i64 array & mirror into linear memory
    (array.copy $i64_arr $i64_arr
      (local.get $accum64) (i32.const 8)
      (local.get $accum64) (i32.const 0)
      (i32.const 48))

    (local.set $h (local.get $seed_acc))
    (local.set $i (i32.const 0))
    (loop $reduce_acc
      (local.set $h (call $fnv64 (local.get $h) (array.get $i64_arr (local.get $accum64) (local.get $i))))
      (i64.store (i32.shl (local.get $i) (i32.const 3)) (local.get $h))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $reduce_acc (i32.lt_u (local.get $i) (array.len (local.get $accum64))))
    )

    ;; Bulk-memory copy of staged frame digest into upper mirror band
    (memory.copy (i32.const 1024) (i32.const 0) (i32.const 512))
    (local.set $h (call $fnv64 (local.get $h) (i64.rotl (i64.load (i32.const 1024)) (i64.const 17))))
    (local.set $h (call $fnv64 (local.get $h) (i64.rotl (i64.load (i32.const 1280)) (i64.const 29))))
    (call $fnv64 (local.get $h) (i64.add (i64.load (i32.const 1520)) (i64.const 0x9e3779b97f4a7c15)))
  )

  ;; ==========================================================================
  ;; Exported Pure & Idempotent Entrypoint
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $frame i32)
    (local $hdr (ref $i8_arr))
    (local $meta_acc i32)
    (local $filtered (ref $i32_arr))
    (local $checksum i64)

    ;; One-time passive segment bootstrap + drop (idempotent across calls)
    (if (i32.eqz (global.get $once_inited))
      (then
        (memory.init $seg_once_data (i32.const 4096) (i32.const 0) (i32.const 16))
        (data.drop $seg_once_data)
        (table.init $once_tbl $seg_once_elem (i32.const 0) (i32.const 0) (i32.const 4))
        (elem.drop $seg_once_elem)
        (global.set $once_inited (i32.const 1))
      )
    )

    ;; Clear linear memory & reset table slots for 100% idempotency
    (memory.fill (i32.const 0) (i32.const 0) (i32.const 2048))
    (table.fill $dispatch_tbl (i32.const 0) (ref.null func) (i32.const 16))

    (local.set $checksum (call $fnv64 (i64.const 0xcbf29ce484222325) (i64.load (i32.const 4096))))
    (local.set $frame (i32.const 0))
    (loop $frame_loop
      ;; Stage A: packed i8 header/metadata assembly
      (call $process_header_bytes (local.get $frame))
      (local.set $meta_acc)
      (local.set $hdr)

      ;; Stage B: packed i16 delta-PCM decoding + FIR filtering
      (local.set $filtered (call $decode_and_filter_pcm (local.get $frame) (local.get $hdr)))

      ;; Stage C: dynamic GC funcref pipeline execution + reduction
      (local.set $checksum
        (call $run_stage_pipeline
          (local.get $frame)
          (local.get $filtered)
          (local.get $hdr)
          (call $fnv64 (local.get $checksum) (i64.extend_i32_u (local.get $meta_acc)))))

      (local.set $frame (i32.add (local.get $frame) (i32.const 1)))
      (br_if $frame_loop (i32.lt_u (local.get $frame) (i32.const 32)))
    )

    (local.get $checksum)
  )
)
