(module
  ;; Primary 64-bit linear memory exported by the Zig module
  (import "main" "memory" (memory $m0 i64 1))

  ;; Dedicated secondary memory64 slab (8 pages = 512 KiB) holding:
  ;;   [0x00000 .. 0x10000): 64x64 f32 multi-scattering directional albedo LUT E_ms(mu, alpha)
  ;;   [0x10000 .. 0x20000): 64x64 f32 single-scattering directional albedo LUT E_ss(mu, alpha)
  ;;   [0x20000 .. 0x30000): 8x64  f32 multi-bounce average albedo & bounce statistics
  (memory $lut_slab i64 8)

  (global $EMS_OFF i64 (i64.const 0x00000))
  (global $ESS_OFF i64 (i64.const 0x10000))
  (global $STAT_OFF i64 (i64.const 0x20000))

  (func (export "lut_mem_reset")
    (memory.fill $lut_slab (i64.const 0) (i32.const 0) (i64.const 0x30000))
  )

  ;; Upload E_ms and E_ss LUTs (each 4096 * f32 = 16384 bytes) from primary memory64 to $lut_slab
  (func (export "lut_mem_upload")
    (param $ems_src i64)
    (param $ess_src i64)
    (param $bytes i64)
    (memory.copy $lut_slab $m0 (global.get $EMS_OFF) (local.get $ems_src) (local.get $bytes))
    (memory.copy $lut_slab $m0 (global.get $ESS_OFF) (local.get $ess_src) (local.get $bytes))
  )

  ;; Store a single f32 statistic into $lut_slab
  (func (export "lut_mem_store_stat")
    (param $idx i64)
    (param $val f32)
    (f32.store $lut_slab
      (i64.add (global.get $STAT_OFF) (i64.shl (local.get $idx) (i64.const 2)))
      (local.get $val))
  )

  ;; Read E_ms value at (row, col) in 64x64 LUT from secondary memory64
  (func (export "lut_mem_read_ems")
    (param $row i64)
    (param $col i64)
    (result f32)
    (f32.load $lut_slab
      (i64.add
        (global.get $EMS_OFF)
        (i64.shl (i64.add (i64.mul (local.get $row) (i64.const 64)) (local.get $col)) (i64.const 2))))
  )

  ;; Tail-recursive 4-lane SIMD reduction across the 64x64 E_ms LUT using relaxed min/max clamping
  ;; Deterministic across V8 & Wasmtime because all inputs are finite non-negative floats.
  (func $sum_ems_rows_tail
    (param $off i64)
    (param $end i64)
    (param $acc v128)
    (result v128)
    (local $v v128)
    (local $zero v128)
    (local $one v128)
    (if (i64.ge_u (local.get $off) (local.get $end))
      (then (return (local.get $acc)))
    )
    (local.set $zero (v128.const f32x4 0.0 0.0 0.0 0.0))
    (local.set $one  (v128.const f32x4 1.0 1.0 1.0 1.0))
    (local.set $v (v128.load $lut_slab (local.get $off)))
    (local.set $v (f32x4.relaxed_max (local.get $v) (local.get $zero)))
    (local.set $v (f32x4.relaxed_min (local.get $v) (local.get $one)))
    (return_call $sum_ems_rows_tail
      (i64.add (local.get $off) (i64.const 16))
      (local.get $end)
      (f32x4.add (local.get $acc) (local.get $v)))
  )

  (func (export "lut_mem_sum_ems")
    (param $count i64)
    (result f32)
    (local $v v128)
    (local.set $v
      (call $sum_ems_rows_tail
        (global.get $EMS_OFF)
        (i64.add (global.get $EMS_OFF) (i64.shl (local.get $count) (i64.const 2)))
        (v128.const f32x4 0.0 0.0 0.0 0.0)))
    (f32.add
      (f32.add (f32x4.extract_lane 0 (local.get $v)) (f32x4.extract_lane 1 (local.get $v)))
      (f32.add (f32x4.extract_lane 2 (local.get $v)) (f32x4.extract_lane 3 (local.get $v))))
  )
)
