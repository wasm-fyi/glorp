(module
  (import "env" "memory" (memory $m0 1))

  ;; Secondary linear memory (16 pages = 1 MiB) archiving multi-turn tactical snapshots:
  ;;   Turn slot t (0..7) occupies 64 KiB:
  ;;     +0x0000: friendly influence (64*64*f32 = 16 KiB)
  ;;     +0x4000: enemy threat       (16 KiB)
  ;;     +0x8000: tactical tension   (16 KiB)
  ;;     +0xC000: vulnerability      (16 KiB)
  (memory $tac_layers 16)

  (global $CELLS i32 (i32.add (i32.const 2048) (i32.const 2048)))

  (func (export "tac_mem_reset")
    (memory.fill $tac_layers (i32.const 0) (i32.const 0) (i32.const 524288))
  )

  ;; Archive 4 tactical float grids from primary memory into turn slot in secondary memory
  (func (export "tac_mem_archive_turn")
    (param $turn i32)
    (param $ally_ptr i32)
    (param $enemy_ptr i32)
    (param $tension_ptr i32)
    (param $vuln_ptr i32)
    (local $base i32)
    (local.set $base (i32.shl (local.get $turn) (i32.const 16)))
    (memory.copy $tac_layers $m0 (local.get $base) (local.get $ally_ptr) (i32.const 16384))
    (memory.copy $tac_layers $m0 (i32.add (local.get $base) (i32.const 16384)) (local.get $enemy_ptr) (i32.const 16384))
    (memory.copy $tac_layers $m0 (i32.add (local.get $base) (i32.const 32768)) (local.get $tension_ptr) (i32.const 16384))
    (memory.copy $tac_layers $m0 (i32.add (local.get $base) (i32.const 49152)) (local.get $vuln_ptr) (i32.const 16384))
  )

  ;; Tail-recursive temporal blend & energy digest across archived turns in $tac_layers
  (func $blend_tail
    (param $off i32)
    (param $end i32)
    (param $turn_base i32)
    (param $prev_base i32)
    (param $alpha v128)
    (param $acc v128)
    (result v128)
    (local $cur v128)
    (local $prv v128)
    (local $diff v128)
    (if (i32.ge_u (local.get $off) (local.get $end))
      (then (return (local.get $acc)))
    )
    (local.set $cur (v128.load $tac_layers (i32.add (local.get $turn_base) (local.get $off))))
    (local.set $prv (v128.load $tac_layers (i32.add (local.get $prev_base) (local.get $off))))
    (local.set $diff (f32x4.abs (f32x4.sub (local.get $cur) (local.get $prv))))
    (local.set $acc (f32x4.relaxed_madd (local.get $diff) (local.get $alpha) (local.get $acc)))
    (return_call $blend_tail
      (i32.add (local.get $off) (i32.const 16))
      (local.get $end)
      (local.get $turn_base)
      (local.get $prev_base)
      (local.get $alpha)
      (local.get $acc))
  )

  (func (export "tac_mem_temporal_flux")
    (param $turn_a i32)
    (param $turn_b i32)
    (result i32)
    (local $sum v128)
    (local $q v128)
    (local.set $sum
      (call $blend_tail
        (i32.const 0)
        (i32.const 16384)
        (i32.add (i32.shl (local.get $turn_a) (i32.const 16)) (i32.const 32768))
        (i32.add (i32.shl (local.get $turn_b) (i32.const 16)) (i32.const 32768))
        (v128.const f32x4 0.5 0.5 0.5 0.5)
        (v128.const f32x4 0.0 0.0 0.0 0.0)))
    (local.set $q (i32x4.relaxed_trunc_f32x4_s (f32x4.mul (local.get $sum) (v128.const f32x4 100.0 100.0 100.0 100.0))))
    (i32.add
      (i32.add (i32x4.extract_lane 0 (local.get $q)) (i32x4.extract_lane 1 (local.get $q)))
      (i32.add (i32x4.extract_lane 2 (local.get $q)) (i32x4.extract_lane 3 (local.get $q))))
  )
)
