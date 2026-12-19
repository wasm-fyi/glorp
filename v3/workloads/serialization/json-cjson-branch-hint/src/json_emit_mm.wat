(module
  (import "env" "memory" (memory $mem0 1))
  ;; Dedicated auxiliary memory 1 ($json_out) for serialized JSON stream (8 pages = 512 KiB)
  (memory $json_out 8)

  (func (export "json_mm_reset") (param $len i32)
    (@metadata.code.branch_hint "\01")
    (if (i32.gt_u (local.get $len) (i32.const 0))
      (then
        (memory.fill $json_out (i32.const 0) (i32.const 0) (local.get $len))
      )
    )
  )

  ;; Batch-copy raw JSON structural tokens/numbers from $mem0 -> $json_out
  (func (export "json_emit_raw") (param $src i32) (param $len i32) (param $out i32) (result i32)
    (@metadata.code.branch_hint "\01")
    (if (i32.gt_u (local.get $len) (i32.const 0))
      (then
        (memory.copy $json_out $mem0 (local.get $out) (local.get $src) (local.get $len))
      )
    )
    (i32.add (local.get $out) (local.get $len))
  )

  (func (export "json_emit_byte") (param $b i32) (param $out i32) (result i32)
    (i32.store8 $json_out (local.get $out) (local.get $b))
    (i32.add (local.get $out) (i32.const 1))
  )

  (func $hex_digit (param $n i32) (result i32)
    (@metadata.code.branch_hint "\01")
    (if (result i32) (i32.lt_u (local.get $n) (i32.const 10))
      (then (i32.add (i32.const 0x30) (local.get $n)))
      (else (i32.add (i32.const 0x57) (local.get $n)))
    )
  )

  ;; Emit JSON-quoted string using branch-hinted unescaped printable ASCII run scanning + batched memory.copy
  (func (export "json_emit_quoted_str") (param $src i32) (param $len i32) (param $out i32) (result i32)
    (local $pos i32)
    (local $run_start i32)
    (local $run_len i32)
    (local $b i32)
    (local $needs_esc i32)

    ;; Opening quote
    (i32.store8 $json_out (local.get $out) (i32.const 0x22))
    (local.set $out (i32.add (local.get $out) (i32.const 1)))
    (local.set $pos (i32.const 0))

    (block $done
      (loop $outer
        (br_if $done (i32.ge_u (local.get $pos) (local.get $len)))
        (local.set $run_start (local.get $pos))

        ;; Tight fast-path scanner for unescaped ASCII [0x20..0x7E] excluding '"' (0x22) and '\' (0x5C)
        (block $esc_hit
          (loop $scan
            (br_if $esc_hit (i32.ge_u (local.get $pos) (local.get $len)))
            (local.set $b (i32.load8_u $mem0 (i32.add (local.get $src) (local.get $pos))))
            (local.set $needs_esc
              (i32.or
                (i32.or (i32.lt_u (local.get $b) (i32.const 0x20))
                        (i32.gt_u (local.get $b) (i32.const 0x7E)))
                (i32.or (i32.eq (local.get $b) (i32.const 0x22))
                        (i32.eq (local.get $b) (i32.const 0x5C)))))
            (@metadata.code.branch_hint "\00")
            (if (local.get $needs_esc)
              (then (br $esc_hit))
            )
            (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
            (br $scan)
          )
        )

        ;; Batch-copy any accumulated unescaped run via cross-memory memory.copy
        (local.set $run_len (i32.sub (local.get $pos) (local.get $run_start)))
        (@metadata.code.branch_hint "\01")
        (if (i32.gt_u (local.get $run_len) (i32.const 0))
          (then
            (memory.copy $json_out $mem0
              (local.get $out)
              (i32.add (local.get $src) (local.get $run_start))
              (local.get $run_len))
            (local.set $out (i32.add (local.get $out) (local.get $run_len)))
          )
        )

        ;; Slow path: emit JSON escape sequence if stopped before end of string
        (@metadata.code.branch_hint "\00")
        (if (i32.lt_u (local.get $pos) (local.get $len))
          (then
            (local.set $b (i32.load8_u $mem0 (i32.add (local.get $src) (local.get $pos))))
            (i32.store8 $json_out (local.get $out) (i32.const 0x5C))
            (local.set $out (i32.add (local.get $out) (i32.const 1)))

            (@metadata.code.branch_hint "\00")
            (if (i32.eq (local.get $b) (i32.const 0x22))
              (then
                (i32.store8 $json_out (local.get $out) (i32.const 0x22))
                (local.set $out (i32.add (local.get $out) (i32.const 1)))
              )
              (else
                (@metadata.code.branch_hint "\00")
                (if (i32.eq (local.get $b) (i32.const 0x5C))
                  (then
                    (i32.store8 $json_out (local.get $out) (i32.const 0x5C))
                    (local.set $out (i32.add (local.get $out) (i32.const 1)))
                  )
                  (else
                    (@metadata.code.branch_hint "\00")
                    (if (i32.eq (local.get $b) (i32.const 0x0A))
                      (then
                        (i32.store8 $json_out (local.get $out) (i32.const 0x6E))
                        (local.set $out (i32.add (local.get $out) (i32.const 1)))
                      )
                      (else
                        (@metadata.code.branch_hint "\00")
                        (if (i32.eq (local.get $b) (i32.const 0x0D))
                          (then
                            (i32.store8 $json_out (local.get $out) (i32.const 0x72))
                            (local.set $out (i32.add (local.get $out) (i32.const 1)))
                          )
                          (else
                            (@metadata.code.branch_hint "\00")
                            (if (i32.eq (local.get $b) (i32.const 0x09))
                              (then
                                (i32.store8 $json_out (local.get $out) (i32.const 0x74))
                                (local.set $out (i32.add (local.get $out) (i32.const 1)))
                              )
                              (else
                                ;; \u00XX for other control bytes
                                (i32.store8 $json_out (local.get $out) (i32.const 0x75))
                                (i32.store8 $json_out (i32.add (local.get $out) (i32.const 1)) (i32.const 0x30))
                                (i32.store8 $json_out (i32.add (local.get $out) (i32.const 2)) (i32.const 0x30))
                                (i32.store8 $json_out (i32.add (local.get $out) (i32.const 3))
                                  (call $hex_digit (i32.and (i32.shr_u (local.get $b) (i32.const 4)) (i32.const 0x0F))))
                                (i32.store8 $json_out (i32.add (local.get $out) (i32.const 4))
                                  (call $hex_digit (i32.and (local.get $b) (i32.const 0x0F))))
                                (local.set $out (i32.add (local.get $out) (i32.const 5)))
                              )
                            )
                          )
                        )
                      )
                    )
                  )
                )
              )
            )
            (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
          )
        )
        (br $outer)
      )
    )

    ;; Closing quote
    (i32.store8 $json_out (local.get $out) (i32.const 0x22))
    (i32.add (local.get $out) (i32.const 1))
  )

  ;; Copy serialized bytes from $json_out -> $mem0 for cJSON round-trip parsing
  (func (export "json_copy_to_mem0") (param $dst i32) (param $out_off i32) (param $len i32)
    (memory.copy $mem0 $json_out (local.get $dst) (local.get $out_off) (local.get $len))
  )

  ;; Compute FNV-1a 64-bit hash directly across auxiliary memory $json_out
  (func (export "json_hash_out") (param $len i32) (result i64)
    (local $i i32)
    (local $h i64)
    (local.set $h (i64.const -3750763034362895579))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.load8_u $json_out (local.get $i)))
            (i64.const 1099511628211)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )
)
