(module
  (import "main" "memory" (memory $mem0 1))
  ;; Auxiliary memory 1: stores interval proof records (lo_i32, hi_i32, buf_len_i32, flags_i32)
  (memory $iv_mem 2)

  ;; Extended-const global expressions computing auxiliary memory offsets
  (global $REC_BASE i32 (i32.add (i32.const 256) (i32.mul (i32.const 16) (i32.const 16))))
  (global $BITSET_BASE i32 (i32.add (i32.const 512) (i32.mul (i32.const 512) (i32.const 16))))

  (data (memory $iv_mem) (offset (i32.add (i32.const 64) (i32.mul (i32.const 4) (i32.const 8)))) "\01\02\03\04\05\06\07\08")

  (func (export "mm_reset")
    (memory.fill $iv_mem (i32.const 0) (i32.const 0) (i32.const 32768))
  )

  ;; Record interval proof [lo, hi] against buf_len into auxiliary memory $iv_mem
  (func (export "mm_record_proof")
    (param $idx i32) (param $lo i32) (param $hi i32) (param $buf_len i32) (param $elided i32)
    (local $addr i32)
    (local.set $addr (i32.add (global.get $REC_BASE) (i32.shl (local.get $idx) (i32.const 4))))
    (i32.store $iv_mem (local.get $addr) (local.get $lo))
    (i32.store $iv_mem (i32.add (local.get $addr) (i32.const 4)) (local.get $hi))
    (i32.store $iv_mem (i32.add (local.get $addr) (i32.const 8)) (local.get $buf_len))
    (i32.store $iv_mem (i32.add (local.get $addr) (i32.const 12)) (local.get $elided))
    (if (local.get $elided)
      (then
        (i32.store8 $iv_mem
          (i32.add (global.get $BITSET_BASE) (local.get $idx))
          (i32.const 1)
        )
      )
    )
  )

  ;; Verify all recorded proofs in $iv_mem and return packed digest
  (func (export "mm_verify_all") (param $count i32) (result i64)
    (local $i i32)
    (local $addr i32)
    (local $lo i32)
    (local $hi i32)
    (local $len i32)
    (local $elided i32)
    (local $acc i64)
    (local $n_elided i64)
    (local.set $acc (i64.const 0x243f6a8885a308d3))
    (local.set $n_elided (i64.const 0))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $count)))
        (local.set $addr (i32.add (global.get $REC_BASE) (i32.shl (local.get $i) (i32.const 4))))
        (local.set $lo (i32.load $iv_mem (local.get $addr)))
        (local.set $hi (i32.load $iv_mem (i32.add (local.get $addr) (i32.const 4))))
        (local.set $len (i32.load $iv_mem (i32.add (local.get $addr) (i32.const 8))))
        (local.set $elided (i32.load $iv_mem (i32.add (local.get $addr) (i32.const 12))))
        (if (local.get $elided)
          (then
            (if (i32.and (i32.ge_s (local.get $lo) (i32.const 0)) (i32.lt_s (local.get $hi) (local.get $len)))
              (then (local.set $n_elided (i64.add (local.get $n_elided) (i64.const 1))))
            )
          )
        )
        (local.set $acc (i64.mul (local.get $acc) (i64.const 1099511628211)))
        (local.set $acc
          (i64.xor
            (local.get $acc)
            (i64.extend_i32_u (i32.xor (i32.add (local.get $lo) (i32.mul (local.get $hi) (i32.const 31))) (i32.shl (local.get $elided) (i32.const 28))))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (i64.xor (local.get $acc) (i64.shl (local.get $n_elided) (i64.const 40)))
  )
)
