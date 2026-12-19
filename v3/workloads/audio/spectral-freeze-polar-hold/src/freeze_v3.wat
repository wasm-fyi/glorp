(module
  (import "main" "memory" (memory $m0 1))

  ;; Branch-hinted, tail-recursive polar phase-vocoder random-walk unwrapper.
  ;; Advances running phase acc_phi[k] by (dphi[k] + omega_hop[k] + jitter)
  ;; with branch hints distinguishing tonal/energetic bins from quiet noise-floor bins,
  ;; and recurses across bins via Wasm 3.0 return_call.
  (func $unwrap_bin_tail
    (param $mag_ptr i32)
    (param $dphi_ptr i32)
    (param $acc_phi_ptr i32)
    (param $rng i32)
    (param $k i32)
    (param $n_bins i32)
    (param $acc_hash i64)
    (result i64)
    (local $off i32)
    (local $mag f32)
    (local $dphi f32)
    (local $phi f32)
    (local $jitter f32)
    (local $two_pi f32)
    (local $pi f32)

    (@metadata.code.branch_hint "\00")
    (if (i32.ge_s (local.get $k) (local.get $n_bins))
      (then (return (local.get $acc_hash)))
    )

    ;; Deterministic xorshift32 PRNG for natural phase random-walk scatter
    (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 13))))
    (local.set $rng (i32.xor (local.get $rng) (i32.shr_u (local.get $rng) (i32.const 17))))
    (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 5))))

    (local.set $off (i32.shl (local.get $k) (i32.const 2)))
    (local.set $mag (f32.load (i32.add (local.get $mag_ptr) (local.get $off))))
    (local.set $dphi (f32.load (i32.add (local.get $dphi_ptr) (local.get $off))))
    (local.set $phi (f32.load (i32.add (local.get $acc_phi_ptr) (local.get $off))))

    (local.set $pi (f32.const 3.141592653589793))
    (local.set $two_pi (f32.const 6.283185307179586))

    ;; Normalize rng bits to [-1.0, 1.0]
    (local.set $jitter
      (f32.div
        (f32.convert_i32_s (i32.sub (i32.and (local.get $rng) (i32.const 0xffff)) (i32.const 32768)))
        (f32.const 32768.0)))

    ;; Hot path: low-energy residual bins receive full diffuse random-walk phase scatter
    ;; Cold path: strong harmonic peaks preserve tighter delta-phase coherence (0.08 rad jitter)
    (@metadata.code.branch_hint "\00")
    (if (f32.gt (local.get $mag) (f32.const 0.25))
      (then
        (local.set $phi (f32.add (local.get $phi) (f32.add (local.get $dphi) (f32.mul (local.get $jitter) (f32.const 0.08)))))
      )
      (else
        (local.set $phi (f32.add (local.get $phi) (f32.add (local.get $dphi) (f32.mul (local.get $jitter) (f32.const 0.65)))))
      )
    )

    ;; Wrap phase to [-pi, pi]
    (@metadata.code.branch_hint "\00")
    (if (f32.gt (local.get $phi) (local.get $pi))
      (then (local.set $phi (f32.sub (local.get $phi) (local.get $two_pi))))
    )
    (@metadata.code.branch_hint "\00")
    (if (f32.lt (local.get $phi) (f32.neg (local.get $pi)))
      (then (local.set $phi (f32.add (local.get $phi) (local.get $two_pi))))
    )

    (f32.store (i32.add (local.get $acc_phi_ptr) (local.get $off)) (local.get $phi))

    (local.set $acc_hash
      (i64.mul
        (i64.xor
          (local.get $acc_hash)
          (i64.extend_i32_u (i32.reinterpret_f32 (local.get $phi))))
        (i64.const 1099511628211)))

    (return_call $unwrap_bin_tail
      (local.get $mag_ptr)
      (local.get $dphi_ptr)
      (local.get $acc_phi_ptr)
      (local.get $rng)
      (i32.add (local.get $k) (i32.const 1))
      (local.get $n_bins)
      (local.get $acc_hash))
  )

  (func (export "freeze_phase_unwrap_tail_hinted")
    (param $mag_ptr i32)
    (param $dphi_ptr i32)
    (param $acc_phi_ptr i32)
    (param $rng i32)
    (param $n_bins i32)
    (result i64)
    (return_call $unwrap_bin_tail
      (local.get $mag_ptr)
      (local.get $dphi_ptr)
      (local.get $acc_phi_ptr)
      (local.get $rng)
      (i32.const 0)
      (local.get $n_bins)
      (i64.const 14695981039346656037))
  )
)
