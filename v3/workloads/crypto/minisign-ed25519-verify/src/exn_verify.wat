(module
  (import "env" "memory" (memory $mem0 1))
  (import "env" "c_verify_parse" (func $c_verify_parse (param i32) (result i32)))
  (import "env" "c_check_key_id" (func $c_check_key_id (param i32) (result i32)))
  (import "env" "c_get_key_id" (func $c_get_key_id (param i32) (param i32) (result i64)))
  (import "env" "c_verify_primary_sig" (func $c_verify_primary_sig (param i32) (result i32)))
  (import "env" "c_verify_global_sig" (func $c_verify_global_sig (param i32) (result i32)))
  (import "env" "c_zeroize_ctx" (func $c_zeroize_ctx (param i32)))

  ;; Wasm 3.0 typed exception tags
  (tag $exn_parse_err (param i32))
  (tag $exn_key_id_mismatch (param i64 i64))
  (tag $exn_primary_forgery (param i32))
  (tag $exn_global_forgery (param i32))

  (func $run_checks (param $ctx i32)
    (local $rc i32)
    (local.set $rc (call $c_verify_parse (local.get $ctx)))
    (if (i32.ne (local.get $rc) (i32.const 0))
      (then (throw $exn_parse_err (local.get $rc)))
    )

    (local.set $rc (call $c_check_key_id (local.get $ctx)))
    (if (i32.ne (local.get $rc) (i32.const 0))
      (then
        (throw $exn_key_id_mismatch
          (call $c_get_key_id (local.get $ctx) (i32.const 0))
          (call $c_get_key_id (local.get $ctx) (i32.const 1))
        )
      )
    )

    ;; Inner try_table demonstrates catch_ref + throw_ref fail-closed propagation
    (block $on_forgery (result i32 exnref)
      (try_table
        (catch_ref $exn_primary_forgery $on_forgery)
        (local.set $rc (call $c_verify_primary_sig (local.get $ctx)))
        (if (i32.ne (local.get $rc) (i32.const 0))
          (then (throw $exn_primary_forgery (local.get $rc)))
        )
        (local.set $rc (call $c_verify_global_sig (local.get $ctx)))
        (if (i32.ne (local.get $rc) (i32.const 0))
          (then (throw $exn_global_forgery (local.get $rc)))
        )
        (return)
      )
      (unreachable)
    )
    ;; Re-throw preserved primary forgery exnref after zeroizing sensitive state
    (call $c_zeroize_ctx (local.get $ctx))
    (throw_ref)
  )

  ;; Returns 0 on valid verification, or:
  ;;   1: parse error
  ;;   2: key-ID mismatch
  ;;   3: primary signature forgery
  ;;   4: global signature (trusted comment) forgery
  (func (export "wasm_verify_minisign") (param $ctx i32) (result i32)
    (local $p_err i32)
    (local $id_a i64)
    (local $id_b i64)
    (block $caught_global (result i32)
      (block $caught_primary (result i32)
        (block $caught_keyid (result i64 i64)
          (block $caught_parse (result i32)
            (try_table
              (catch $exn_parse_err $caught_parse)
              (catch $exn_key_id_mismatch $caught_keyid)
              (catch $exn_primary_forgery $caught_primary)
              (catch $exn_global_forgery $caught_global)
              (call $run_checks (local.get $ctx))
              (return (i32.const 0))
            )
            (return (i32.const 0))
          )
          (local.set $p_err)
          (call $c_zeroize_ctx (local.get $ctx))
          (return (i32.const 1))
        )
        (local.set $id_b)
        (local.set $id_a)
        (call $c_zeroize_ctx (local.get $ctx))
        (return (i32.const 2))
      )
      (local.set $p_err)
      (return (i32.const 3))
    )
    (local.set $p_err)
    (call $c_zeroize_ctx (local.get $ctx))
    (i32.const 4)
  )
)
