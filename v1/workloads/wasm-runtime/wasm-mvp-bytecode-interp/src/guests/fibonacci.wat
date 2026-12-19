(module
  (memory (export "mem") 1 4)
  (global $calls (mut i32) (i32.const 0))
  (global $salt i64 (i64.const -7046029254386353131)) ;; 0x9e3779b97f4a7c15

  ;; Recursive Fibonacci counting total call invocations in a mutable global
  (func $fib_rec (export "fib_rec") (param $n i32) (result i32)
    (global.set $calls (i32.add (global.get $calls) (i32.const 1)))
    (if (i32.le_s (local.get $n) (i32.const 1))
      (then
        (return (local.get $n))
      )
    )
    (i32.add
      (call $fib_rec (i32.sub (local.get $n) (i32.const 1)))
      (call $fib_rec (i32.sub (local.get $n) (i32.const 2)))
    )
  )

  (func (export "get_calls") (result i32)
    (global.get $calls)
  )

  (func (export "reset_calls")
    (global.set $calls (i32.const 0))
  )

  ;; Iterative 64-bit Fibonacci: exact up to fib(92)
  (func $fib_iter_u64 (export "fib_iter_u64") (param $n i32) (result i64)
    (local $a i64)
    (local $b i64)
    (local $t i64)
    (local $i i32)
    (if (i32.le_s (local.get $n) (i32.const 0))
      (then (return (i64.const 0)))
    )
    (local.set $a (i64.const 0))
    (local.set $b (i64.const 1))
    (local.set $i (i32.const 1))
    (block $done
      (loop $step
        (br_if $done (i32.ge_s (local.get $i) (local.get $n)))
        (local.set $t (i64.add (local.get $a) (local.get $b)))
        (local.set $a (local.get $b))
        (local.set $b (local.get $t))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $step)
      )
    )
    (local.get $b)
  )

  ;; 2x2 Matrix exponentiation: F(n) mod m using binary exponentiation
  ;; Maintains matrix [[r00, r01], [r10, r11]] = I and base [[b00, b01], [b10, b11]] = [[1,1],[1,0]]
  (func (export "fib_matrix_mod") (param $n i64) (param $mod i64) (result i64)
    (local $r00 i64) (local $r01 i64) (local $r10 i64) (local $r11 i64)
    (local $b00 i64) (local $b01 i64) (local $b10 i64) (local $b11 i64)
    (local $t00 i64) (local $t01 i64) (local $t10 i64) (local $t11 i64)
    (if (i64.eqz (local.get $n))
      (then (return (i64.const 0)))
    )
    (local.set $r00 (i64.const 1))
    (local.set $r01 (i64.const 0))
    (local.set $r10 (i64.const 0))
    (local.set $r11 (i64.const 1))
    (local.set $b00 (i64.const 1))
    (local.set $b01 (i64.const 1))
    (local.set $b10 (i64.const 1))
    (local.set $b11 (i64.const 0))
    (block $done
      (loop $lp
        (br_if $done (i64.eqz (local.get $n)))
        (if (i64.ne (i64.and (local.get $n) (i64.const 1)) (i64.const 0))
          (then
            ;; R = R * B mod m
            (local.set $t00 (i64.rem_u (i64.add (i64.mul (local.get $r00) (local.get $b00)) (i64.mul (local.get $r01) (local.get $b10))) (local.get $mod)))
            (local.set $t01 (i64.rem_u (i64.add (i64.mul (local.get $r00) (local.get $b01)) (i64.mul (local.get $r01) (local.get $b11))) (local.get $mod)))
            (local.set $t10 (i64.rem_u (i64.add (i64.mul (local.get $r10) (local.get $b00)) (i64.mul (local.get $r11) (local.get $b10))) (local.get $mod)))
            (local.set $t11 (i64.rem_u (i64.add (i64.mul (local.get $r10) (local.get $b01)) (i64.mul (local.get $r11) (local.get $b11))) (local.get $mod)))
            (local.set $r00 (local.get $t00))
            (local.set $r01 (local.get $t01))
            (local.set $r10 (local.get $t10))
            (local.set $r11 (local.get $t11))
          )
        )
        ;; B = B * B mod m
        (local.set $t00 (i64.rem_u (i64.add (i64.mul (local.get $b00) (local.get $b00)) (i64.mul (local.get $b01) (local.get $b10))) (local.get $mod)))
        (local.set $t01 (i64.rem_u (i64.add (i64.mul (local.get $b00) (local.get $b01)) (i64.mul (local.get $b01) (local.get $b11))) (local.get $mod)))
        (local.set $t10 (i64.rem_u (i64.add (i64.mul (local.get $b10) (local.get $b00)) (i64.mul (local.get $b11) (local.get $b10))) (local.get $mod)))
        (local.set $t11 (i64.rem_u (i64.add (i64.mul (local.get $b10) (local.get $b01)) (i64.mul (local.get $b11) (local.get $b11))) (local.get $mod)))
        (local.set $b00 (local.get $t00))
        (local.set $b01 (local.get $t01))
        (local.set $b10 (local.get $t10))
        (local.set $b11 (local.get $t11))
        (local.set $n (i64.shr_u (local.get $n) (i64.const 1)))
        (br $lp)
      )
    )
    (local.get $r01)
  )

  ;; Top-down memoized Fibonacci stored in linear memory:
  ;; values at offset 0 (8 bytes each), seen flags at offset 4096 (1 byte each)
  (func $fib_memo_rec (param $n i32) (result i64)
    (local $v i64)
    (if (i32.le_s (local.get $n) (i32.const 1))
      (then (return (i64.extend_i32_s (local.get $n))))
    )
    (if (i32.ne (i32.load8_u (i32.add (i32.const 4096) (local.get $n))) (i32.const 0))
      (then
        (return (i64.load (i32.shl (local.get $n) (i32.const 3))))
      )
    )
    (local.set $v
      (i64.add
        (call $fib_memo_rec (i32.sub (local.get $n) (i32.const 1)))
        (call $fib_memo_rec (i32.sub (local.get $n) (i32.const 2)))
      )
    )
    (i64.store (i32.shl (local.get $n) (i32.const 3)) (local.get $v))
    (i32.store8 (i32.add (i32.const 4096) (local.get $n)) (i32.const 1))
    (local.get $v)
  )

  (func (export "fib_memo_checksum") (param $n i32) (result i64)
    (local $i i32)
    (local $acc i64)
    (local $val i64)
    ;; Clear flags 0..n
    (local.set $i (i32.const 0))
    (block $clr_done
      (loop $clr
        (br_if $clr_done (i32.gt_s (local.get $i) (local.get $n)))
        (i32.store8 (i32.add (i32.const 4096) (local.get $i)) (i32.const 0))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $clr)
      )
    )
    ;; Compute memoized fib(n) then fold fib(0..n)
    (drop (call $fib_memo_rec (local.get $n)))
    (local.set $acc (global.get $salt))
    (local.set $i (i32.const 0))
    (block $sum_done
      (loop $sum
        (br_if $sum_done (i32.gt_s (local.get $i) (local.get $n)))
        (local.set $val (call $fib_memo_rec (local.get $i)))
        (local.set $acc
          (i64.mul
            (i64.xor (local.get $acc) (local.get $val))
            (i64.const 1099511628211)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $sum)
      )
    )
    (local.get $acc)
  )
)
