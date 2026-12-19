(module
  ;; Wasm 3.0 Exception Handling + Branch Hinting FASTA .fai slice range guard
  (tag $tag_missing_contig (param i32))
  (tag $tag_oob_slice (param i32 i32 i32))
  (tag $tag_bad_stride (param i32 i32))

  (func $validate_and_offset
    (param $found i32) (param $start i32) (param $end i32) (param $len i32)
    (param $line_blen i32) (param $line_len i32) (param $data_off i32)
    (result i64)
    (local $row i32)
    (local $col i32)
    (local $byte_off i32)

    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (local.get $found))
      (then (throw $tag_missing_contig (i32.const 1)))
    )

    (@metadata.code.branch_hint "\00")
    (if (i32.or (i32.le_s (local.get $line_blen) (i32.const 0))
                (i32.lt_s (local.get $line_len) (local.get $line_blen)))
      (then (throw $tag_bad_stride (local.get $line_blen) (local.get $line_len)))
    )

    (@metadata.code.branch_hint "\00")
    (if (i32.or
          (i32.or (i32.lt_s (local.get $start) (i32.const 0))
                  (i32.ge_s (local.get $start) (local.get $end)))
          (i32.gt_s (local.get $end) (local.get $len)))
      (then (throw $tag_oob_slice (local.get $start) (local.get $end) (local.get $len)))
    )

    (local.set $row (i32.div_s (local.get $start) (local.get $line_blen)))
    (local.set $col (i32.rem_s (local.get $start) (local.get $line_blen)))
    (local.set $byte_off
      (i32.add (local.get $data_off)
        (i32.add (i32.mul (local.get $row) (local.get $line_len)) (local.get $col))
      )
    )
    (i64.extend_i32_u (local.get $byte_off))
  )

  ;; Guarded wrapper returning >= 0 (byte_offset) on success, or negative error code on exception
  (func (export "fai_slice_guarded")
    (param $found i32) (param $start i32) (param $end i32) (param $len i32)
    (param $line_blen i32) (param $line_len i32) (param $data_off i32)
    (result i64)
    (local $a i32)
    (local $b i32)
    (local $c i32)

    (block $on_bad_stride (result i32 i32)
      (block $on_oob (result i32 i32 i32)
        (block $on_missing (result i32)
          (try_table
            (catch $tag_missing_contig $on_missing)
            (catch $tag_oob_slice $on_oob)
            (catch $tag_bad_stride $on_bad_stride)
            (return
              (call $validate_and_offset
                (local.get $found) (local.get $start) (local.get $end) (local.get $len)
                (local.get $line_blen) (local.get $line_len) (local.get $data_off)
              )
            )
          )
        )
        ;; Caught $tag_missing_contig (param i32)
        (local.set $a)
        (return (i64.const -1001))
      )
      ;; Caught $tag_oob_slice (start, end, len)
      (local.set $c)
      (local.set $b)
      (local.set $a)
      (return
        (i64.sub
          (i64.const -200000)
          (i64.extend_i32_s (i32.and (i32.xor (local.get $b) (local.get $c)) (i32.const 65535)))
        )
      )
    )
    ;; Caught $tag_bad_stride (line_blen, line_len)
    (local.set $b)
    (local.set $a)
    (i64.sub
      (i64.const -300000)
      (i64.extend_i32_s (i32.and (local.get $b) (i32.const 65535)))
    )
  )
)
