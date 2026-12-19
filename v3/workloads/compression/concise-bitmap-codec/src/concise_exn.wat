(module
  (import "env" "memory" (memory $mem 1))

  ;; Wasm 3.0 extended-const constants (only add/sub/mul allowed in const exprs)
  (global $concise_lit_mask i32 (i32.sub (i32.mul (i32.const 32768) (i32.const 65536)) (i32.const 1)))
  (global $concise_fill_max i32 (i32.sub (i32.mul (i32.const 4096) (i32.const 8192)) (i32.const 1)))

  ;; Wasm 3.0 Exception Tags for CONCISE frame corruption / overflow
  (tag $tag_corrupt_word (param i32 i32)) ;; (word_idx, raw_word)
  (tag $tag_span_overrun (param i32))     ;; (decoded_words)

  (func $validate_inner (param $ptr i32) (param $len i32) (param $max_words i32) (result i32)
    (local $i i32)
    (local $w i32)
    (local $acc_words i32)
    (local $cnt i32)
    (local $hash i32)

    (local.set $i (i32.const 0))
    (local.set $acc_words (i32.const 0))
    (local.set $hash (i32.const 216613626))

    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $w (i32.load $mem (i32.add (local.get $ptr) (i32.shl (local.get $i) (i32.const 2)))))

        ;; Mix into rolling digest
        (local.set $hash
          (i32.mul
            (i32.xor (local.get $hash) (local.get $w))
            (i32.const 16777619)))

        ;; Bit 31 == 1 => literal word (1 block); bit 31 == 0 => fill word (count + 1 blocks)
        (if (i32.and (local.get $w) (i32.const 0x80000000))
          (then
            (local.set $acc_words (i32.add (local.get $acc_words) (i32.const 1)))
          )
          (else
            (local.set $cnt (i32.and (local.get $w) (global.get $concise_fill_max)))
            ;; Reject absurdly huge fill word or invalid reserved sentinel (0x7FFFFFFF)
            (if (i32.eq (i32.and (local.get $w) (global.get $concise_lit_mask)) (global.get $concise_lit_mask))
              (then
                (throw $tag_corrupt_word (local.get $i) (local.get $w))
              )
            )
            (local.set $acc_words (i32.add (local.get $acc_words) (i32.add (local.get $cnt) (i32.const 1))))
          )
        )

        (if (i32.gt_u (local.get $acc_words) (local.get $max_words))
          (then
            (throw $tag_span_overrun (local.get $acc_words))
          )
        )

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $hash)
  )

  ;; Guarded entry point using Wasm 3.0 try_table + catch
  ;; Returns >= 0 (masked 31-bit hash) on valid stream, or negative error code on caught exception
  (func (export "concise_guard_stream") (param $ptr i32) (param $len i32) (param $max_words i32) (result i32)
    (local $idx i32)
    (local $word i32)
    (local $over i32)

    (block $on_overrun (result i32)
      (block $on_corrupt (result i32 i32)
        (try_table
          (catch $tag_corrupt_word $on_corrupt)
          (catch $tag_span_overrun $on_overrun)
          (return
            (i32.and
              (call $validate_inner (local.get $ptr) (local.get $len) (local.get $max_words))
              (global.get $concise_lit_mask)))
        )
      )
      ;; Caught $tag_corrupt_word (idx, word)
      (local.set $word)
      (local.set $idx)
      (return (i32.sub (i32.const -1000) (i32.xor (local.get $idx) (i32.and (local.get $word) (i32.const 0xFF)))))
    )
    ;; Caught $tag_span_overrun (decoded_words)
    (local.set $over)
    (i32.sub (i32.const -200000) (local.get $over))
  )
)
