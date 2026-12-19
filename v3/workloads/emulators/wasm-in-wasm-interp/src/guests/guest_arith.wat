;; Guest Wasm 1.0 Module 0: Recursive Fibonacci + Euclidean GCD + Modular Exponentiation
(module
  (func $fib (param $n i32) (result i32)
    (if (i32.le_s (local.get $n) (i32.const 1))
      (then (return (local.get $n)))
    )
    (i32.add
      (call $fib (i32.sub (local.get $n) (i32.const 1)))
      (call $fib (i32.sub (local.get $n) (i32.const 2)))
    )
  )

  (func $gcd (param $a i32) (param $b i32) (result i32)
    (local $t i32)
    (block $done
      (loop $again
        (br_if $done (i32.eqz (local.get $b)))
        (local.set $t (i32.rem_u (local.get $a) (local.get $b)))
        (local.set $a (local.get $b))
        (local.set $b (local.get $t))
        (br $again)
      )
    )
    (local.get $a)
  )

  (func $modpow (param $base i32) (param $exp i32) (param $mod i32) (result i32)
    (local $res i32)
    (local.set $res (i32.const 1))
    (local.set $base (i32.rem_u (local.get $base) (local.get $mod)))
    (block $done
      (loop $loop
        (br_if $done (i32.eqz (local.get $exp)))
        (if (i32.and (local.get $exp) (i32.const 1))
          (then
            (local.set $res
              (i32.rem_u (i32.mul (local.get $res) (local.get $base)) (local.get $mod))
            )
          )
        )
        (local.set $base
          (i32.rem_u (i32.mul (local.get $base) (local.get $base)) (local.get $mod))
        )
        (local.set $exp (i32.shr_u (local.get $exp) (i32.const 1)))
        (br $loop)
      )
    )
    (local.get $res)
  )

  (func (export "run") (result i32)
    (local $acc i32)
    (local $i i32)
    (local $g i32)
    (local $p i32)

    ;; Recursive fib(17) = 1597
    (local.set $acc (call $fib (i32.const 17)))

    ;; 24 iterations of GCD + modpow + bitops
    (local.set $i (i32.const 1))
    (block $end
      (loop $lp
        (br_if $end (i32.gt_s (local.get $i) (i32.const 24)))
        (local.set $g
          (call $gcd
            (i32.add (i32.mul (local.get $i) (i32.const 273)) (i32.const 42))
            (i32.add (i32.mul (local.get $i) (i32.const 91)) (i32.const 18))
          )
        )
        (local.set $p
          (call $modpow
            (i32.add (local.get $i) (i32.const 5))
            (i32.add (i32.mul (local.get $i) (i32.const 7)) (i32.const 3))
            (i32.const 997)
          )
        )
        (local.set $acc
          (i32.xor
            (i32.rotl (local.get $acc) (i32.const 5))
            (i32.add
              (i32.mul (local.get $p) (i32.const 31))
              (i32.add
                (local.get $g)
                (i32.add (i32.popcnt (local.get $p)) (i32.clz (local.get $g)))
              )
            )
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $acc)
  )
)
