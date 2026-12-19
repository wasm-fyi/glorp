(module
  ;; ==========================================================================
  ;; Milner Pi-Calculus Mobile-Channel Process Reduction VM (WasmGC)
  ;; Features: gc, typed-function-references, reference-types
  ;; ==========================================================================
  (rec
    (type $cont_fn (func (param (ref $proc_cont)) (param i32) (result i32)))

    (type $proc_cont (struct
      (field $fn (ref $cont_fn))
      (field $aux0 i32)
      (field $aux1 i32)
      (field $arg (mut i32))
      (field $next (mut (ref null $proc_cont)))
    ))

    (type $guard_sum (struct
      (field $fired (mut i32))
    ))

    (type $waiter (struct
      (field $is_send i32)
      (field $payload_ch i32)
      (field $sum (ref null $guard_sum))
      (field $cont (ref $proc_cont))
      (field $next (mut (ref null $waiter)))
    ))

    (type $channel (struct
      (field $cid i32)
      (field $send_q (mut (ref null $waiter)))
      (field $recv_q (mut (ref null $waiter)))
      (field $tx_cnt (mut i32))
    ))

    (type $chan_tbl (array (mut (ref null $channel))))
    (type $sum_tbl (array (mut (ref null $guard_sum))))
  )

  (global $MAX_CHANS i32 (i32.const 256))
  (global $MAX_SUMS i32 (i32.const 128))
  (global $chans (mut (ref null $chan_tbl)) (ref.null $chan_tbl))
  (global $sums (mut (ref null $sum_tbl)) (ref.null $sum_tbl))
  (global $chan_cnt (mut i32) (i32.const 0))
  (global $sum_cnt (mut i32) (i32.const 0))

  (global $run_head (mut (ref null $proc_cont)) (ref.null $proc_cont))
  (global $run_tail (mut (ref null $proc_cont)) (ref.null $proc_cont))

  (global $stat_rendezvous (mut i32) (i32.const 0))
  (global $stat_call_refs (mut i32) (i32.const 0))
  (global $stat_fresh_chans (mut i32) (i32.const 0))
  (global $trace_hash (mut i32) (i32.const 0x811c9dc5))

  (elem declare func
    $k_sink_accum
    $k_relay_forward
    $k_server_reply
    $k_ring_pass
  )

  (func $mix (param $x i32)
    (local $h i32)
    (local.set $h (i32.mul (i32.xor (global.get $trace_hash) (local.get $x)) (i32.const 16777619)))
    (global.set $trace_hash (i32.xor (local.get $h) (i32.shr_u (local.get $h) (i32.const 13))))
  )

  (func $alloc_chan (result i32)
    (local $id i32)
    (local.set $id (global.get $chan_cnt))
    (if (i32.ge_u (local.get $id) (global.get $MAX_CHANS)) (then (return (i32.const -1))))
    (array.set $chan_tbl (ref.as_non_null (global.get $chans)) (local.get $id)
      (struct.new $channel (local.get $id) (ref.null $waiter) (ref.null $waiter) (i32.const 0)))
    (global.set $chan_cnt (i32.add (local.get $id) (i32.const 1)))
    (global.set $stat_fresh_chans (i32.add (global.get $stat_fresh_chans) (i32.const 1)))
    (local.get $id)
  )

  (func $enqueue_run (param $c (ref $proc_cont)) (param $arg i32)
    (struct.set $proc_cont $arg (local.get $c) (local.get $arg))
    (struct.set $proc_cont $next (local.get $c) (ref.null $proc_cont))
    (if (ref.is_null (global.get $run_tail))
      (then
        (global.set $run_head (local.get $c))
        (global.set $run_tail (local.get $c))
      )
      (else
        (struct.set $proc_cont $next (ref.as_non_null (global.get $run_tail)) (local.get $c))
        (global.set $run_tail (local.get $c))
      )
    )
  )

  (func $pick_cont (param $kind i32) (result (ref $cont_fn))
    (if (i32.eq (local.get $kind) (i32.const 1)) (then (return (ref.func $k_relay_forward))))
    (if (i32.eq (local.get $kind) (i32.const 2)) (then (return (ref.func $k_server_reply))))
    (if (i32.eq (local.get $kind) (i32.const 3)) (then (return (ref.func $k_ring_pass))))
    (ref.func $k_sink_accum)
  )

  (func $is_waiter_alive (param $w (ref $waiter)) (result i32)
    (local $s (ref $guard_sum))
    (block $no_sum
      (local.set $s (br_on_null $no_sum (struct.get $waiter $sum (local.get $w))))
      (if (i32.ne (struct.get $guard_sum $fired (local.get $s)) (i32.const 0))
        (then (return (i32.const 0)))
      )
    )
    (i32.const 1)
  )

  (func $mark_sum_fired (param $s (ref null $guard_sum))
    (local $gs (ref $guard_sum))
    (block $none
      (local.set $gs (br_on_null $none (local.get $s)))
      (struct.set $guard_sum $fired (local.get $gs) (i32.const 1))
    )
  )

  (func $do_send (param $ch_id i32) (param $payload_ch i32) (param $cont_kind i32) (param $aux0 i32) (param $aux1 i32) (param $sum_id i32)
    (local $ch (ref $channel))
    (local $sum (ref null $guard_sum))
    (local $c (ref $proc_cont))
    (local $w (ref null $waiter))
    (local $wn (ref $waiter))
    (local $tail (ref null $waiter))
    (if (i32.or (i32.lt_s (local.get $ch_id) (i32.const 0)) (i32.ge_s (local.get $ch_id) (global.get $chan_cnt)))
      (then (return))
    )
    (local.set $ch (ref.as_non_null (array.get $chan_tbl (ref.as_non_null (global.get $chans)) (local.get $ch_id))))
    (if (i32.ge_s (local.get $sum_id) (i32.const 0))
      (then (local.set $sum (array.get $sum_tbl (ref.as_non_null (global.get $sums)) (local.get $sum_id))))
      (else (local.set $sum (ref.null $guard_sum)))
    )
    (local.set $c (struct.new $proc_cont (call $pick_cont (local.get $cont_kind)) (local.get $aux0) (local.get $aux1) (i32.const 0) (ref.null $proc_cont)))

    ;; Try matching against live receiver in recv_q
    (local.set $w (struct.get $channel $recv_q (local.get $ch)))
    (block $no_match
      (loop $lp
        (local.set $wn (br_on_null $no_match (local.get $w)))
        (local.set $w (struct.get $waiter $next (local.get $wn)))
        (struct.set $channel $recv_q (local.get $ch) (local.get $w))
        (if (call $is_waiter_alive (local.get $wn))
          (then
            (call $mark_sum_fired (local.get $sum))
            (call $mark_sum_fired (struct.get $waiter $sum (local.get $wn)))
            (struct.set $channel $tx_cnt (local.get $ch) (i32.add (struct.get $channel $tx_cnt (local.get $ch)) (i32.const 1)))
            (global.set $stat_rendezvous (i32.add (global.get $stat_rendezvous) (i32.const 1)))
            (call $mix (i32.xor (i32.shl (local.get $ch_id) (i32.const 8)) (local.get $payload_ch)))
            (call $enqueue_run (local.get $c) (local.get $payload_ch))
            (call $enqueue_run (struct.get $waiter $cont (local.get $wn)) (local.get $payload_ch))
            (return)
          )
        )
        (br $lp)
      )
    )

    ;; Enqueue sender waiter at end of send_q
    (local.set $wn (struct.new $waiter (i32.const 1) (local.get $payload_ch) (local.get $sum) (local.get $c) (ref.null $waiter)))
    (local.set $tail (struct.get $channel $send_q (local.get $ch)))
    (if (ref.is_null (local.get $tail))
      (then (struct.set $channel $send_q (local.get $ch) (local.get $wn)))
      (else
        (block $at_end
          (loop $walk
            (if (ref.is_null (struct.get $waiter $next (ref.as_non_null (local.get $tail))))
              (then
                (struct.set $waiter $next (ref.as_non_null (local.get $tail)) (local.get $wn))
                (br $at_end)
              )
            )
            (local.set $tail (struct.get $waiter $next (ref.as_non_null (local.get $tail))))
            (br $walk)
          )
        )
      )
    )
  )

  (func $do_recv (param $ch_id i32) (param $cont_kind i32) (param $aux0 i32) (param $aux1 i32) (param $sum_id i32)
    (local $ch (ref $channel))
    (local $sum (ref null $guard_sum))
    (local $c (ref $proc_cont))
    (local $w (ref null $waiter))
    (local $wn (ref $waiter))
    (local $tail (ref null $waiter))
    (if (i32.or (i32.lt_s (local.get $ch_id) (i32.const 0)) (i32.ge_s (local.get $ch_id) (global.get $chan_cnt)))
      (then (return))
    )
    (local.set $ch (ref.as_non_null (array.get $chan_tbl (ref.as_non_null (global.get $chans)) (local.get $ch_id))))
    (if (i32.ge_s (local.get $sum_id) (i32.const 0))
      (then (local.set $sum (array.get $sum_tbl (ref.as_non_null (global.get $sums)) (local.get $sum_id))))
      (else (local.set $sum (ref.null $guard_sum)))
    )
    (local.set $c (struct.new $proc_cont (call $pick_cont (local.get $cont_kind)) (local.get $aux0) (local.get $aux1) (i32.const 0) (ref.null $proc_cont)))

    ;; Try matching against live sender in send_q
    (local.set $w (struct.get $channel $send_q (local.get $ch)))
    (block $no_match
      (loop $lp
        (local.set $wn (br_on_null $no_match (local.get $w)))
        (local.set $w (struct.get $waiter $next (local.get $wn)))
        (struct.set $channel $send_q (local.get $ch) (local.get $w))
        (if (call $is_waiter_alive (local.get $wn))
          (then
            (call $mark_sum_fired (local.get $sum))
            (call $mark_sum_fired (struct.get $waiter $sum (local.get $wn)))
            (struct.set $channel $tx_cnt (local.get $ch) (i32.add (struct.get $channel $tx_cnt (local.get $ch)) (i32.const 1)))
            (global.set $stat_rendezvous (i32.add (global.get $stat_rendezvous) (i32.const 1)))
            (call $mix (i32.xor (i32.shl (local.get $ch_id) (i32.const 8)) (struct.get $waiter $payload_ch (local.get $wn))))
            (call $enqueue_run (struct.get $waiter $cont (local.get $wn)) (struct.get $waiter $payload_ch (local.get $wn)))
            (call $enqueue_run (local.get $c) (struct.get $waiter $payload_ch (local.get $wn)))
            (return)
          )
        )
        (br $lp)
      )
    )

    ;; Enqueue receiver waiter at end of recv_q
    (local.set $wn (struct.new $waiter (i32.const 0) (i32.const 0) (local.get $sum) (local.get $c) (ref.null $waiter)))
    (local.set $tail (struct.get $channel $recv_q (local.get $ch)))
    (if (ref.is_null (local.get $tail))
      (then (struct.set $channel $recv_q (local.get $ch) (local.get $wn)))
      (else
        (block $at_end
          (loop $walk
            (if (ref.is_null (struct.get $waiter $next (ref.as_non_null (local.get $tail))))
              (then
                (struct.set $waiter $next (ref.as_non_null (local.get $tail)) (local.get $wn))
                (br $at_end)
              )
            )
            (local.set $tail (struct.get $waiter $next (ref.as_non_null (local.get $tail))))
            (br $walk)
          )
        )
      )
    )
  )

  ;; Continuation 0: Leaf sink accumulator
  (func $k_sink_accum (type $cont_fn) (param $self (ref $proc_cont)) (param $ch_arg i32) (result i32)
    (local $v i32)
    (local.set $v (i32.xor (i32.mul (local.get $ch_arg) (i32.const 31337)) (struct.get $proc_cont $aux0 (local.get $self))))
    (call $mix (local.get $v))
    (local.get $v)
  )

  ;; Continuation 1: Mobile channel relay -> receives ch_arg, extrudes fresh νw over ch_arg
  (func $k_relay_forward (type $cont_fn) (param $self (ref $proc_cont)) (param $ch_arg i32) (result i32)
    (local $fresh i32)
    (local $ttl i32)
    (local.set $ttl (struct.get $proc_cont $aux1 (local.get $self)))
    (if (i32.gt_s (local.get $ttl) (i32.const 0))
      (then
        (local.set $fresh (call $alloc_chan))
        (call $do_send (local.get $ch_arg) (local.get $fresh) (i32.const 0) (local.get $ttl) (i32.const 0) (i32.const -1))
        (call $do_recv (local.get $fresh) (i32.const 1) (struct.get $proc_cont $aux0 (local.get $self)) (i32.sub (local.get $ttl) (i32.const 1)) (i32.const -1))
      )
    )
    (i32.add (local.get $ch_arg) (local.get $ttl))
  )

  ;; Continuation 2: Replicated server !req(reply_ch) -> sends reply token & re-arms recv!
  (func $k_server_reply (type $cont_fn) (param $self (ref $proc_cont)) (param $reply_ch i32) (result i32)
    (local $srv_ch i32)
    (local $rem i32)
    (local.set $srv_ch (struct.get $proc_cont $aux0 (local.get $self)))
    (local.set $rem (struct.get $proc_cont $aux1 (local.get $self)))
    (call $do_send (local.get $reply_ch) (i32.add (local.get $reply_ch) (i32.const 1000)) (i32.const 0) (local.get $rem) (i32.const 0) (i32.const -1))
    (if (i32.gt_s (local.get $rem) (i32.const 1))
      (then
        (call $do_recv (local.get $srv_ch) (i32.const 2) (local.get $srv_ch) (i32.sub (local.get $rem) (i32.const 1)) (i32.const -1))
      )
    )
    (local.get $reply_ch)
  )

  ;; Continuation 3: Ring pass -> receives token/chan, forwards on aux0 while aux1 > 0
  (func $k_ring_pass (type $cont_fn) (param $self (ref $proc_cont)) (param $tok i32) (result i32)
    (local $next_ch i32)
    (local $hops i32)
    (local.set $next_ch (struct.get $proc_cont $aux0 (local.get $self)))
    (local.set $hops (struct.get $proc_cont $aux1 (local.get $self)))
    (if (i32.gt_s (local.get $hops) (i32.const 0))
      (then
        (call $do_send (local.get $next_ch) (i32.add (local.get $tok) (i32.const 1)) (i32.const 0) (local.get $hops) (i32.const 0) (i32.const -1))
      )
    )
    (local.get $tok)
  )

  (func (export "pi_gc_reset")
    (global.set $chans (array.new $chan_tbl (ref.null $channel) (global.get $MAX_CHANS)))
    (global.set $sums (array.new $sum_tbl (ref.null $guard_sum) (global.get $MAX_SUMS)))
    (global.set $chan_cnt (i32.const 0))
    (global.set $sum_cnt (i32.const 0))
    (global.set $run_head (ref.null $proc_cont))
    (global.set $run_tail (ref.null $proc_cont))
    (global.set $stat_rendezvous (i32.const 0))
    (global.set $stat_call_refs (i32.const 0))
    (global.set $stat_fresh_chans (i32.const 0))
    (global.set $trace_hash (i32.const 0x811c9dc5))
  )

  (func (export "pi_gc_new_chan") (result i32)
    (call $alloc_chan)
  )

  (func (export "pi_gc_new_sum") (result i32)
    (local $id i32)
    (local.set $id (global.get $sum_cnt))
    (if (i32.ge_u (local.get $id) (global.get $MAX_SUMS)) (then (return (i32.const -1))))
    (array.set $sum_tbl (ref.as_non_null (global.get $sums)) (local.get $id) (struct.new $guard_sum (i32.const 0)))
    (global.set $sum_cnt (i32.add (local.get $id) (i32.const 1)))
    (local.get $id)
  )

  (func (export "pi_gc_send") (param $ch i32) (param $payload i32) (param $ck i32) (param $a0 i32) (param $a1 i32) (param $sid i32)
    (call $do_send (local.get $ch) (local.get $payload) (local.get $ck) (local.get $a0) (local.get $a1) (local.get $sid))
  )

  (func (export "pi_gc_recv") (param $ch i32) (param $ck i32) (param $a0 i32) (param $a1 i32) (param $sid i32)
    (call $do_recv (local.get $ch) (local.get $ck) (local.get $a0) (local.get $a1) (local.get $sid))
  )

  (func (export "pi_gc_reduce_all") (param $max_steps i32) (result i32)
    (local $steps i32)
    (local $c (ref $proc_cont))
    (local $res i32)
    (local.set $steps (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_s (local.get $steps) (local.get $max_steps)))
        (local.set $c (br_on_null $done (global.get $run_head)))
        (global.set $run_head (struct.get $proc_cont $next (local.get $c)))
        (if (ref.is_null (global.get $run_head))
          (then (global.set $run_tail (ref.null $proc_cont)))
        )
        (global.set $stat_call_refs (i32.add (global.get $stat_call_refs) (i32.const 1)))
        (local.set $res (call_ref $cont_fn (local.get $c) (struct.get $proc_cont $arg (local.get $c)) (struct.get $proc_cont $fn (local.get $c))))
        (call $mix (local.get $res))
        (local.set $steps (i32.add (local.get $steps) (i32.const 1)))
        (br $lp)
      )
    )
    (global.get $trace_hash)
  )

  (func (export "pi_gc_get_stat") (param $which i32) (result i32)
    (if (i32.eq (local.get $which) (i32.const 0)) (then (return (global.get $stat_rendezvous))))
    (if (i32.eq (local.get $which) (i32.const 1)) (then (return (global.get $stat_call_refs))))
    (if (i32.eq (local.get $which) (i32.const 2)) (then (return (global.get $stat_fresh_chans))))
    (global.get $trace_hash)
  )
)
