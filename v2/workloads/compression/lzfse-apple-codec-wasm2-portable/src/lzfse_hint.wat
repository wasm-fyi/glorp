(module
  (import "main" "memory" (memory $m0 1))

  ;; Branch-hinted FSE bit-stream decoder step & LZVN match-extension scan
  ;; BitReader state in memory: +0: u64 accum, +8: u32 nbits, +12: u32 byte_pos, +16: u32 byte_len, +20: u32 buf_ptr
  (func (export "fse_hint_refill_lsb") (param $br i32)
    (local $nbits i32)
    (local $pos i32)
    (local $len i32)
    (local $buf i32)
    (local $acc i64)
    (local $b i64)

    (local.set $nbits (i32.load $m0 (i32.add (local.get $br) (i32.const 8))))
    ;; Fast path: already >= 24 bits in accumulator (likely)
    (@metadata.code.branch_hint "\01")
    (if (i32.ge_u (local.get $nbits) (i32.const 24))
      (then (return))
    )

    (local.set $acc (i64.load $m0 (local.get $br)))
    (local.set $pos (i32.load $m0 (i32.add (local.get $br) (i32.const 12))))
    (local.set $len (i32.load $m0 (i32.add (local.get $br) (i32.const 16))))
    (local.set $buf (i32.load $m0 (i32.add (local.get $br) (i32.const 20))))

    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $nbits) (i32.const 32)))
        (@metadata.code.branch_hint "\01")
        (if (i32.lt_u (local.get $pos) (local.get $len))
          (then
            (local.set $b (i64.load8_u $m0 (i32.add (local.get $buf) (local.get $pos))))
            (local.set $acc (i64.or (local.get $acc) (i64.shl (local.get $b) (i64.extend_i32_u (local.get $nbits)))))
            (local.set $pos (i32.add (local.get $pos) (i32.const 1)))
          )
        )
        (local.set $nbits (i32.add (local.get $nbits) (i32.const 8)))
        (br $lp)
      )
    )

    (i64.store $m0 (local.get $br) (local.get $acc))
    (i32.store $m0 (i32.add (local.get $br) (i32.const 8)) (local.get $nbits))
    (i32.store $m0 (i32.add (local.get $br) (i32.const 12)) (local.get $pos))
  )

  ;; Branch-hinted LZVN match extension counter
  (func (export "lzvn_hint_match_len") (param $a i32) (param $b i32) (param $max_len i32) (result i32)
    (local $m i32)
    (local.set $m (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $m) (local.get $max_len)))
        (@metadata.code.branch_hint "\00")
        (if (i32.ne
              (i32.load8_u $m0 (i32.add (local.get $a) (local.get $m)))
              (i32.load8_u $m0 (i32.add (local.get $b) (local.get $m))))
          (then (return (local.get $m)))
        )
        (local.set $m (i32.add (local.get $m) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $m)
  )
)
