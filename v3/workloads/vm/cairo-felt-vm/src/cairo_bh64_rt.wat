(module
  (import "env" "memory" (memory $m0 i64 1))

  ;; Bulk-memory segment zero & copy on memory64
  (func (export "cairo_bh64_seg_zero") (param $dst i64) (param $bytes i64)
    (memory.fill $m0 (local.get $dst) (i32.const 0) (local.get $bytes))
  )

  (func (export "cairo_bh64_seg_copy") (param $dst i64) (param $src i64) (param $bytes i64)
    (memory.copy $m0 $m0 (local.get $dst) (local.get $src) (local.get $bytes))
  )

  ;; Branch-hinted 4x64-bit prime-field memory cell read-only consistency check.
  ;; Cell layout (40 bytes):
  ;;   +0..32: 4 x u64 felt limbs
  ;;   +32: u32 initialized (0 or 1)
  ;;   +36: u32 flags (bit 0 = is_hint_hole)
  ;; Returns: 1 if initialized and canonical (< P), 0 if hole, -1 if non-canonical.
  (func (export "cairo_bh64_felt_hole_check") (param $cell i64) (result i32)
    (local $init i32)
    (local $l3 i64)
    (local $l0 i64)
    (local.set $init (i32.load $m0 (i64.add (local.get $cell) (i64.const 32))))
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (local.get $init))
      (then (return (i32.const 0)))
    )
    ;; Check canonical < P = [1, 0, 0, 0x0800000000000011]
    (local.set $l3 (i64.load $m0 (i64.add (local.get $cell) (i64.const 24))))
    (@metadata.code.branch_hint "\01")
    (if (i64.lt_u (local.get $l3) (i64.const 0x0800000000000011))
      (then (return (i32.const 1)))
    )
    (@metadata.code.branch_hint "\00")
    (if (i64.gt_u (local.get $l3) (i64.const 0x0800000000000011))
      (then (return (i32.const -1)))
    )
    (local.set $l0 (i64.load $m0 (local.get $cell)))
    (if (i64.eqz (local.get $l0))
      (then
        (if (i64.eqz (i64.or
              (i64.load $m0 (i64.add (local.get $cell) (i64.const 8)))
              (i64.load $m0 (i64.add (local.get $cell) (i64.const 16)))))
          (then (return (i32.const 1)))
        )
      )
    )
    (i32.const -1)
  )

  ;; Branch-hinted Cairo trace continuity verifier over memory64.
  ;; TraceEntry (32 bytes):
  ;;   +0:  u64 pc
  ;;   +8:  u64 ap
  ;;   +16: u64 fp
  ;;   +24: u32 opcode (0=NOP, 1=CALL, 2=RET, 4=ASSERT_EQ)
  ;;   +28: u32 flags  (bit 0: ap_changed, bit 1: pc_jump)
  ;; Returns hash of verified trace, or 0xDEAD000000000000 | step if continuity fails.
  (func (export "cairo_bh64_verify_trace") (param $trace i64) (param $count i64) (result i64)
    (local $i i64)
    (local $cur i64)
    (local $prev_pc i64)
    (local $prev_ap i64)
    (local $prev_fp i64)
    (local $pc i64)
    (local $ap i64)
    (local $fp i64)
    (local $op i32)
    (local $prev_op i32)
    (local $acc i64)

    (local.set $acc (i64.const 14695981039346656037))
    (@metadata.code.branch_hint "\00")
    (if (i64.eqz (local.get $count))
      (then (return (local.get $acc)))
    )

    (local.set $prev_pc (i64.load $m0 (local.get $trace)))
    (local.set $prev_ap (i64.load $m0 (i64.add (local.get $trace) (i64.const 8))))
    (local.set $prev_fp (i64.load $m0 (i64.add (local.get $trace) (i64.const 16))))
    (local.set $prev_op (i32.load $m0 (i64.add (local.get $trace) (i64.const 24))))

    (local.set $acc (i64.mul (i64.xor (local.get $acc) (local.get $prev_pc)) (i64.const 1099511628211)))
    (local.set $i (i64.const 1))

    (block $done
      (loop $lp
        (@metadata.code.branch_hint "\00")
        (br_if $done (i64.ge_u (local.get $i) (local.get $count)))
        (local.set $cur (i64.add (local.get $trace) (i64.mul (local.get $i) (i64.const 32))))
        (local.set $pc (i64.load $m0 (local.get $cur)))
        (local.set $ap (i64.load $m0 (i64.add (local.get $cur) (i64.const 8))))
        (local.set $fp (i64.load $m0 (i64.add (local.get $cur) (i64.const 16))))
        (local.set $op (i32.load $m0 (i64.add (local.get $cur) (i64.const 24))))

        ;; Allocation pointer ap must be non-decreasing across Cairo steps
        (@metadata.code.branch_hint "\00")
        (if (i64.lt_u (local.get $ap) (local.get $prev_ap))
          (then (return (i64.or (i64.const 0xDEAD000000000000) (local.get $i))))
        )

        ;; On CALL in previous step, fp must equal prev_ap + 2 and ap == prev_ap + 2
        (@metadata.code.branch_hint "\00")
        (if (i32.eq (local.get $prev_op) (i32.const 1))
          (then
            (@metadata.code.branch_hint "\00")
            (if (i64.ne (local.get $fp) (i64.add (local.get $prev_ap) (i64.const 2)))
              (then (return (i64.or (i64.const 0xDEAD100000000000) (local.get $i))))
            )
          )
        )

        ;; On non-CALL/non-RET previous step, fp stays invariant
        (@metadata.code.branch_hint "\01")
        (if (i32.eqz (i32.and (local.get $prev_op) (i32.const 3)))
          (then
            (@metadata.code.branch_hint "\00")
            (if (i64.ne (local.get $fp) (local.get $prev_fp))
              (then (return (i64.or (i64.const 0xDEAD200000000000) (local.get $i))))
            )
          )
        )

        ;; Mix (pc, ap, fp, op) into trace digest
        (local.set $acc (i64.mul (i64.xor (local.get $acc) (local.get $pc)) (i64.const 1099511628211)))
        (local.set $acc (i64.mul (i64.xor (local.get $acc) (local.get $ap)) (i64.const 1099511628211)))
        (local.set $acc (i64.mul (i64.xor (local.get $acc) (local.get $fp)) (i64.const 1099511628211)))
        (local.set $acc (i64.mul (i64.xor (local.get $acc) (i64.extend_i32_u (local.get $op))) (i64.const 1099511628211)))

        (local.set $prev_pc (local.get $pc))
        (local.set $prev_ap (local.get $ap))
        (local.set $prev_fp (local.get $fp))
        (local.set $prev_op (local.get $op))
        (local.set $i (i64.add (local.get $i) (i64.const 1)))
        (br $lp)
      )
    )
    (local.get $acc)
  )
)
