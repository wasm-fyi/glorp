(module
  (import "env" "memory" (memory $mem 1))

  ;; Extended-const seed combining prime layout constants
  (global $hint_seed i32
    (i32.add
      (i32.mul (i32.const 1024) (i32.const 64))
      (i32.const 0x9e3779b9)))

  (func (export "wat_extconst_seed") (result i32)
    (global.get $hint_seed))

  ;; Branch-hinted fast ASCII prefix scanner:
  ;; Hot path expects 1-byte ASCII (< 0x80) with branch_hint 0x01;
  ;; Cold exit on first multi-byte (>= 0x80) byte with branch_hint 0x00.
  (func (export "wat_hinted_ascii_prefix_len") (param $ptr i32) (param $len i32) (result i32)
    (local $i i32)
    (local $b i32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $b (i32.load8_u (i32.add (local.get $ptr) (local.get $i))))
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_u (local.get $b) (i32.const 128)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $lp)
      )
    )
    (local.get $i)
  )

  ;; Branch-hinted 1-byte varint fast-path accumulator:
  ;; Expects 1-byte varints (< 0x80) as hot path (0x01), cold-skips multi-byte continuations (0x00).
  (func (export "wat_hinted_fast_varint_sum") (param $ptr i32) (param $len i32) (result i32)
    (local $i i32)
    (local $b i32)
    (local $acc i32)
    (local.set $i (i32.const 0))
    (local.set $acc (i32.const 0))
    (block $done
      (loop $lp
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $b (i32.load8_u (i32.add (local.get $ptr) (local.get $i))))
        (i32.lt_u (local.get $b) (i32.const 128))
        (@metadata.code.branch_hint "\01")
        (if
          (then
            (local.set $acc (i32.add (local.get $acc) (local.get $b)))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
          )
          (else
            ;; Cold multi-byte skip loop
            (block $skip_done
              (loop $skip
                (local.set $i (i32.add (local.get $i) (i32.const 1)))
                (@metadata.code.branch_hint "\00")
                (br_if $skip_done (i32.ge_u (local.get $i) (local.get $len)))
                (local.set $b (i32.load8_u (i32.add (local.get $ptr) (local.get $i))))
                (@metadata.code.branch_hint "\01")
                (br_if $skip_done (i32.lt_u (local.get $b) (i32.const 128)))
                (br $skip)
              )
            )
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
          )
        )
        (@metadata.code.branch_hint "\01")
        (br $lp)
      )
    )
    (local.get $acc)
  )
)
