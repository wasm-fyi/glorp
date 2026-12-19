(module
  (import "env" "memory" (memory $m0 1))

  ;; Private Wasm 3.0 multi-memory bank ($stab_mem, 5 pages = 320 KiB):
  ;;   RAW_FRAMES_OFF  = 0x00000 : 16 x (96*72 = 6,912 B) = 110,592 B
  ;;   STAB_FRAMES_OFF = 0x1C000 : 16 x (96*72 = 6,912 B) = 110,592 B
  ;;   TRAJ_OFF        = 0x38000 : Pose trajectory records (16 x 64 B)
  (memory $stab_mem 5)

  ;; Wasm 3.0 extended-const offsets
  (global $RAW_FRAMES_OFF  i32 (i32.const 0))
  (global $STAB_FRAMES_OFF i32 (i32.add (i32.mul (i32.const 16) (i32.const 6912)) (i32.const 4096)))
  (global $TRAJ_OFF        i32 (i32.mul (i32.const 114688) (i32.const 2)))

  (func (export "stab_mem_reset")
    (memory.fill $stab_mem (i32.const 0) (i32.const 0) (i32.const 233472))
  )

  (func (export "stab_store_raw_frame") (param $frame_idx i32) (param $src_ptr i32) (param $nbytes i32)
    (local $dst i32)
    (local.set $dst (i32.add (global.get $RAW_FRAMES_OFF) (i32.mul (local.get $frame_idx) (local.get $nbytes))))
    (memory.copy $stab_mem $m0 (local.get $dst) (local.get $src_ptr) (local.get $nbytes))
  )

  (func (export "stab_load_raw_frame") (param $frame_idx i32) (param $dst_ptr i32) (param $nbytes i32)
    (local $src i32)
    (local.set $src (i32.add (global.get $RAW_FRAMES_OFF) (i32.mul (local.get $frame_idx) (local.get $nbytes))))
    (memory.copy $m0 $stab_mem (local.get $dst_ptr) (local.get $src) (local.get $nbytes))
  )

  (func (export "stab_store_warped_frame") (param $frame_idx i32) (param $src_ptr i32) (param $nbytes i32)
    (local $dst i32)
    (local.set $dst (i32.add (global.get $STAB_FRAMES_OFF) (i32.mul (local.get $frame_idx) (local.get $nbytes))))
    (memory.copy $stab_mem $m0 (local.get $dst) (local.get $src_ptr) (local.get $nbytes))
  )

  (func (export "stab_load_warped_frame") (param $frame_idx i32) (param $dst_ptr i32) (param $nbytes i32)
    (local $src i32)
    (local.set $src (i32.add (global.get $STAB_FRAMES_OFF) (i32.mul (local.get $frame_idx) (local.get $nbytes))))
    (memory.copy $m0 $stab_mem (local.get $dst_ptr) (local.get $src) (local.get $nbytes))
  )

  ;; Branch-hinted crop-safety guard checking if warped corner coordinates stay within [0, w-1] x [0, h-1]
  (func (export "stab_check_crop_bounds_hinted")
    (param $u_q8 i32) (param $v_q8 i32) (param $max_u_q8 i32) (param $max_v_q8 i32)
    (result i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.or (i32.lt_s (local.get $u_q8) (i32.const 0)) (i32.gt_s (local.get $u_q8) (local.get $max_u_q8)))
      (then (return (i32.const 0)))
    )
    (@metadata.code.branch_hint "\00")
    (if (i32.or (i32.lt_s (local.get $v_q8) (i32.const 0)) (i32.gt_s (local.get $v_q8) (local.get $max_v_q8)))
      (then (return (i32.const 0)))
    )
    (i32.const 1)
  )
)
