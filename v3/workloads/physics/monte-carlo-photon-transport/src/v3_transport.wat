(module
  (import "main" "memory" (memory $m0 1))
  ;; Auxiliary memory64 detector tally bank (128 KiB, 64-bit addressing)
  (memory $tally64 i64 2)

  ;; Extended-const tally base offset
  (global $tally_base i64 (i64.add (i64.mul (i64.const 64) (i64.const 64)) (i64.const 0)))

  ;; 64 bins * 32 bytes = 2048 bytes starting at $tally_base
  ;; Per bin layout in $tally64:
  ;;   +0  : f64 direct_flux
  ;;   +8  : f64 scatter_flux
  ;;   +16 : f64 sum_sq
  ;;   +24 : i64 hit_count
  (func (export "tally_reset")
    (memory.fill $tally64 (i64.const 0) (i32.const 0) (i64.const 8192))
  )

  (func (export "tally_record") (param $bin i32) (param $direct f64) (param $scatter f64)
    (local $addr i64)
    (local $tot f64)
    (local.set $addr
      (i64.add
        (global.get $tally_base)
        (i64.shl (i64.extend_i32_u (i32.and (local.get $bin) (i32.const 63))) (i64.const 5))))
    (local.set $tot (f64.add (local.get $direct) (local.get $scatter)))

    (f64.store $tally64 (local.get $addr)
      (f64.add (f64.load $tally64 (local.get $addr)) (local.get $direct)))
    (f64.store $tally64 (i64.add (local.get $addr) (i64.const 8))
      (f64.add (f64.load $tally64 (i64.add (local.get $addr) (i64.const 8))) (local.get $scatter)))
    (f64.store $tally64 (i64.add (local.get $addr) (i64.const 16))
      (f64.add (f64.load $tally64 (i64.add (local.get $addr) (i64.const 16))) (f64.mul (local.get $tot) (local.get $tot))))
    (i64.store $tally64 (i64.add (local.get $addr) (i64.const 24))
      (i64.add (i64.load $tally64 (i64.add (local.get $addr) (i64.const 24))) (i64.const 1)))
  )

  (func (export "tally_digest") (result i64)
    (local $i i32)
    (local $addr i64)
    (local $h i64)
    (local $d f64)
    (local $s f64)
    (local $cnt i64)
    (local $q i64)

    (local.set $h (i64.const 0xcbf29ce484222325))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (i32.const 64)))
        (local.set $addr
          (i64.add (global.get $tally_base) (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 5))))
        (local.set $d (f64.load $tally64 (local.get $addr)))
        (local.set $s (f64.load $tally64 (i64.add (local.get $addr) (i64.const 8))))
        (local.set $cnt (i64.load $tally64 (i64.add (local.get $addr) (i64.const 24))))

        ;; Quantize flux to 1e5 for cross-engine bit-exactness
        (local.set $q (i64.trunc_sat_f64_s (f64.mul (f64.add (local.get $d) (local.get $s)) (f64.const 100000.0))))
        (local.set $h (i64.mul (i64.xor (local.get $h) (local.get $q)) (i64.const 1099511628211)))
        (local.set $h (i64.mul (i64.xor (local.get $h) (local.get $cnt)) (i64.const 1099511628211)))
        (local.set $h (i64.xor (local.get $h) (i64.shr_u (local.get $h) (i64.const 31))))

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )
)
