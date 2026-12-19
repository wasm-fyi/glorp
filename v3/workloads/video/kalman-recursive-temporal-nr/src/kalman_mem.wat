(module
  ;; Wasm 3.0 multi-memory + extended-const temporal Kalman posterior state store
  ;; Frame size = 160 * 120 = 19,200 pixels -> 76,800 bytes per f32 plane
  (import "env" "memory" (memory $m0 1))

  ;; Secondary memory $state_mem: 6 pages = 393,216 bytes
  ;;   [0x00000 .. 0x12C00): posterior mean x_est[19200] (f32)
  ;;   [0x14000 .. 0x26C00): posterior variance p_var[19200] (f32)
  ;;   [0x28000 .. 0x3AC00): previous noisy frame prev_raw[19200] (f32)
  (memory $state_mem 6)

  ;; Wasm 3.0 extended-const base offsets
  (global $X_EST_BASE i32 (i32.add (i32.const 0) (i32.const 0)))
  (global $P_VAR_BASE i32 (i32.mul (i32.const 20480) (i32.const 4)))
  (global $PREV_BASE  i32 (i32.mul (i32.const 40960) (i32.const 4)))
  (global $PLANE_BYTES i32 (i32.mul (i32.const 19200) (i32.const 4)))
  (global $frames_committed (mut i32) (i32.const 0))

  (func (export "kalman_mem_reset")
    (global.set $frames_committed (i32.const 0))
    (memory.fill $state_mem (i32.const 0) (i32.const 0) (i32.const 262144))
  )

  (func (export "kalman_state_load") (param $x_dst i32) (param $p_dst i32) (param $prev_dst i32)
    (memory.copy $m0 $state_mem (local.get $x_dst) (global.get $X_EST_BASE) (global.get $PLANE_BYTES))
    (memory.copy $m0 $state_mem (local.get $p_dst) (global.get $P_VAR_BASE) (global.get $PLANE_BYTES))
    (memory.copy $m0 $state_mem (local.get $prev_dst) (global.get $PREV_BASE) (global.get $PLANE_BYTES))
  )

  (func (export "kalman_state_store") (param $x_src i32) (param $p_src i32) (param $prev_src i32)
    (memory.copy $state_mem $m0 (global.get $X_EST_BASE) (local.get $x_src) (global.get $PLANE_BYTES))
    (memory.copy $state_mem $m0 (global.get $P_VAR_BASE) (local.get $p_src) (global.get $PLANE_BYTES))
    (memory.copy $state_mem $m0 (global.get $PREV_BASE) (local.get $prev_src) (global.get $PLANE_BYTES))
    (global.set $frames_committed (i32.add (global.get $frames_committed) (i32.const 1)))
  )

  (func (export "kalman_frames_committed") (result i32)
    (global.get $frames_committed)
  )
)
