;; Guest Wasm 1.0 Module 2: br_table State Machine + In-Place Gnome Sort + CRC32
(module
  (memory 1)
  ;; Initial 16-byte seed pattern in guest data section
  (data (i32.const 0) "\13\37\c0\de\fe\ed\fa\ce\de\ad\be\ef\ca\fe\ba\be")

  (func $step_op (param $op i32) (param $acc i32) (param $x i32) (result i32)
    (block $default
      (block $case5
        (block $case4
          (block $case3
            (block $case2
              (block $case1
                (block $case0
                  (br_table $case0 $case1 $case2 $case3 $case4 $case5 $default (local.get $op))
                )
                (return (i32.add (local.get $acc) (local.get $x)))
              )
              (return (i32.sub (local.get $acc) (local.get $x)))
            )
            (return (i32.xor (local.get $acc) (i32.mul (local.get $x) (i32.const 17))))
          )
          (return (i32.add (i32.rotl (local.get $acc) (i32.const 3)) (local.get $x)))
        )
        (return (i32.xor (i32.rotr (local.get $acc) (i32.const 5)) (local.get $x)))
      )
      (return (i32.sub (i32.mul (local.get $acc) (i32.const 3)) (local.get $x)))
    )
    (i32.xor (local.get $acc) (local.get $x))
  )

  (func (export "run") (result i32)
    (local $i i32)
    (local $n i32)
    (local $rng i32)
    (local $a i32)
    (local $b i32)
    (local $acc i32)
    (local $bit i32)

    ;; Generate 48 pseudo-random signed integers at offset 256 seeded from data section
    (local.set $rng (i32.xor (i32.load (i32.const 0)) (i32.load (i32.const 4))))
    (local.set $n (i32.const 48))
    (local.set $i (i32.const 0))
    (block $gen_done
      (loop $gen_lp
        (br_if $gen_done (i32.ge_s (local.get $i) (local.get $n)))
        (local.set $rng (i32.add (i32.mul (local.get $rng) (i32.const 1664525)) (i32.const 1013904223)))
        (i32.store
          (i32.add (i32.const 256) (i32.shl (local.get $i) (i32.const 2)))
          (i32.shr_s (local.get $rng) (i32.const 16))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $gen_lp)
      )
    )

    ;; Gnome sort the 48 elements in ascending order
    (local.set $i (i32.const 1))
    (block $sort_done
      (loop $sort_lp
        (br_if $sort_done (i32.ge_s (local.get $i) (local.get $n)))
        (local.set $a (i32.load (i32.add (i32.const 256) (i32.shl (i32.sub (local.get $i) (i32.const 1)) (i32.const 2)))))
        (local.set $b (i32.load (i32.add (i32.const 256) (i32.shl (local.get $i) (i32.const 2)))))
        (if (i32.le_s (local.get $a) (local.get $b))
          (then
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
          )
          (else
            (i32.store (i32.add (i32.const 256) (i32.shl (i32.sub (local.get $i) (i32.const 1)) (i32.const 2))) (local.get $b))
            (i32.store (i32.add (i32.const 256) (i32.shl (local.get $i) (i32.const 2))) (local.get $a))
            (local.set $i (i32.sub (local.get $i) (i32.const 1)))
            (if (i32.eqz (local.get $i))
              (then (local.set $i (i32.const 1)))
            )
          )
        )
        (br $sort_lp)
      )
    )

    ;; Run br_table state machine + bitwise CRC32 over sorted values
    (local.set $acc (i32.load (i32.const 8)))
    (local.set $i (i32.const 0))
    (block $vm_done
      (loop $vm_lp
        (br_if $vm_done (i32.ge_s (local.get $i) (local.get $n)))
        (local.set $a (i32.load (i32.add (i32.const 256) (i32.shl (local.get $i) (i32.const 2)))))
        (local.set $acc (call $step_op (i32.rem_u (local.get $i) (i32.const 6)) (local.get $acc) (local.get $a)))
        ;; 8-step CRC32 mix
        (local.set $acc (i32.xor (local.get $acc) (i32.and (local.get $a) (i32.const 255))))
        (local.set $bit (i32.const 0))
        (block $crc_done
          (loop $crc_lp
            (br_if $crc_done (i32.ge_s (local.get $bit) (i32.const 8)))
            (local.set $acc
              (select
                (i32.xor (i32.shr_u (local.get $acc) (i32.const 1)) (i32.const 0xEDB88320))
                (i32.shr_u (local.get $acc) (i32.const 1))
                (i32.and (local.get $acc) (i32.const 1))
              )
            )
            (local.set $bit (i32.add (local.get $bit) (i32.const 1)))
            (br $crc_lp)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $vm_lp)
      )
    )

    (local.get $acc)
  )
)
