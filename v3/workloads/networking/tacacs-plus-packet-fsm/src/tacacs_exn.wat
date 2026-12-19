(module
  (import "env" "tacacs_process_packet_inner" (func $inner (param i32 i32 i32 i32) (result i32)))

  ;; Wasm 3.0 exception tag: (err_code, session_id)
  (tag $tacacs_err (param i32 i32))

  (func (export "tacacs_throw_err") (param $code i32) (param $sid i32)
    (local.get $code)
    (local.get $sid)
    (throw $tacacs_err)
  )

  ;; Guarded RFC 8907 packet processor with Wasm 3.0 try_table exception unwinding
  (func (export "tacacs_process_packet_guarded")
    (param $tbl i32) (param $pkt i32) (param $len i32) (param $from_client i32) (result i32)
    (local $code i32)
    (local $sid i32)
    (block $on_err (result i32 i32)
      (try_table (catch $tacacs_err $on_err)
        (return (call $inner (local.get $tbl) (local.get $pkt) (local.get $len) (local.get $from_client)))
      )
      (return (i32.const 0))
    )
    (local.set $sid)
    (local.set $code)
    ;; Return negative error code while mixing session ID parity into result
    (i32.sub (local.get $code) (i32.and (local.get $sid) (i32.const 1)))
  )
)
