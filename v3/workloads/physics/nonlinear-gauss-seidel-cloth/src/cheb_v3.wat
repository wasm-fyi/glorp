(module
  (import "env" "memory" (memory $m0 1))
  ;; Memory64 vertex residual / energy history bank (64-bit addressing)
  (memory $graph64 i64 2)

  ;; Wasm 3.0 GC struct holding Chebyshev semi-iterative momentum state
  (type $ChebState (struct
    (field $rho2 (mut f32))
    (field $omega (mut f32))
    (field $prev_res (mut f32))
    (field $restarts (mut i32))
  ))

  ;; Typed function reference signature for Chebyshev relaxation weight schedule
  (type $cheb_schedule_fn (func (param f32 f32 i32) (result f32)))

  (func $sched_warmup (type $cheb_schedule_fn) (param $omega f32) (param $rho2 f32) (param $iter i32) (result f32)
    (if (result f32) (i32.eq (local.get $iter) (i32.const 0))
      (then (f32.const 1.0))
      (else (f32.div (f32.const 2.0) (f32.sub (f32.const 2.0) (local.get $rho2))))
    )
  )

  (func $sched_accel (type $cheb_schedule_fn) (param $omega f32) (param $rho2 f32) (param $iter i32) (result f32)
    (f32.div
      (f32.const 4.0)
      (f32.sub (f32.const 4.0) (f32.mul (local.get $rho2) (local.get $omega))))
  )

  (elem declare func $sched_warmup $sched_accel)

  (global $cheb_gc (mut (ref null $ChebState)) (ref.null $ChebState))
  (global $hist_idx (mut i64) (i64.const 0))

  (func (export "cheb_state_init") (param $rho f32)
    (global.set $cheb_gc
      (struct.new $ChebState
        (f32.mul (local.get $rho) (local.get $rho))
        (f32.const 1.0)
        (f32.const 1.0e30)
        (i32.const 0)))
    (global.set $hist_idx (i64.const 0))
    (memory.fill $graph64 (i64.const 0) (i32.const 0) (i64.const 16384))
  )

  ;; Computes next Chebyshev omega via typed function reference `call_ref`,
  ;; with branch-hinted residual safeguard and GC struct + memory64 history logging.
  (func (export "cheb_next_omega") (param $iter i32) (param $residual f32) (result f32)
    (local $st (ref $ChebState))
    (local $rho2 f32)
    (local $omega f32)
    (local $prev_r f32)
    (local $fn (ref $cheb_schedule_fn))
    (local $next_w f32)
    (local $addr i64)

    (local.set $st (ref.as_non_null (global.get $cheb_gc)))
    (local.set $rho2 (struct.get $ChebState $rho2 (local.get $st)))
    (local.set $omega (struct.get $ChebState $omega (local.get $st)))
    (local.set $prev_r (struct.get $ChebState $prev_res (local.get $st)))

    ;; Safeguard: restart Chebyshev momentum if residual spikes unexpectedly (unlikely)
    (@metadata.code.branch_hint "\00")
    (if (i32.and (i32.gt_s (local.get $iter) (i32.const 2))
                 (f32.gt (local.get $residual) (f32.mul (local.get $prev_r) (f32.const 1.15))))
      (then
        (struct.set $ChebState $omega (local.get $st) (f32.const 1.0))
        (struct.set $ChebState $prev_res (local.get $st) (local.get $residual))
        (struct.set $ChebState $restarts (local.get $st)
          (i32.add (struct.get $ChebState $restarts (local.get $st)) (i32.const 1)))
        (return (f32.const 1.0))
      )
    )

    (@metadata.code.branch_hint "\00")
    (if (result (ref $cheb_schedule_fn)) (i32.le_s (local.get $iter) (i32.const 1))
      (then (ref.func $sched_warmup))
      (else (ref.func $sched_accel))
    )
    (local.set $fn)

    (local.set $next_w
      (call_ref $cheb_schedule_fn
        (local.get $omega)
        (local.get $rho2)
        (local.get $iter)
        (local.get $fn)))

    (struct.set $ChebState $omega (local.get $st) (local.get $next_w))
    (struct.set $ChebState $prev_res (local.get $st) (local.get $residual))

    ;; Archive iteration residual into memory64 history buffer
    (local.set $addr (i64.shl (i64.and (global.get $hist_idx) (i64.const 2047)) (i64.const 2)))
    (f32.store $graph64 (local.get $addr) (local.get $residual))
    (global.set $hist_idx (i64.add (global.get $hist_idx) (i64.const 1)))

    (local.get $next_w)
  )

  (func (export "cheb_restarts") (result i32)
    (struct.get $ChebState $restarts (ref.as_non_null (global.get $cheb_gc)))
  )
)
