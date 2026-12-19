(module
  (import "env" "rtmp_parse_record_inner" (func $inner (param i32 i32 i32) (result i32)))

  ;; Wasm 3.0 exception tag carrying (ProtoErr code, byte_offset)
  (tag $rtmp_proto_err (param i32 i32))

  (func (export "rtmp_throw_proto_err") (param $code i32) (param $offset i32)
    (local.get $code)
    (local.get $offset)
    (throw $rtmp_proto_err)
  )

  ;; Guarded RTMP chunk record entry point using Wasm 3.0 try_table
  ;; Returns >= 0 on success (bytes consumed), or negative ProtoErr code on caught exception.
  (func (export "rtmp_parse_record_guarded")
    (param $sess i32) (param $buf i32) (param $len i32) (result i32)
    (local $err_code i32)
    (local $err_off i32)
    (block $on_proto_err (result i32 i32)
      (try_table (catch $rtmp_proto_err $on_proto_err)
        (return (call $inner (local.get $sess) (local.get $buf) (local.get $len)))
      )
      (return (i32.const 0))
    )
    (local.set $err_off)
    (local.set $err_code)
    (i32.sub (local.get $err_code) (i32.and (local.get $err_off) (i32.const 0)))
  )
)
