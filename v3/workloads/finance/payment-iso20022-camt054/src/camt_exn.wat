(module
  ;; ==========================================================================
  ;; Wasm 3.0 Exception-Handling Guard for Streaming ISO 20022 camt.054 Parser.
  ;;
  ;; When the SAX-style XML parser encounters a mismatched closing tag,
  ;; invalid decimal amount, truncated <Ntry>, or stack overflow, it invokes
  ;; `wat_throw_malformed(err_code, pos)` which throws a typed Wasm 3.0
  ;; exception `(tag $malformed_camt (param i32 i32))`.
  ;; `wat_guarded_parse_ntry` catches `$malformed_camt` via `try_table` and
  ;; delegates resynchronization to `nim_recover_ntry(ctx, err_code, pos)`.
  ;; ==========================================================================

  (import "env" "nim_parse_ntry_step" (func $nim_parse_ntry_step (param i32) (result i32)))
  (import "env" "nim_recover_ntry" (func $nim_recover_ntry (param i32 i32 i32) (result i32)))

  (tag $malformed_camt (param i32 i32))

  (func (export "wat_throw_malformed") (param $err_code i32) (param $pos i32)
    (throw $malformed_camt (local.get $err_code) (local.get $pos))
  )

  ;; Returns >= 0 on clean step completion (1 = entry parsed, 0 = EOF),
  ;; or recovered status from `nim_recover_ntry` if `$malformed_camt` was caught.
  (func (export "wat_guarded_parse_ntry") (param $ctx i32) (result i32)
    (local $err_code i32)
    (local $pos i32)
    (block $on_malformed (result i32 i32)
      (try_table (result i32) (catch $malformed_camt $on_malformed)
        (call $nim_parse_ntry_step (local.get $ctx))
      )
      (return)
    )
    (local.set $pos)
    (local.set $err_code)
    (call $nim_recover_ntry (local.get $ctx) (local.get $err_code) (local.get $pos))
  )
)
