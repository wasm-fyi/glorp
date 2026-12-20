(module
  (import "main" "memory" (memory $m0 1))

  ;; State struct in memory (16 bytes):
  ;;   +0: u32 low
  ;;   +4: u32 high
  ;;   +8: u32 code (decoder only)
  ;;   +12: u32 cursor (byte position in buffer)

  ;; Tail-recursive encoder renormalization with Wasm 3.0 branch-hinting & return_call
  ;; Returns updated cursor.
  (func $rc_renorm_enc_tail (export "rc_renorm_enc_hinted")
    (param $st i32) (param $buf i32) (param $low i32) (param $high i32) (param $pos i32)
    (result i32)
    ;; Fast-path: top byte differs -> no renormalization needed (likely ~75% of bits)
    (@metadata.code.branch_hint "\01")
    (if (i32.ne (i32.and (i32.xor (local.get $low) (local.get $high)) (i32.const 0xFF000000)) (i32.const 0))
      (then
        (i32.store $m0 (local.get $st) (local.get $low))
        (i32.store $m0 (i32.add (local.get $st) (i32.const 4)) (local.get $high))
        (i32.store $m0 (i32.add (local.get $st) (i32.const 12)) (local.get $pos))
        (return (local.get $pos))
      )
    )
    ;; Emit MSB of low and shift 8 bits
    (i32.store8 $m0 (i32.add (local.get $buf) (local.get $pos)) (i32.shr_u (local.get $low) (i32.const 24)))
    (return_call $rc_renorm_enc_tail
      (local.get $st)
      (local.get $buf)
      (i32.shl (local.get $low) (i32.const 8))
      (i32.or (i32.shl (local.get $high) (i32.const 8)) (i32.const 0xFF))
      (i32.add (local.get $pos) (i32.const 1))
    )
  )

  ;; Tail-recursive decoder renormalization with Wasm 3.0 branch-hinting & return_call
  (func $rc_renorm_dec_tail (export "rc_renorm_dec_hinted")
    (param $st i32) (param $buf i32) (param $len i32)
    (param $low i32) (param $high i32) (param $code i32) (param $pos i32)
    (result i32)
    (local $next_b i32)
    (@metadata.code.branch_hint "\01")
    (if (i32.ne (i32.and (i32.xor (local.get $low) (local.get $high)) (i32.const 0xFF000000)) (i32.const 0))
      (then
        (i32.store $m0 (local.get $st) (local.get $low))
        (i32.store $m0 (i32.add (local.get $st) (i32.const 4)) (local.get $high))
        (i32.store $m0 (i32.add (local.get $st) (i32.const 8)) (local.get $code))
        (i32.store $m0 (i32.add (local.get $st) (i32.const 12)) (local.get $pos))
        (return (local.get $pos))
      )
    )
    (@metadata.code.branch_hint "\01")
    (if (i32.lt_u (local.get $pos) (local.get $len))
      (then (local.set $next_b (i32.load8_u $m0 (i32.add (local.get $buf) (local.get $pos)))))
      (else (local.set $next_b (i32.const 0)))
    )
    (return_call $rc_renorm_dec_tail
      (local.get $st)
      (local.get $buf)
      (local.get $len)
      (i32.shl (local.get $low) (i32.const 8))
      (i32.or (i32.shl (local.get $high) (i32.const 8)) (i32.const 0xFF))
      (i32.or (i32.shl (local.get $code) (i32.const 8)) (local.get $next_b))
      (i32.add (local.get $pos) (i32.const 1))
    )
  )
)
