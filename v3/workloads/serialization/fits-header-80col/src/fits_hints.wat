(module
  (import "env" "memory" (memory $mem0 1))

  ;; Validate 80-byte FITS card ASCII (0x20..0x7E) and classify:
  ;;   0 = invalid non-ASCII byte
  ;;   1 = standard KEYWORD = VALUE card (bytes[8..9] == "= ")
  ;;   2 = END card ("END" followed by 77 spaces)
  ;;   3 = commentary/history/blank card
  (func (export "fits_classify_card") (param $card i32) (result i32)
    (local $i i32)
    (local $b i32)
    (local $is_end i32)
    (local.set $i (i32.const 0))
    (block $bad
      (loop $chk
        (br_if $bad (i32.ge_u (local.get $i) (i32.const 80)))
        (local.set $b (i32.load8_u $mem0 (i32.add (local.get $card) (local.get $i))))
        (@metadata.code.branch_hint "\00")
        (if (i32.or (i32.lt_u (local.get $b) (i32.const 0x20))
                    (i32.gt_u (local.get $b) (i32.const 0x7E)))
          (then (return (i32.const 0)))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $chk)
      )
    )

    ;; Fast path: standard keyword=value card has "= " at columns 9-10 (0-based 8-9)
    (@metadata.code.branch_hint "\01")
    (if (i32.and
          (i32.eq (i32.load8_u $mem0 (i32.add (local.get $card) (i32.const 8))) (i32.const 0x3D))
          (i32.eq (i32.load8_u $mem0 (i32.add (local.get $card) (i32.const 9))) (i32.const 0x20)))
      (then (return (i32.const 1)))
    )

    ;; Slow path: check for "END     "
    (local.set $is_end
      (i32.and
        (i32.eq (i32.load8_u $mem0 (local.get $card)) (i32.const 0x45))
        (i32.and
          (i32.eq (i32.load8_u $mem0 (i32.add (local.get $card) (i32.const 1))) (i32.const 0x4E))
          (i32.and
            (i32.eq (i32.load8_u $mem0 (i32.add (local.get $card) (i32.const 2))) (i32.const 0x44))
            (i32.eq (i32.load8_u $mem0 (i32.add (local.get $card) (i32.const 3))) (i32.const 0x20))))))
    (@metadata.code.branch_hint "\00")
    (if (local.get $is_end)
      (then
        (local.set $i (i32.const 4))
        (block $end_ok
          (loop $sp
            (br_if $end_ok (i32.ge_u (local.get $i) (i32.const 80)))
            (@metadata.code.branch_hint "\00")
            (if (i32.ne (i32.load8_u $mem0 (i32.add (local.get $card) (local.get $i))) (i32.const 0x20))
              (then (return (i32.const 3)))
            )
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $sp)
          )
        )
        (return (i32.const 2))
      )
    )
    (i32.const 3)
  )

  ;; Bulk-fill remaining bytes of a 2880-byte FITS block with ASCII space (0x20) or NUL (0x00)
  (func (export "fits_pad_block") (param $dst i32) (param $used i32) (param $pad_byte i32) (result i32)
    (local $rem i32)
    (local $pad_len i32)
    (local.set $rem (i32.rem_u (local.get $used) (i32.const 2880)))
    (@metadata.code.branch_hint "\01")
    (if (i32.ne (local.get $rem) (i32.const 0))
      (then
        (local.set $pad_len (i32.sub (i32.const 2880) (local.get $rem)))
        (memory.fill $mem0
          (i32.add (local.get $dst) (local.get $used))
          (local.get $pad_byte)
          (local.get $pad_len))
        (return (i32.add (local.get $used) (local.get $pad_len)))
      )
    )
    (local.get $used)
  )
)
