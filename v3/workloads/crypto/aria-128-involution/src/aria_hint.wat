(module
  (import "main" "memory" (memory $mem0 1))

  ;; Extended-const global expression (Wasm 3.0 extended-const)
  (global $aria_magic i32 (i32.add (i32.mul (i32.const 0x4152) (i32.const 65536)) (i32.const 0x4941)))

  ;; Branch-hinted 16-byte block XOR & PKCS#7 padding check on $mem0
  ;; Returns 1 if block is full 16 bytes (likely), 0 if partial block padded
  (func (export "aria_xor_block_hinted") (param $dst i32) (param $src i32) (param $rem i32) (result i32)
    (local $i i32)
    (local $pad i32)
    (@metadata.code.branch_hint "\01")
    (if (i32.ge_u (local.get $rem) (i32.const 16))
      (then
        ;; Full 16-byte aligned fast path
        (local.set $i (i32.const 0))
        (block $d1
          (loop $l1
            (br_if $d1 (i32.ge_u (local.get $i) (i32.const 16)))
            (i32.store8
              (i32.add (local.get $dst) (local.get $i))
              (i32.xor
                (i32.load8_u (i32.add (local.get $dst) (local.get $i)))
                (i32.load8_u (i32.add (local.get $src) (local.get $i)))))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $l1)
          )
        )
        (return (i32.const 1))
      )
    )
    ;; Partial tail block with PKCS#7 padding (unlikely path)
    (local.set $pad (i32.sub (i32.const 16) (local.get $rem)))
    (local.set $i (i32.const 0))
    (block $d2
      (loop $l2
        (br_if $d2 (i32.ge_u (local.get $i) (local.get $rem)))
        (i32.store8
          (i32.add (local.get $dst) (local.get $i))
          (i32.xor
            (i32.load8_u (i32.add (local.get $dst) (local.get $i)))
            (i32.load8_u (i32.add (local.get $src) (local.get $i)))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $l2)
      )
    )
    (block $d3
      (loop $l3
        (br_if $d3 (i32.ge_u (local.get $i) (i32.const 16)))
        (i32.store8
          (i32.add (local.get $dst) (local.get $i))
          (i32.xor
            (i32.load8_u (i32.add (local.get $dst) (local.get $i)))
            (local.get $pad)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $l3)
      )
    )
    (i32.const 0)
  )

  ;; Branch-hinted block equality verifier
  (func (export "aria_verify_equal_hinted") (param $a i32) (param $b i32) (param $len i32) (result i32)
    (local $i i32)
    (local $diff i32)
    (local.set $i (i32.const 0))
    (local.set $diff (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $diff
          (i32.or (local.get $diff)
            (i32.xor
              (i32.load8_u (i32.add (local.get $a) (local.get $i)))
              (i32.load8_u (i32.add (local.get $b) (local.get $i))))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (@metadata.code.branch_hint "\01")
    (if (result i32) (i32.eqz (local.get $diff))
      (then (global.get $aria_magic))
      (else (i32.const 0))
    )
  )
)
