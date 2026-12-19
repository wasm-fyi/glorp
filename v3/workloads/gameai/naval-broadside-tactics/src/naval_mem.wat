(module
  (import "main" "memory" (memory $m0 i64 1))

  ;; Dedicated secondary 64-bit memory (16 pages = 1 MiB):
  ;;   [0x00000 .. 0x04000): Polar wind-speed LUT (3 classes * 360 * f32)
  ;;   [0x04000 .. 0x40000): Archived salvo / kinematic telemetry records (f32x4)
  (memory $fleet_mem i64 16)

  (global $LUT_OFF i64 (i64.add (i64.const 0) (i64.const 0)))
  (global $LOG_OFF i64 (i64.add (i64.const 8192) (i64.const 8192)))

  (func (export "naval_mem_reset")
    (memory.fill $fleet_mem (i64.const 0) (i32.const 0) (i64.const 262144))
  )

  (func (export "naval_mem_upload_lut")
    (param $src_ptr i64)
    (param $byte_len i64)
    (memory.copy $fleet_mem $m0 (global.get $LUT_OFF) (local.get $src_ptr) (local.get $byte_len))
  )

  (func (export "naval_mem_archive_records")
    (param $slot i64)
    (param $src_ptr i64)
    (param $count i64)
    (memory.copy $fleet_mem $m0
      (i64.add (global.get $LOG_OFF) (i64.mul (local.get $slot) (i64.const 8192)))
      (local.get $src_ptr)
      (i64.shl (local.get $count) (i64.const 4)))
  )

  ;; Tail-recursive relaxed-SIMD energy & damage score over archived f32x4 salvo records
  (func $salvo_score_tail
    (param $off i64)
    (param $end i64)
    (param $weights v128)
    (param $acc v128)
    (result v128)
    (local $rec v128)
    (if (i64.ge_u (local.get $off) (local.get $end))
      (then (return (local.get $acc)))
    )
    (local.set $rec (v128.load $fleet_mem (local.get $off)))
    (local.set $acc (f32x4.relaxed_madd (local.get $rec) (local.get $weights) (local.get $acc)))
    (return_call $salvo_score_tail
      (i64.add (local.get $off) (i64.const 16))
      (local.get $end)
      (local.get $weights)
      (local.get $acc))
  )

  (func (export "naval_mem_eval_salvo")
    (param $slot i64)
    (param $count i64)
    (result i32)
    (local $base i64)
    (local $sum v128)
    (local $q v128)
    (local.set $base (i64.add (global.get $LOG_OFF) (i64.mul (local.get $slot) (i64.const 8192))))
    (local.set $sum
      (call $salvo_score_tail
        (local.get $base)
        (i64.add (local.get $base) (i64.shl (local.get $count) (i64.const 4)))
        (v128.const f32x4 1.25 0.85 2.0 0.5)
        (v128.const f32x4 0.0 0.0 0.0 0.0)))
    (local.set $q (i32x4.relaxed_trunc_f32x4_s (f32x4.mul (local.get $sum) (v128.const f32x4 100.0 100.0 100.0 100.0))))
    (i32.add
      (i32.add (i32x4.extract_lane 0 (local.get $q)) (i32x4.extract_lane 1 (local.get $q)))
      (i32.add (i32x4.extract_lane 2 (local.get $q)) (i32x4.extract_lane 3 (local.get $q))))
  )
)
