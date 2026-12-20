(module
  (import "env" "memory" (memory $m0 1))

  ;; Wasm 3.0 extended-const constants for Q24 CDF normalization & histogram bins
  (global $NUM_BINS i32 (i32.const 256))
  (global $MAX_BIN i32 (i32.sub (i32.const 256) (i32.const 1)))
  (global $Q24_ONE i32 (i32.mul (i32.const 65536) (i32.const 256)))

  ;; Tail-recursive + branch-hinted monotonic histogram CDF matching solver:
  ;; Maps each bin i in [0..255] from src_cdf[i] to smallest j >= prev_j where tgt_cdf[j] >= src_cdf[i].
  (func $cdf_match_tail
    (param $src_cdf_ptr i32)
    (param $tgt_cdf_ptr i32)
    (param $lut_ptr i32)
    (param $i i32)
    (param $j i32)
    (local $sv i32)
    (local $tv i32)
    (local $prev_tv i32)
    (local $mapped i32)

    (@metadata.code.branch_hint "\00")
    (if (i32.ge_s (local.get $i) (global.get $NUM_BINS))
      (then (return))
    )

    (local.set $sv (i32.load (i32.add (local.get $src_cdf_ptr) (i32.shl (local.get $i) (i32.const 2)))))

    ;; Advance monotonic target index j while tgt_cdf[j] < src_cdf[i]
    (block $found
      (loop $scan
        (@metadata.code.branch_hint "\00")
        (if (i32.ge_s (local.get $j) (global.get $MAX_BIN))
          (then (br $found))
        )
        (local.set $tv (i32.load (i32.add (local.get $tgt_cdf_ptr) (i32.shl (local.get $j) (i32.const 2)))))
        (i32.lt_s (local.get $tv) (local.get $sv))
        (@metadata.code.branch_hint "\01")
        (if
          (then
            (local.set $j (i32.add (local.get $j) (i32.const 1)))
            (br $scan)
          )
        )
      )
    )

    ;; Nearest-neighbor tie-break between j-1 and j for smoother luma quantization
    (local.set $mapped (local.get $j))
    (@metadata.code.branch_hint "\01")
    (if (i32.gt_s (local.get $j) (i32.const 0))
      (then
        (local.set $tv (i32.load (i32.add (local.get $tgt_cdf_ptr) (i32.shl (local.get $j) (i32.const 2)))))
        (local.set $prev_tv (i32.load (i32.add (local.get $tgt_cdf_ptr) (i32.shl (i32.sub (local.get $j) (i32.const 1)) (i32.const 2)))))
        (if (i32.lt_s (i32.sub (local.get $sv) (local.get $prev_tv)) (i32.sub (local.get $tv) (local.get $sv)))
          (then
            (local.set $mapped (i32.sub (local.get $j) (i32.const 1)))
          )
        )
      )
    )

    (i32.store8 (i32.add (local.get $lut_ptr) (local.get $i)) (local.get $mapped))

    (return_call $cdf_match_tail
      (local.get $src_cdf_ptr)
      (local.get $tgt_cdf_ptr)
      (local.get $lut_ptr)
      (i32.add (local.get $i) (i32.const 1))
      (local.get $j))
  )

  (func (export "deflicker_cdf_match_tail")
    (param $src_cdf_ptr i32)
    (param $tgt_cdf_ptr i32)
    (param $lut_ptr i32)
    (return_call $cdf_match_tail
      (local.get $src_cdf_ptr)
      (local.get $tgt_cdf_ptr)
      (local.get $lut_ptr)
      (i32.const 0)
      (i32.const 0))
  )

  ;; Tail-recursive chunked luma remapper with branch-hinted midtone blend check
  (func $remap_chunk_tail
    (param $y_ptr i32)
    (param $lut_ptr i32)
    (param $idx i32)
    (param $n i32)
    (param $blend_q8 i32)
    (param $sum_acc i64)
    (result i64)
    (local $end i32)
    (local $orig i32)
    (local $mapped i32)
    (local $out i32)

    (@metadata.code.branch_hint "\00")
    (if (i32.ge_s (local.get $idx) (local.get $n))
      (then (return (local.get $sum_acc)))
    )

    (local.set $end (i32.add (local.get $idx) (i32.const 128)))
    (@metadata.code.branch_hint "\00")
    (if (i32.gt_s (local.get $end) (local.get $n))
      (then (local.set $end (local.get $n)))
    )

    (block $done
      (loop $lp
        (local.set $orig (i32.load8_u (i32.add (local.get $y_ptr) (local.get $idx))))
        (local.set $mapped (i32.load8_u (i32.add (local.get $lut_ptr) (local.get $orig))))
        (local.set $out
          (i32.shr_s
            (i32.add
              (i32.add
                (i32.mul (local.get $mapped) (local.get $blend_q8))
                (i32.mul (local.get $orig) (i32.sub (i32.const 256) (local.get $blend_q8))))
              (i32.const 128))
            (i32.const 8)))

        ;; Hint: non-clipped midtones are overwhelmingly common
        (i32.and (i32.ge_s (local.get $out) (i32.const 0)) (i32.le_s (local.get $out) (i32.const 255)))
        (@metadata.code.branch_hint "\01")
        (if
          (then)
          (else
            (local.set $out
              (select (i32.const 0) (i32.const 255) (i32.lt_s (local.get $out) (i32.const 0))))
          )
        )

        (i32.store8 (i32.add (local.get $y_ptr) (local.get $idx)) (local.get $out))
        (local.set $sum_acc (i64.add (local.get $sum_acc) (i64.extend_i32_u (local.get $out))))

        (local.set $idx (i32.add (local.get $idx) (i32.const 1)))
        (i32.lt_s (local.get $idx) (local.get $end))
        (@metadata.code.branch_hint "\01")
        (br_if $lp)
      )
    )

    (return_call $remap_chunk_tail
      (local.get $y_ptr)
      (local.get $lut_ptr)
      (local.get $idx)
      (local.get $n)
      (local.get $blend_q8)
      (local.get $sum_acc))
  )

  (func (export "deflicker_remap_frame_tail")
    (param $y_ptr i32)
    (param $lut_ptr i32)
    (param $n i32)
    (param $blend_q8 i32)
    (result i64)
    (return_call $remap_chunk_tail
      (local.get $y_ptr)
      (local.get $lut_ptr)
      (i32.const 0)
      (local.get $n)
      (local.get $blend_q8)
      (i64.const 0))
  )
)
