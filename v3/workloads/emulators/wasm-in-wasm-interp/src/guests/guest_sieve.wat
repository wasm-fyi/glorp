;; Guest Wasm 1.0 Module 1: Sieve of Eratosthenes + Prime Table Checksum
(module
  (memory 1)
  (global $prime_acc (mut i32) (i32.const 0))

  (func (export "run") (result i32)
    (local $n i32)
    (local $i i32)
    (local $j i32)
    (local $cnt i32)
    (local $sum i32)

    (local.set $n (i32.const 600))
    (global.set $prime_acc (i32.const 2166136261))

    ;; Initialize sieve flags[0..n-1] = 1
    (local.set $i (i32.const 2))
    (block $init_done
      (loop $init_lp
        (br_if $init_done (i32.ge_s (local.get $i) (local.get $n)))
        (i32.store8 (local.get $i) (i32.const 1))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $init_lp)
      )
    )

    ;; Cross off composites
    (local.set $i (i32.const 2))
    (block $outer_done
      (loop $outer_lp
        (br_if $outer_done (i32.gt_s (i32.mul (local.get $i) (local.get $i)) (local.get $n)))
        (if (i32.load8_u (local.get $i))
          (then
            (local.set $j (i32.mul (local.get $i) (local.get $i)))
            (block $inner_done
              (loop $inner_lp
                (br_if $inner_done (i32.ge_s (local.get $j) (local.get $n)))
                (i32.store8 (local.get $j) (i32.const 0))
                (local.set $j (i32.add (local.get $j) (local.get $i)))
                (br $inner_lp)
              )
            )
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $outer_lp)
      )
    )

    ;; Collect primes into word table at offset 1024 and fold FNV-1a in global
    (local.set $cnt (i32.const 0))
    (local.set $i (i32.const 2))
    (block $col_done
      (loop $col_lp
        (br_if $col_done (i32.ge_s (local.get $i) (local.get $n)))
        (if (i32.load8_u (local.get $i))
          (then
            (i32.store
              (i32.add (i32.const 1024) (i32.shl (local.get $cnt) (i32.const 2)))
              (local.get $i)
            )
            (global.set $prime_acc
              (i32.mul
                (i32.xor (global.get $prime_acc) (local.get $i))
                (i32.const 16777619)
              )
            )
            (local.set $cnt (i32.add (local.get $cnt) (i32.const 1)))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $col_lp)
      )
    )

    ;; Read back stored prime table and compute alternating sum with select
    (local.set $sum (i32.const 0))
    (local.set $i (i32.const 0))
    (block $rd_done
      (loop $rd_lp
        (br_if $rd_done (i32.ge_s (local.get $i) (local.get $cnt)))
        (local.set $j
          (i32.load (i32.add (i32.const 1024) (i32.shl (local.get $i) (i32.const 2))))
        )
        (local.set $sum
          (i32.add
            (local.get $sum)
            (select
              (local.get $j)
              (i32.sub (i32.const 0) (local.get $j))
              (i32.and (local.get $i) (i32.const 1))
            )
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $rd_lp)
      )
    )

    (i32.xor (global.get $prime_acc) (i32.add (local.get $sum) (i32.shl (local.get $cnt) (i32.const 16))))
  )
)
