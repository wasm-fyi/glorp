(module
  (import "env" "memory" (memory $mem0 1))

  ;; Branch-hinted SIMD clipped-crest fast scanner.
  ;; Scans float32 samples in mem0[ptr + i*4] starting at `start` up to `n`,
  ;; returning the first index >= start whose magnitude >= thresh, or `n`.
  ;; Most audio blocks are unclipped, so the unclipped loop continuation is hinted taken (\01).
  (func (export "clip_scan_4x_hinted") (param $ptr i32) (param $start i32) (param $n i32) (param $thresh f32) (result i32)
    (local $i i32)
    (local $vthresh v128)
    (local $vec v128)
    (local $abs_v v128)
    (local $cmp v128)
    (local $mask i32)
    (local $s f32)

    (local.set $i (local.get $start))
    (local.set $vthresh (f32x4.splat (local.get $thresh)))

    (block $found_4x
      (loop $lp4
        (br_if $found_4x (i32.gt_s (i32.add (local.get $i) (i32.const 4)) (local.get $n)))
        (local.set $vec (v128.load (i32.add (local.get $ptr) (i32.shl (local.get $i) (i32.const 2)))))
        (local.set $abs_v (f32x4.abs (local.get $vec)))
        (local.set $cmp (f32x4.ge (local.get $abs_v) (local.get $vthresh)))
        (local.set $mask (i32x4.bitmask (local.get $cmp)))
        ;; Rarely clipped -> branch hint "\00" on hitting a clipped sample
        (@metadata.code.branch_hint "\00")
        (if (i32.ne (local.get $mask) (i32.const 0))
          (then
            (return (i32.add (local.get $i) (i32.ctz (local.get $mask))))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 4)))
        (@metadata.code.branch_hint "\01")
        (br $lp4)
      )
    )

    ;; Scalar tail
    (block $done
      (loop $lp1
        (br_if $done (i32.ge_s (local.get $i) (local.get $n)))
        (local.set $s (f32.abs (f32.load (i32.add (local.get $ptr) (i32.shl (local.get $i) (i32.const 2))))))
        (@metadata.code.branch_hint "\00")
        (if (f32.ge (local.get $s) (local.get $thresh))
          (then (return (local.get $i)))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp1)
      )
    )

    (local.get $n)
  )
)
