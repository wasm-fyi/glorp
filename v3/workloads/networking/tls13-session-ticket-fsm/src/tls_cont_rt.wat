(module
  (import "env" "tls_cont_client_hello" (func $st_client_hello (param i32 i32) (result i32)))
  (import "env" "tls_cont_server_hello" (func $st_server_hello (param i32 i32) (result i32)))
  (import "env" "tls_cont_enc_ext"      (func $st_enc_ext      (param i32 i32) (result i32)))
  (import "env" "tls_cont_cert_verify"  (func $st_cert_verify  (param i32 i32) (result i32)))
  (import "env" "tls_cont_finished"     (func $st_finished     (param i32 i32) (result i32)))
  (import "env" "tls_cont_new_ticket"   (func $st_new_ticket   (param i32 i32) (result i32)))
  (import "env" "tls_cont_app_data"     (func $st_app_data     (param i32 i32) (result i32)))

  ;; Wasm 3.0 typed continuation closure signature
  (type $tls_cont_fn (func (param i32 i32) (result i32)))

  (elem declare func
    $st_client_hello
    $st_server_hello
    $st_enc_ext
    $st_cert_verify
    $st_finished
    $st_new_ticket
    $st_app_data
  )

  ;; Wasm 3.0 fatal alert exception tag: (alert_level, alert_description)
  (tag $tls_fatal_alert (param i32 i32))

  (func (export "tls_throw_fatal_alert") (param $level i32) (param $desc i32)
    (local.get $level)
    (local.get $desc)
    (throw $tls_fatal_alert)
  )

  ;; Select typed function reference for state ID (1..7)
  (func $select_cont (param $state i32) (result (ref null $tls_cont_fn))
    (if (i32.eq (local.get $state) (i32.const 1)) (then (return (ref.func $st_client_hello))))
    (if (i32.eq (local.get $state) (i32.const 2)) (then (return (ref.func $st_server_hello))))
    (if (i32.eq (local.get $state) (i32.const 3)) (then (return (ref.func $st_enc_ext))))
    (if (i32.eq (local.get $state) (i32.const 4)) (then (return (ref.func $st_cert_verify))))
    (if (i32.eq (local.get $state) (i32.const 5)) (then (return (ref.func $st_finished))))
    (if (i32.eq (local.get $state) (i32.const 6)) (then (return (ref.func $st_new_ticket))))
    (if (i32.eq (local.get $state) (i32.const 7)) (then (return (ref.func $st_app_data))))
    (ref.null $tls_cont_fn)
  )

  ;; Single-step typed continuation tail-call via return_call_ref
  (func (export "tls_dispatch_cont_ref") (param $state i32) (param $ctx i32) (param $msg i32) (result i32)
    (local $fn (ref null $tls_cont_fn))
    (local.set $fn (call $select_cont (local.get $state)))
    (if (ref.is_null (local.get $fn))
      (then (throw $tls_fatal_alert (i32.const 2) (i32.const 10))) ;; unexpected_message
    )
    (return_call_ref $tls_cont_fn
      (local.get $ctx)
      (local.get $msg)
      (ref.as_non_null (local.get $fn))
    )
  )

  ;; Tail-recursive continuation driver across handshake states using call_ref + return_call
  (func $run_cont_chain (param $state i32) (param $ctx i32) (param $msg i32) (result i32)
    (local $fn (ref null $tls_cont_fn))
    (local $next i32)
    (if (i32.le_s (local.get $state) (i32.const 0))
      (then (return (local.get $state)))
    )
    (local.set $fn (call $select_cont (local.get $state)))
    (if (ref.is_null (local.get $fn))
      (then (throw $tls_fatal_alert (i32.const 2) (i32.const 10)))
    )
    (local.set $next
      (call_ref $tls_cont_fn
        (local.get $ctx)
        (local.get $msg)
        (ref.as_non_null (local.get $fn))
      )
    )
    (if (i32.le_s (local.get $next) (i32.const 0))
      (then (return (local.get $next)))
    )
    (return_call $run_cont_chain (local.get $next) (local.get $ctx) (local.get $msg))
  )

  ;; Guarded handshake FSM executor unwinding fatal alerts via Wasm 3.0 try_table
  ;; Returns 0 on success, or -(level * 256 + desc) on fatal alert
  (func (export "tls_run_fsm_guarded") (param $start_state i32) (param $ctx i32) (param $msg i32) (result i32)
    (local $level i32)
    (local $desc i32)
    (block $on_alert (result i32 i32)
      (try_table (catch $tls_fatal_alert $on_alert)
        (return (call $run_cont_chain (local.get $start_state) (local.get $ctx) (local.get $msg)))
      )
      (return (i32.const 0))
    )
    (local.set $desc)
    (local.set $level)
    (i32.sub (i32.const 0) (i32.add (i32.mul (local.get $level) (i32.const 256)) (local.get $desc)))
  )
)
