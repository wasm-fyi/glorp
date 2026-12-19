(module
  (import "env" "memory" (memory $mem0 1))
  ;; Wasm 3.0 Memory64 vinyl track & restored master arena (16 pages = 1 MiB)
  ;; Layout:
  ;;   0x00000 .. 0x20000 : degraded vinyl track (32768 * f32 = 131072 bytes)
  ;;   0x20000 .. 0x40000 : restored output track (32768 * f32 = 131072 bytes)
  ;;   0x40000 .. 0x60000 : overlap-add Hann weight sum (32768 * f32 = 131072 bytes)
  ;;   0x60000 .. 0x80000 : clean reference track (32768 * f32 = 131072 bytes)
  (memory $vinyl_mem i64 16)

  (global $OFF_DEGRADED i64 (i64.const 0))
  (global $OFF_RESTORED i64 (i64.const 131072))
  (global $OFF_WEIGHT   i64 (i64.const 262144))
  (global $OFF_CLEAN    i64 (i64.const 393216))

  (func (export "m64_reset")
    (memory.fill $vinyl_mem (i64.const 0) (i32.const 0) (i64.const 524288))
  )

  ;; Upload `count` float32 samples from mem0[src32] into vinyl_mem[slot_base + idx*4]
  (func (export "m64_upload_f32") (param $slot i32) (param $idx i32) (param $src32 i32) (param $count i32)
    (local $base i64)
    (local $i i32)
    (local $v f32)
    (local.set $base
      (if (result i64) (i32.eq (local.get $slot) (i32.const 0))
        (then (global.get $OFF_DEGRADED))
        (else
          (if (result i64) (i32.eq (local.get $slot) (i32.const 1))
            (then (global.get $OFF_RESTORED))
            (else (global.get $OFF_CLEAN))
          )
        )
      )
    )
    (local.set $base (i64.add (local.get $base) (i64.shl (i64.extend_i32_u (local.get $idx)) (i64.const 2))))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $count)))
        (local.set $v (f32.load $mem0 (i32.add (local.get $src32) (i32.shl (local.get $i) (i32.const 2)))))
        (f32.store $vinyl_mem
          (i64.add (local.get $base) (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 2)))
          (local.get $v))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Download `count` float32 samples from vinyl_mem[slot_base + idx*4] into mem0[dst32]
  (func (export "m64_download_f32") (param $slot i32) (param $idx i32) (param $dst32 i32) (param $count i32)
    (local $base i64)
    (local $i i32)
    (local $v f32)
    (local.set $base
      (if (result i64) (i32.eq (local.get $slot) (i32.const 0))
        (then (global.get $OFF_DEGRADED))
        (else
          (if (result i64) (i32.eq (local.get $slot) (i32.const 1))
            (then (global.get $OFF_RESTORED))
            (else (global.get $OFF_CLEAN))
          )
        )
      )
    )
    (local.set $base (i64.add (local.get $base) (i64.shl (i64.extend_i32_u (local.get $idx)) (i64.const 2))))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $count)))
        (local.set $v
          (f32.load $vinyl_mem
            (i64.add (local.get $base) (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 2)))))
        (f32.store $mem0
          (i32.add (local.get $dst32) (i32.shl (local.get $i) (i32.const 2)))
          (local.get $v))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Overlap-add Hann-windowed restored frame from mem0[frame32] with weights mem0[win32] into vinyl_mem
  (func (export "m64_ola_commit") (param $idx i32) (param $frame32 i32) (param $win32 i32) (param $count i32)
    (local $i i32)
    (local $off64 i64)
    (local $w f32)
    (local $s f32)
    (local $cur_s f32)
    (local $cur_w f32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $count)))
        (local.set $s (f32.load $mem0 (i32.add (local.get $frame32) (i32.shl (local.get $i) (i32.const 2)))))
        (local.set $w (f32.load $mem0 (i32.add (local.get $win32) (i32.shl (local.get $i) (i32.const 2)))))
        (local.set $off64 (i64.shl (i64.extend_i32_u (i32.add (local.get $idx) (local.get $i))) (i64.const 2)))
        (local.set $cur_s (f32.load $vinyl_mem (i64.add (global.get $OFF_RESTORED) (local.get $off64))))
        (local.set $cur_w (f32.load $vinyl_mem (i64.add (global.get $OFF_WEIGHT) (local.get $off64))))
        (f32.store $vinyl_mem
          (i64.add (global.get $OFF_RESTORED) (local.get $off64))
          (f32.add (local.get $cur_s) (f32.mul (local.get $s) (local.get $w))))
        (f32.store $vinyl_mem
          (i64.add (global.get $OFF_WEIGHT) (local.get $off64))
          (f32.add (local.get $cur_w) (local.get $w)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Normalize restored track by OLA weights directly inside memory64 and copy to mem0[dst32]
  (func (export "m64_finalize_track") (param $dst32 i32) (param $count i32)
    (local $i i32)
    (local $off64 i64)
    (local $s f32)
    (local $w f32)
    (local $out f32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $count)))
        (local.set $off64 (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 2)))
        (local.set $s (f32.load $vinyl_mem (i64.add (global.get $OFF_RESTORED) (local.get $off64))))
        (local.set $w (f32.load $vinyl_mem (i64.add (global.get $OFF_WEIGHT) (local.get $off64))))
        (local.set $out
          (if (result f32) (f32.gt (local.get $w) (f32.const 1e-6))
            (then (f32.div (local.get $s) (local.get $w)))
            (else (f32.load $vinyl_mem (i64.add (global.get $OFF_DEGRADED) (local.get $off64))))
          )
        )
        (f32.store $vinyl_mem (i64.add (global.get $OFF_RESTORED) (local.get $off64)) (local.get $out))
        (f32.store $mem0 (i32.add (local.get $dst32) (i32.shl (local.get $i) (i32.const 2))) (local.get $out))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Quantized 64-bit FNV-1a checksum over restored track inside memory64
  (func (export "m64_checksum_track") (param $count i32) (result i64)
    (local $i i32)
    (local $h i64)
    (local $q i64)
    (local $v f32)
    (local.set $h (i64.const 14695981039346656037))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $count)))
        (local.set $v
          (f32.load $vinyl_mem
            (i64.add (global.get $OFF_RESTORED) (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 2)))))
        ;; Quantize to 1e-4 units so cross-engine FMA rounding stays bit-exact
        (local.set $q (i64.trunc_sat_f32_s (f32.mul (local.get $v) (f32.const 10000.0))))
        (local.set $h (i64.mul (i64.xor (local.get $h) (local.get $q)) (i64.const 1099511628211)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )
)
