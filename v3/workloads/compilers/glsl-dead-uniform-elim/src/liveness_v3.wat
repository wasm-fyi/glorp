(module
  (import "env" "memory" (memory $mem0 1))
  ;; Dedicated auxiliary memory 1 for .xyzw lane-liveness masks and backward-slice worklist
  (memory $mask_mem 1)

  ;; Layout in $mask_mem:
  ;;   0..511: u8 live_mask[node_idx] (4-bit .xyzw mask)
  ;;   1024..2047: i32 worklist queue (node indices)

  (func (export "liveness_mem_reset")
    (memory.fill $mask_mem (i32.const 0) (i32.const 0) (i32.const 4096))
  )

  (func $mark_live (param $idx i32) (param $mask i32) (param $sp i32) (result i32)
    (local $old i32)
    (local $next i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.lt_s (local.get $idx) (i32.const 0))
      (then (return (local.get $sp)))
    )
    (local.set $old (i32.load8_u $mask_mem (local.get $idx)))
    (local.set $next (i32.or (local.get $old) (i32.and (local.get $mask) (i32.const 15))))
    (@metadata.code.branch_hint "\01")
    (if (i32.eq (local.get $old) (local.get $next))
      (then (return (local.get $sp)))
    )
    (i32.store8 $mask_mem (local.get $idx) (local.get $next))
    (if (i32.lt_u (local.get $sp) (i32.const 256))
      (then
        (i32.store $mask_mem (i32.add (i32.const 1024) (i32.shl (local.get $sp) (i32.const 2))) (local.get $idx))
        (local.set $sp (i32.add (local.get $sp) (i32.const 1)))
      )
    )
    (local.get $sp)
  )

  ;; ShaderInsn (24 bytes):
  ;;   +0: u8 op, +1: u8 write_mask, +2..+5: u8 swiz[4], +6: u16 slot, +8: i32 src0, +12: i32 src1, +16: i32 src2, +20: u32 flags
  (func (export "liveness_backward_slice") (param $insns i32) (param $count i32) (result i32)
    (local $i i32)
    (local $sp i32)
    (local $ptr i32)
    (local $op i32)
    (local $wmask i32)
    (local $flags i32)
    (local $idx i32)
    (local $out_mask i32)
    (local $src0 i32)
    (local $src1 i32)
    (local $src2 i32)
    (local $m0 i32)
    (local $m1 i32)
    (local $lane i32)
    (local $live_cnt i32)

    (memory.fill $mask_mem (i32.const 0) (i32.const 0) (i32.const 2048))
    (local.set $sp (i32.const 0))

    ;; Seed worklist with active shader stage outputs (SOP_OUTPUT = 10, flags & 1 != 0)
    (local.set $i (i32.const 0))
    (block $seed_done
      (loop $seed_lp
        (br_if $seed_done (i32.ge_s (local.get $i) (local.get $count)))
        (local.set $ptr (i32.add (local.get $insns) (i32.mul (local.get $i) (i32.const 24))))
        (local.set $op (i32.load8_u $mem0 (local.get $ptr)))
        (local.set $flags (i32.load $mem0 (i32.add (local.get $ptr) (i32.const 20))))
        (@metadata.code.branch_hint "\00")
        (if (i32.and (i32.eq (local.get $op) (i32.const 10)) (i32.and (local.get $flags) (i32.const 1)))
          (then
            (local.set $wmask (i32.load8_u $mem0 (i32.add (local.get $ptr) (i32.const 1))))
            (local.set $sp (call $mark_live (local.get $i) (local.get $wmask) (local.get $sp)))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $seed_lp)
      )
    )

    ;; Backward-slice fixed-point worklist
    (block $wl_done
      (loop $wl_lp
        (@metadata.code.branch_hint "\00")
        (br_if $wl_done (i32.le_s (local.get $sp) (i32.const 0)))
        (local.set $sp (i32.sub (local.get $sp) (i32.const 1)))
        (local.set $idx (i32.load $mask_mem (i32.add (i32.const 1024) (i32.shl (local.get $sp) (i32.const 2)))))
        (local.set $out_mask (i32.load8_u $mask_mem (local.get $idx)))
        (local.set $ptr (i32.add (local.get $insns) (i32.mul (local.get $idx) (i32.const 24))))
        (local.set $op (i32.load8_u $mem0 (local.get $ptr)))
        (local.set $src0 (i32.load $mem0 (i32.add (local.get $ptr) (i32.const 8))))
        (local.set $src1 (i32.load $mem0 (i32.add (local.get $ptr) (i32.const 12))))
        (local.set $src2 (i32.load $mem0 (i32.add (local.get $ptr) (i32.const 16))))

        ;; SOP_OUTPUT (10): pass write_mask to src0
        (if (i32.eq (local.get $op) (i32.const 10))
          (then
            (local.set $sp (call $mark_live (local.get $src0) (local.get $out_mask) (local.get $sp)))
          )
        )
        ;; SOP_ADD (3), SOP_MUL (4): elementwise lane demand
        (if (i32.or (i32.eq (local.get $op) (i32.const 3)) (i32.eq (local.get $op) (i32.const 4)))
          (then
            (local.set $sp (call $mark_live (local.get $src0) (local.get $out_mask) (local.get $sp)))
            (local.set $sp (call $mark_live (local.get $src1) (local.get $out_mask) (local.get $sp)))
          )
        )
        ;; SOP_MAD (5): elementwise across 3 operands
        (if (i32.eq (local.get $op) (i32.const 5))
          (then
            (local.set $sp (call $mark_live (local.get $src0) (local.get $out_mask) (local.get $sp)))
            (local.set $sp (call $mark_live (local.get $src1) (local.get $out_mask) (local.get $sp)))
            (local.set $sp (call $mark_live (local.get $src2) (local.get $out_mask) (local.get $sp)))
          )
        )
        ;; SOP_DOT3 (6): demands .xyz (7) if any output lane is live
        (if (i32.eq (local.get $op) (i32.const 6))
          (then
            (local.set $sp (call $mark_live (local.get $src0) (i32.const 7) (local.get $sp)))
            (local.set $sp (call $mark_live (local.get $src1) (i32.const 7) (local.get $sp)))
          )
        )
        ;; SOP_DOT4 (7): demands .xyzw (15)
        (if (i32.eq (local.get $op) (i32.const 7))
          (then
            (local.set $sp (call $mark_live (local.get $src0) (i32.const 15) (local.get $sp)))
            (local.set $sp (call $mark_live (local.get $src1) (i32.const 15) (local.get $sp)))
          )
        )
        ;; SOP_SWIZZLE (8): map each live output lane through swiz[0..3]
        (if (i32.eq (local.get $op) (i32.const 8))
          (then
            (local.set $m0 (i32.const 0))
            (local.set $lane (i32.const 0))
            (block $sw_done
              (loop $sw_lp
                (br_if $sw_done (i32.ge_u (local.get $lane) (i32.const 4)))
                (if (i32.and (local.get $out_mask) (i32.shl (i32.const 1) (local.get $lane)))
                  (then
                    (local.set $m0
                      (i32.or (local.get $m0)
                        (i32.shl (i32.const 1)
                          (i32.and (i32.load8_u $mem0 (i32.add (local.get $ptr) (i32.add (i32.const 2) (local.get $lane)))) (i32.const 3)))))
                  )
                )
                (local.set $lane (i32.add (local.get $lane) (i32.const 1)))
                (br $sw_lp)
              )
            )
            (local.set $sp (call $mark_live (local.get $src0) (local.get $m0) (local.get $sp)))
          )
        )
        ;; SOP_CONSTRUCT (9): lanes 0,1 from src0 via swiz[0,1]; lanes 2,3 from src1 via swiz[2,3]
        (if (i32.eq (local.get $op) (i32.const 9))
          (then
            (local.set $m0 (i32.const 0))
            (local.set $m1 (i32.const 0))
            (if (i32.and (local.get $out_mask) (i32.const 1))
              (then (local.set $m0 (i32.or (local.get $m0) (i32.shl (i32.const 1) (i32.and (i32.load8_u $mem0 (i32.add (local.get $ptr) (i32.const 2))) (i32.const 3))))))
            )
            (if (i32.and (local.get $out_mask) (i32.const 2))
              (then (local.set $m0 (i32.or (local.get $m0) (i32.shl (i32.const 1) (i32.and (i32.load8_u $mem0 (i32.add (local.get $ptr) (i32.const 3))) (i32.const 3))))))
            )
            (if (i32.and (local.get $out_mask) (i32.const 4))
              (then (local.set $m1 (i32.or (local.get $m1) (i32.shl (i32.const 1) (i32.and (i32.load8_u $mem0 (i32.add (local.get $ptr) (i32.const 4))) (i32.const 3))))))
            )
            (if (i32.and (local.get $out_mask) (i32.const 8))
              (then (local.set $m1 (i32.or (local.get $m1) (i32.shl (i32.const 1) (i32.and (i32.load8_u $mem0 (i32.add (local.get $ptr) (i32.const 5))) (i32.const 3))))))
            )
            (if (local.get $m0) (then (local.set $sp (call $mark_live (local.get $src0) (local.get $m0) (local.get $sp)))))
            (if (local.get $m1) (then (local.set $sp (call $mark_live (local.get $src1) (local.get $m1) (local.get $sp)))))
          )
        )
        (br $wl_lp)
      )
    )

    ;; Count live instructions in $mask_mem
    (local.set $live_cnt (i32.const 0))
    (local.set $i (i32.const 0))
    (block $cnt_done
      (loop $cnt_lp
        (br_if $cnt_done (i32.ge_s (local.get $i) (local.get $count)))
        (@metadata.code.branch_hint "\01")
        (if (i32.load8_u $mask_mem (local.get $i))
          (then (local.set $live_cnt (i32.add (local.get $live_cnt) (i32.const 1))))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $cnt_lp)
      )
    )
    (local.get $live_cnt)
  )

  (func (export "liveness_get_mask") (param $idx i32) (result i32)
    (i32.load8_u $mask_mem (local.get $idx))
  )
)
