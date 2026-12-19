(module
  (memory (export "mem") 1 2)

  ;; Exercises i32/i64 bit ops, signed/unsigned div/rem, sub-word loads/stores,
  ;; f32/f64 math, conversions, reinterprets, and select
  (func (export "run_mvp_suite") (param $rounds i32) (result i64)
    (local $i i32)
    (local $a32 i32)
    (local $b32 i32)
    (local $a64 i64)
    (local $b64 i64)
    (local $acc i64)
    (local $fa f32)
    (local $fb f32)
    (local $da f64)
    (local $db f64)

    (local.set $acc (i64.const 14695981039346656037))
    (local.set $a32 (i32.const 0x13579BDF))
    (local.set $b32 (i32.const -246813579))
    (local.set $a64 (i64.const 0x0123456789ABCDEF))
    (local.set $b64 (i64.const -98765432101234567))

    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $i) (local.get $rounds)))

        ;; i32 bit ops + signed/unsigned div & rem
        (local.set $a32
          (i32.add
            (i32.rotl (local.get $a32) (i32.const 5))
            (i32.add (i32.clz (local.get $b32)) (i32.add (i32.ctz (local.get $a32)) (i32.popcnt (local.get $b32))))
          )
        )
        (local.set $b32
          (i32.xor
            (i32.rotr (local.get $b32) (i32.const 3))
            (i32.add
              (i32.div_s (local.get $b32) (i32.const 7))
              (i32.rem_u (local.get $a32) (i32.const 97))
            )
          )
        )

        ;; Sub-word memory stores & signed/unsigned loads
        (i32.store8 (i32.const 0) (local.get $a32))
        (i32.store16 (i32.const 2) (local.get $b32))
        (i64.store32 (i32.const 8) (local.get $a64))
        (i64.store16 (i32.const 16) (local.get $b64))
        (i64.store8 (i32.const 24) (local.get $a64))

        (local.set $a64
          (i64.xor
            (i64.rotl (local.get $a64) (i64.const 9))
            (i64.add
              (i64.add (i64.extend_i32_s (i32.load8_s (i32.const 0))) (i64.extend_i32_u (i32.load16_u (i32.const 2))))
              (i64.add (i64.load32_s (i32.const 8)) (i64.add (i64.load16_s (i32.const 16)) (i64.load8_u (i32.const 24))))
            )
          )
        )
        (local.set $b64
          (i64.add
            (i64.rotr (local.get $b64) (i64.const 7))
            (i64.add
              (i64.clz (local.get $a64))
              (i64.add (i64.ctz (local.get $b64)) (i64.popcnt (local.get $a64)))
            )
          )
        )
        (local.set $b64 (i64.xor (local.get $b64) (i64.rem_s (local.get $a64) (i64.const 1000003))))

        ;; Exact/well-conditioned f32 & f64 math, rounding, min/max, copysign, reinterprets
        (local.set $fa (f32.convert_i32_s (i32.add (i32.and (local.get $i) (i32.const 63)) (i32.const 1))))
        (local.set $fb (f32.add (f32.mul (local.get $fa) (f32.const 0.25)) (f32.const 1.5)))
        (local.set $fa
          (f32.copysign
            (f32.min
              (f32.ceil (f32.sqrt (f32.mul (local.get $fa) (local.get $fa))))
              (f32.max (f32.floor (local.get $fb)) (f32.nearest (f32.trunc (f32.add (local.get $fb) (f32.const 2.5)))))
            )
            (f32.neg (f32.abs (local.get $fb)))
          )
        )
        (f32.store (i32.const 32) (local.get $fa))
        (local.set $da (f64.promote_f32 (f32.load (i32.const 32))))
        (local.set $db (f64.div (f64.convert_i32_u (i32.add (local.get $i) (i32.const 4))) (f64.const 4.0)))
        (local.set $da (f64.sub (f64.add (f64.abs (local.get $da)) (f64.floor (local.get $db))) (f64.const 0.5)))
        (f64.store (i32.const 40) (local.get $da))
        (local.set $da (f64.load (i32.const 40)))

        (local.set $acc
          (i64.mul
            (i64.xor
              (local.get $acc)
              (i64.xor
                (i64.xor (local.get $a64) (local.get $b64))
                (i64.xor
                  (i64.extend_i32_u (i32.reinterpret_f32 (f32.demote_f64 (local.get $da))))
                  (i64.trunc_f64_s (f64.mul (local.get $da) (f64.const 16.0)))
                )
              )
            )
            (i64.const 1099511628211)
          )
        )

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $acc)
  )
)
