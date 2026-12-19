(module
  (import "env" "memory" (memory $m0 1))

  ;; Tail-recursive branch-hinted 3-wise Binary Fuse Filter O(1) batch prober.
  ;; Each entry at $q_ptr + idx*16 is [h0: i32, h1: i32, h2: i32, expected_fp: i32].
  ;; Most CDN keys are NOT revoked, so match is hinted unlikely ("\00").
  (func $probe_batch_rec
    (param $fp_ptr i32) (param $q_ptr i32) (param $idx i32) (param $n i32) (param $hits i32)
    (result i32)
    (local $base i32)
    (local $h0 i32) (local $h1 i32) (local $h2 i32)
    (local $exp_fp i32)
    (local $got_fp i32)

    (@metadata.code.branch_hint "\00")
    (if (i32.ge_u (local.get $idx) (local.get $n))
      (then (return (local.get $hits)))
    )

    (local.set $base (i32.add (local.get $q_ptr) (i32.shl (local.get $idx) (i32.const 4))))
    (local.set $h0 (i32.load $m0 (local.get $base)))
    (local.set $h1 (i32.load $m0 (i32.add (local.get $base) (i32.const 4))))
    (local.set $h2 (i32.load $m0 (i32.add (local.get $base) (i32.const 8))))
    (local.set $exp_fp (i32.load $m0 (i32.add (local.get $base) (i32.const 12))))

    (local.set $got_fp
      (i32.xor
        (i32.load8_u $m0 (i32.add (local.get $fp_ptr) (local.get $h0)))
        (i32.xor
          (i32.load8_u $m0 (i32.add (local.get $fp_ptr) (local.get $h1)))
          (i32.load8_u $m0 (i32.add (local.get $fp_ptr) (local.get $h2))))))

    (@metadata.code.branch_hint "\00")
    (if (i32.eq (local.get $got_fp) (local.get $exp_fp))
      (then
        (return_call $probe_batch_rec
          (local.get $fp_ptr)
          (local.get $q_ptr)
          (i32.add (local.get $idx) (i32.const 1))
          (local.get $n)
          (i32.add (local.get $hits) (i32.const 1)))
      )
    )
    (return_call $probe_batch_rec
      (local.get $fp_ptr)
      (local.get $q_ptr)
      (i32.add (local.get $idx) (i32.const 1))
      (local.get $n)
      (local.get $hits))
  )

  (func (export "fuse_probe_batch_bh")
    (param $fp_ptr i32) (param $q_ptr i32) (param $n i32) (result i32)
    (return_call $probe_batch_rec
      (local.get $fp_ptr) (local.get $q_ptr) (i32.const 0) (local.get $n) (i32.const 0))
  )
)
