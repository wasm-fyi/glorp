(module
  (import "main" "memory" (memory $mem0 1))
  ;; Wasm 3.0 Memory64 arena holding compressed 64-bit WAH word streams
  (memory $wah_mem i64 8)

  (global $FILL_BIT i64 (i64.const 0x8000000000000000))
  (global $ONE_BIT  i64 (i64.const 0x4000000000000000))
  (global $LEN_MASK i64 (i64.const 0x3fffffffffffffff))
  (global $LIT_MASK i64 (i64.const 0x7fffffffffffffff))

  (func (export "wah64_reset")
    (memory.fill $wah_mem (i64.const 0) (i32.const 0) (i64.const 262144))
  )

  ;; Upload a compressed WAH-63 word stream from 32-bit Rust memory into 64-bit $wah_mem
  (func (export "wah64_upload") (param $src32 i32) (param $words i32) (param $dst64 i64)
    (local $i i32)
    (local $w i64)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $words)))
        (local.set $w
          (i64.load $mem0 (i32.add (local.get $src32) (i32.shl (local.get $i) (i32.const 3)))))
        (i64.store $wah_mem
          (i64.add (local.get $dst64) (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 3)))
          (local.get $w))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Copy a compressed WAH-63 word stream inside 64-bit $wah_mem (bulk-memory + memory64)
  (func (export "wah64_clone_stream") (param $dst64 i64) (param $src64 i64) (param $words i32)
    (memory.copy $wah_mem $wah_mem
      (local.get $dst64)
      (local.get $src64)
      (i64.shl (i64.extend_i32_u (local.get $words)) (i64.const 3)))
  )

  ;; Download a compressed WAH-63 word stream from 64-bit $wah_mem back to 32-bit Rust memory
  (func (export "wah64_download") (param $src64 i64) (param $words i32) (param $dst32 i32)
    (local $i i32)
    (local $w i64)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $words)))
        (local.set $w
          (i64.load $wah_mem
            (i64.add (local.get $src64) (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 3)))))
        (i64.store $mem0
          (i32.add (local.get $dst32) (i32.shl (local.get $i) (i32.const 3)))
          (local.get $w))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  ;; Combine two 63-bit literal bitmasks according to op (0=AND, 1=OR, 2=XOR)
  (func $combine63 (param $a i64) (param $b i64) (param $op i32) (result i64)
    (if (result i64) (i32.eq (local.get $op) (i32.const 0))
      (then (i64.and (local.get $a) (local.get $b)))
      (else
        (if (result i64) (i32.eq (local.get $op) (i32.const 1))
          (then (i64.or (local.get $a) (local.get $b)))
          (else (i64.xor (local.get $a) (local.get $b)))
        )
      )
    )
  )

  ;; Emit `run_len` identical 63-bit words `bits63` into $wah_mem at `out_ptr` with run-length coalescing.
  ;; Returns updated out_cnt.
  (func $emit_run
    (param $out_ptr i64) (param $out_cnt i32) (param $bits63 i64) (param $run_len i64)
    (result i32)
    (local $word i64)
    (local $is_zero i32)
    (local $is_ones i32)
    (local $prev_idx i64)
    (local $prev i64)

    (local.set $is_zero (i64.eqz (local.get $bits63)))
    (local.set $is_ones (i64.eq (local.get $bits63) (global.get $LIT_MASK)))

    (if (i32.or (local.get $is_zero) (local.get $is_ones))
      (then
        (local.set $word
          (i64.or
            (global.get $FILL_BIT)
            (i64.or
              (if (result i64) (local.get $is_ones)
                (then (global.get $ONE_BIT))
                (else (i64.const 0)))
              (local.get $run_len))))
        (if (i32.gt_s (local.get $out_cnt) (i32.const 0))
          (then
            (local.set $prev_idx
              (i64.add (local.get $out_ptr)
                (i64.shl (i64.extend_i32_u (i32.sub (local.get $out_cnt) (i32.const 1))) (i64.const 3))))
            (local.set $prev (i64.load $wah_mem (local.get $prev_idx)))
            ;; Check if prev is a fill word with the same fill bit
            (if (i64.ne (i64.and (local.get $prev) (global.get $FILL_BIT)) (i64.const 0))
              (then
                (if (i64.eq
                      (i64.and (local.get $prev) (global.get $ONE_BIT))
                      (i64.and (local.get $word) (global.get $ONE_BIT)))
                  (then
                    (i64.store $wah_mem (local.get $prev_idx)
                      (i64.add (local.get $prev) (local.get $run_len)))
                    (return (local.get $out_cnt))
                  )
                )
              )
            )
          )
        )
        (i64.store $wah_mem
          (i64.add (local.get $out_ptr) (i64.shl (i64.extend_i32_u (local.get $out_cnt)) (i64.const 3)))
          (local.get $word))
        (return (i32.add (local.get $out_cnt) (i32.const 1)))
      )
    )

    ;; Literal word (run_len is 1 when mixed)
    (i64.store $wah_mem
      (i64.add (local.get $out_ptr) (i64.shl (i64.extend_i32_u (local.get $out_cnt)) (i64.const 3)))
      (local.get $bits63))
    (i32.add (local.get $out_cnt) (i32.const 1))
  )

  ;; Tail-recursive WAH-63 lockstep bitwise AND/OR/XOR over $wah_mem (memory64 + tail-call)
  (func $wah_step
    (param $a_ptr i64) (param $a_rem i32) (param $a_cur i64) (param $a_run i64) (param $a_is_fill i32)
    (param $b_ptr i64) (param $b_rem i32) (param $b_cur i64) (param $b_run i64) (param $b_is_fill i32)
    (param $out_ptr i64) (param $out_cnt i32) (param $op i32)
    (result i32)
    (local $w i64)
    (local $take i64)
    (local $res63 i64)

    (if (i64.eqz (local.get $a_run))
      (then
        (if (i32.eqz (local.get $a_rem))
          (then (return (local.get $out_cnt)))
        )
        (local.set $w (i64.load $wah_mem (local.get $a_ptr)))
        (local.set $a_ptr (i64.add (local.get $a_ptr) (i64.const 8)))
        (local.set $a_rem (i32.sub (local.get $a_rem) (i32.const 1)))
        (if (i64.ne (i64.and (local.get $w) (global.get $FILL_BIT)) (i64.const 0))
          (then
            (local.set $a_is_fill (i32.const 1))
            (local.set $a_run (i64.and (local.get $w) (global.get $LEN_MASK)))
            (local.set $a_cur
              (if (result i64) (i64.ne (i64.and (local.get $w) (global.get $ONE_BIT)) (i64.const 0))
                (then (global.get $LIT_MASK))
                (else (i64.const 0))))
          )
          (else
            (local.set $a_is_fill (i32.const 0))
            (local.set $a_run (i64.const 1))
            (local.set $a_cur (local.get $w))
          )
        )
      )
    )

    (if (i64.eqz (local.get $b_run))
      (then
        (if (i32.eqz (local.get $b_rem))
          (then (return (local.get $out_cnt)))
        )
        (local.set $w (i64.load $wah_mem (local.get $b_ptr)))
        (local.set $b_ptr (i64.add (local.get $b_ptr) (i64.const 8)))
        (local.set $b_rem (i32.sub (local.get $b_rem) (i32.const 1)))
        (if (i64.ne (i64.and (local.get $w) (global.get $FILL_BIT)) (i64.const 0))
          (then
            (local.set $b_is_fill (i32.const 1))
            (local.set $b_run (i64.and (local.get $w) (global.get $LEN_MASK)))
            (local.set $b_cur
              (if (result i64) (i64.ne (i64.and (local.get $w) (global.get $ONE_BIT)) (i64.const 0))
                (then (global.get $LIT_MASK))
                (else (i64.const 0))))
          )
          (else
            (local.set $b_is_fill (i32.const 0))
            (local.set $b_run (i64.const 1))
            (local.set $b_cur (local.get $w))
          )
        )
      )
    )

    (local.set $take
      (if (result i64) (i64.lt_u (local.get $a_run) (local.get $b_run))
        (then (local.get $a_run))
        (else (local.get $b_run))))
    (local.set $res63 (call $combine63 (local.get $a_cur) (local.get $b_cur) (local.get $op)))
    (local.set $out_cnt
      (call $emit_run (local.get $out_ptr) (local.get $out_cnt) (local.get $res63) (local.get $take)))

    (return_call $wah_step
      (local.get $a_ptr) (local.get $a_rem) (local.get $a_cur) (i64.sub (local.get $a_run) (local.get $take)) (local.get $a_is_fill)
      (local.get $b_ptr) (local.get $b_rem) (local.get $b_cur) (i64.sub (local.get $b_run) (local.get $take)) (local.get $b_is_fill)
      (local.get $out_ptr) (local.get $out_cnt) (local.get $op))
  )

  (func (export "wah64_tail_binop")
    (param $a64 i64) (param $a_words i32) (param $b64 i64) (param $b_words i32) (param $out64 i64) (param $op i32)
    (result i32)
    (return_call $wah_step
      (local.get $a64) (local.get $a_words) (i64.const 0) (i64.const 0) (i32.const 0)
      (local.get $b64) (local.get $b_words) (i64.const 0) (i64.const 0) (i32.const 0)
      (local.get $out64) (i32.const 0) (local.get $op))
  )
)
