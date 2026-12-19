(module
  (import "main" "memory" (memory $m0 1))

  (type $stage_fn (func (param i32 i32 i32) (result i64)))
  (table $stages 6 (ref null $stage_fn))

  (func $dispatch_next (param $ctx i32) (param $frame i32) (param $pc i32) (result i64)
    (local $next_pc i32)
    (local $op i32)
    (local.set $next_pc (i32.add (local.get $pc) (i32.const 1)))
    (local.set $op
      (i32.load $m0
        (i32.add
          (i32.load $m0 (local.get $ctx))
          (i32.shl (local.get $next_pc) (i32.const 2))
        )
      )
    )
    (return_call_ref $stage_fn
      (local.get $ctx)
      (local.get $frame)
      (local.get $next_pc)
      (ref.as_non_null (table.get $stages (local.get $op)))
    )
  )

  ;; Stage 0: Halt continuation
  (func $stage_halt (type $stage_fn) (param $ctx i32) (param $frame i32) (param $pc i32) (result i64)
    (i64.extend_i32_u (i32.load $m0 (i32.add (local.get $frame) (i32.const 48))))
  )

  ;; Stage 1: Shipdate range predicate
  (func $stage_filter_date (type $stage_fn) (param $ctx i32) (param $frame i32) (param $pc i32) (result i64)
    (local $sd i32)
    (local.set $sd (i32.load $m0 (i32.add (local.get $frame) (i32.const 16))))
    (if (i32.lt_s (local.get $sd) (i32.load $m0 (i32.add (local.get $ctx) (i32.const 4))))
      (then (return (i64.const 0)))
    )
    (if (i32.gt_s (local.get $sd) (i32.load $m0 (i32.add (local.get $ctx) (i32.const 8))))
      (then (return (i64.const 0)))
    )
    (return_call $dispatch_next (local.get $ctx) (local.get $frame) (local.get $pc))
  )

  ;; Stage 2: Quantity threshold predicate
  (func $stage_filter_qty (type $stage_fn) (param $ctx i32) (param $frame i32) (param $pc i32) (result i64)
    (local $qty i32)
    (local.set $qty (i32.load $m0 (i32.add (local.get $frame) (i32.const 20))))
    (if (i32.lt_s (local.get $qty) (i32.load $m0 (i32.add (local.get $ctx) (i32.const 12))))
      (then (return (i64.const 0)))
    )
    (return_call $dispatch_next (local.get $ctx) (local.get $frame) (local.get $pc))
  )

  ;; Stage 3: Hash probe Orders table on orderkey
  (func $stage_probe_ht (type $stage_fn) (param $ctx i32) (param $frame i32) (param $pc i32) (result i64)
    (local $key i64)
    (local $mask i32)
    (local $slot i32)
    (local $keys_ptr i32)
    (local $vals_ptr i32)
    (local $k i64)
    (local $probes i32)

    (local.set $key (i64.load $m0 (local.get $frame)))
    (local.set $keys_ptr (i32.load $m0 (i32.add (local.get $ctx) (i32.const 16))))
    (local.set $vals_ptr (i32.load $m0 (i32.add (local.get $ctx) (i32.const 20))))
    (local.set $mask (i32.load $m0 (i32.add (local.get $ctx) (i32.const 24))))

    ;; Knuth multiplicative hash
    (local.set $slot
      (i32.and
        (i32.wrap_i64
          (i64.shr_u
            (i64.mul (local.get $key) (i64.const 0x9E3779B97F4A7C15))
            (i64.const 32)
          )
        )
        (local.get $mask)
      )
    )
    (local.set $probes (i32.const 0))
    (block $miss
      (block $hit
        (loop $lp
          (local.set $k
            (i64.load $m0 (i32.add (local.get $keys_ptr) (i32.shl (local.get $slot) (i32.const 3))))
          )
          (if (i64.eq (local.get $k) (local.get $key))
            (then
              (i64.store $m0
                (i32.add (local.get $frame) (i32.const 8))
                (i64.load $m0 (i32.add (local.get $vals_ptr) (i32.shl (local.get $slot) (i32.const 3))))
              )
              (br $hit)
            )
          )
          (if (i64.eq (local.get $k) (i64.const -1))
            (then (br $miss))
          )
          (local.set $slot (i32.and (i32.add (local.get $slot) (i32.const 1)) (local.get $mask)))
          (local.set $probes (i32.add (local.get $probes) (i32.const 1)))
          (br_if $lp (i32.lt_u (local.get $probes) (i32.const 64)))
        )
        (br $miss)
      )
      (return_call $dispatch_next (local.get $ctx) (local.get $frame) (local.get $pc))
    )
    (i64.const 0)
  )

  ;; Stage 4: Evaluate revenue = ext_price * (1 - discount) and charge = revenue * (1 + tax)
  (func $stage_eval_disc_tax (type $stage_fn) (param $ctx i32) (param $frame i32) (param $pc i32) (result i64)
    (local $price f32)
    (local $disc f32)
    (local $tax f32)
    (local $rev f32)
    (local $chg f32)
    (local.set $price (f32.load $m0 (i32.add (local.get $frame) (i32.const 24))))
    (local.set $disc  (f32.load $m0 (i32.add (local.get $frame) (i32.const 28))))
    (local.set $tax   (f32.load $m0 (i32.add (local.get $frame) (i32.const 32))))
    (local.set $rev (f32.mul (local.get $price) (f32.sub (f32.const 1.0) (local.get $disc))))
    (local.set $chg (f32.mul (local.get $rev) (f32.add (f32.const 1.0) (local.get $tax))))
    (f32.store $m0 (i32.add (local.get $frame) (i32.const 40)) (local.get $rev))
    (f32.store $m0 (i32.add (local.get $frame) (i32.const 44)) (local.get $chg))
    (return_call $dispatch_next (local.get $ctx) (local.get $frame) (local.get $pc))
  )

  ;; Stage 5: Fold into hash aggregation bucket
  (func $stage_agg_fold (type $stage_fn) (param $ctx i32) (param $frame i32) (param $pc i32) (result i64)
    (local $g i32)
    (local $cptr i32)
    (local $rptr i32)
    (local $hptr i32)
    (local $goff32 i32)
    (local $goff64 i32)

    (local.set $g (i32.and (i32.load $m0 (i32.add (local.get $frame) (i32.const 36))) (i32.const 31)))
    (local.set $cptr (i32.load $m0 (i32.add (local.get $ctx) (i32.const 28))))
    (local.set $rptr (i32.load $m0 (i32.add (local.get $ctx) (i32.const 32))))
    (local.set $hptr (i32.load $m0 (i32.add (local.get $ctx) (i32.const 36))))
    (local.set $goff32 (i32.add (local.get $cptr) (i32.shl (local.get $g) (i32.const 2))))
    (local.set $goff64 (i32.shl (local.get $g) (i32.const 3)))

    (i32.store $m0 (local.get $goff32) (i32.add (i32.load $m0 (local.get $goff32)) (i32.const 1)))
    (f64.store $m0
      (i32.add (local.get $rptr) (local.get $goff64))
      (f64.add
        (f64.load $m0 (i32.add (local.get $rptr) (local.get $goff64)))
        (f64.promote_f32 (f32.load $m0 (i32.add (local.get $frame) (i32.const 40))))
      )
    )
    (f64.store $m0
      (i32.add (local.get $hptr) (local.get $goff64))
      (f64.add
        (f64.load $m0 (i32.add (local.get $hptr) (local.get $goff64)))
        (f64.promote_f32 (f32.load $m0 (i32.add (local.get $frame) (i32.const 44))))
      )
    )
    (i32.store $m0
      (i32.add (local.get $frame) (i32.const 48))
      (i32.const 1)
    )
    (i32.store $m0
      (i32.add (local.get $ctx) (i32.const 40))
      (i32.add (i32.load $m0 (i32.add (local.get $ctx) (i32.const 40))) (i32.const 1))
    )
    (return_call $dispatch_next (local.get $ctx) (local.get $frame) (local.get $pc))
  )

  (elem (table $stages) (i32.const 0) (ref $stage_fn)
    (ref.func $stage_halt)
    (ref.func $stage_filter_date)
    (ref.func $stage_filter_qty)
    (ref.func $stage_probe_ht)
    (ref.func $stage_eval_disc_tax)
    (ref.func $stage_agg_fold)
  )

  (func (export "exec_pipeline_row") (param $ctx i32) (param $frame i32) (result i64)
    (local $op0 i32)
    (i32.store $m0 (i32.add (local.get $frame) (i32.const 48)) (i32.const 0))
    (local.set $op0 (i32.load $m0 (i32.load $m0 (local.get $ctx))))
    (call_ref $stage_fn
      (local.get $ctx)
      (local.get $frame)
      (i32.const 0)
      (ref.as_non_null (table.get $stages (local.get $op0)))
    )
  )
)
