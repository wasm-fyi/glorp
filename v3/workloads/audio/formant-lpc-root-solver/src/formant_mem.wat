(module
  (import "env" "memory" (memory $mem0 1))
  ;; Private Wasm 3.0 multi-memory bank holding formant tracks and reference vowel centroids
  ;; Layout:
  ;;   0x0000 .. 0x03FF : F1..F4 tracks (64 frames * 4 * f32 = 1024 bytes)
  ;;   0x0400 .. 0x07FF : B1..B4 tracks (64 frames * 4 * f32 = 1024 bytes)
  ;;   0x0800 .. 0x084F : 5 reference vowel centroids (F1, F2, F3) in Hz (15 * f32 = 60 bytes)
  ;;   0x0900 .. 0x09FF : predicted vowel class per frame (64 * i32 = 256 bytes)
  (memory $fmt_mem 1)

  ;; Extended-const offsets
  (global $FREQ_OFF   i32 (i32.const 0))
  (global $BW_OFF     i32 (i32.add (i32.mul (i32.const 1024) (i32.const 1)) (i32.const 0)))
  (global $VOWEL_OFF  i32 (i32.add (i32.mul (i32.const 1024) (i32.const 2)) (i32.const 0)))
  (global $CLASS_OFF  i32 (i32.add (i32.mul (i32.const 1024) (i32.const 2)) (i32.const 256)))

  ;; 5 reference vowel centroids (F1, F2, F3) in IEEE-754 f32 little-endian:
  ;;   0 /a/: (730, 1090, 2440) -> 0x44368000, 0x44884000, 0x45188000
  ;;   1 /i/: (270, 2290, 3010) -> 0x43870000, 0x450f2000, 0x453c2000
  ;;   2 /u/: (300,  870, 2240) -> 0x43960000, 0x44598000, 0x450c0000
  ;;   3 /e/: (530, 1840, 2480) -> 0x44048000, 0x44e60000, 0x451b0000
  ;;   4 /o/: (570,  840, 2410) -> 0x440e8000, 0x44520000, 0x4516a000
  (data (memory $fmt_mem) (offset (i32.add (i32.mul (i32.const 1024) (i32.const 2)) (i32.const 0)))
    "\00\80\36\44\00\40\88\44\00\80\18\45"
    "\00\00\87\43\00\20\0f\45\00\20\3c\45"
    "\00\00\96\43\00\80\59\44\00\00\0c\45"
    "\00\80\04\44\00\00\e6\44\00\00\1b\45"
    "\00\80\0e\44\00\00\52\44\00\a0\16\45")

  (func (export "fmt_mem_reset")
    (memory.fill $fmt_mem (i32.const 0) (i32.const 0) (i32.const 2048))
    (memory.fill $fmt_mem (global.get $CLASS_OFF) (i32.const 0) (i32.const 256))
  )

  (func (export "fmt_mem_store_frame") (param $frame_idx i32) (param $f_src i32) (param $b_src i32)
    (local $off i32)
    (local.set $off (i32.shl (local.get $frame_idx) (i32.const 4)))
    (memory.copy $fmt_mem $mem0 (i32.add (global.get $FREQ_OFF) (local.get $off)) (local.get $f_src) (i32.const 16))
    (memory.copy $fmt_mem $mem0 (i32.add (global.get $BW_OFF)   (local.get $off)) (local.get $b_src) (i32.const 16))
  )

  (func (export "fmt_mem_classify_vowel") (param $frame_idx i32) (result i32)
    (local $foff i32)
    (local $f1 f32)
    (local $f2 f32)
    (local $f3 f32)
    (local $v i32)
    (local $voff i32)
    (local $d1 f32)
    (local $d2 f32)
    (local $d3 f32)
    (local $dist f32)
    (local $best_dist f32)
    (local $best_v i32)

    (local.set $foff (i32.add (global.get $FREQ_OFF) (i32.shl (local.get $frame_idx) (i32.const 4))))
    (local.set $f1 (f32.load $fmt_mem (local.get $foff)))
    (local.set $f2 (f32.load $fmt_mem (i32.add (local.get $foff) (i32.const 4))))
    (local.set $f3 (f32.load $fmt_mem (i32.add (local.get $foff) (i32.const 8))))

    (local.set $best_dist (f32.const 1e30))
    (local.set $best_v (i32.const 0))
    (local.set $v (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $v) (i32.const 5)))
        (local.set $voff (i32.add (global.get $VOWEL_OFF) (i32.mul (local.get $v) (i32.const 12))))
        (local.set $d1 (f32.sub (local.get $f1) (f32.load $fmt_mem (local.get $voff))))
        (local.set $d2 (f32.sub (local.get $f2) (f32.load $fmt_mem (i32.add (local.get $voff) (i32.const 4)))))
        (local.set $d3 (f32.sub (local.get $f3) (f32.load $fmt_mem (i32.add (local.get $voff) (i32.const 8)))))
        ;; Weighted Euclidean distance emphasizing F1 & F2
        (local.set $dist
          (f32.add
            (f32.mul (f32.mul (local.get $d1) (local.get $d1)) (f32.const 2.0))
            (f32.add
              (f32.mul (local.get $d2) (local.get $d2))
              (f32.mul (f32.mul (local.get $d3) (local.get $d3)) (f32.const 0.25)))))
        (if (f32.lt (local.get $dist) (local.get $best_dist))
          (then
            (local.set $best_dist (local.get $dist))
            (local.set $best_v (local.get $v))
          )
        )
        (local.set $v (i32.add (local.get $v) (i32.const 1)))
        (br $lp)
      )
    )
    (i32.store $fmt_mem
      (i32.add (global.get $CLASS_OFF) (i32.shl (local.get $frame_idx) (i32.const 2)))
      (local.get $best_v))
    (local.get $best_v)
  )

  (func (export "fmt_mem_digest") (param $num_frames i32) (result i64)
    (local $i i32)
    (local $h i64)
    (local $foff i32)
    (local $v i32)
    (local $f1 i64)
    (local $f2 i64)
    (local.set $h (i64.const 14695981039346656037))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $i) (local.get $num_frames)))
        (local.set $foff (i32.add (global.get $FREQ_OFF) (i32.shl (local.get $i) (i32.const 4))))
        (local.set $f1 (i64.trunc_sat_f32_s (f32.load $fmt_mem (local.get $foff))))
        (local.set $f2 (i64.trunc_sat_f32_s (f32.load $fmt_mem (i32.add (local.get $foff) (i32.const 4)))))
        (local.set $v  (i32.load $fmt_mem (i32.add (global.get $CLASS_OFF) (i32.shl (local.get $i) (i32.const 2)))))
        (local.set $h (i64.mul (i64.xor (local.get $h) (local.get $f1)) (i64.const 1099511628211)))
        (local.set $h (i64.mul (i64.xor (local.get $h) (local.get $f2)) (i64.const 1099511628211)))
        (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (local.get $v))) (i64.const 1099511628211)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )
)
