(module
  (import "env" "memory" (memory $mem 1))
  (import "env" "odoh_process_c" (func $process_c (param i32 i32 i32) (result i64)))

  ;; Wasm 3.0 native exception tag for RFC 9230 ODoH relay/target errors:
  ;;  -201: malformed ODoH wire framing / version
  ;;  -202: unknown key_id
  ;;  -203: replay nonce detected in cache
  ;;  -204: HPKE/AEAD authentication tag mismatch or non-zero padding
  (tag $odoh_fault (param i32))

  (func (export "odoh_throw_fault") (param $code i32)
    (local.get $code)
    (throw $odoh_fault)
  )

  (func (export "odoh_guarded_exchange")
    (param $ctx i32) (param $idx i32) (param $status_ptr i32)
    (result i64)
    (local $err i32)
    (local $dig i64)
    (local.set $err
      (block $on_fault (result i32)
        (try_table (catch $odoh_fault $on_fault)
          (local.set $dig (call $process_c (local.get $ctx) (local.get $idx) (local.get $status_ptr)))
          (return (local.get $dig))
        )
        (i32.const -1)
      )
    )
    (i32.store $mem (local.get $status_ptr) (local.get $err))
    (i64.xor (i64.const 0x0D04FA0170000000) (i64.extend_i32_s (local.get $err)))
  )
)
