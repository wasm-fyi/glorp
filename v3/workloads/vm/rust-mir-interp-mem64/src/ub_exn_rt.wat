(module
  (import "env" "mir_run_prog_cb" (func $mir_run_prog_cb (param i32) (result i64)))
  (import "env" "mir_on_ub_caught" (func $mir_on_ub_caught (param i32 i64)))

  ;; Wasm 3.0 exception tag for Miri Stacked Borrows Undefined Behavior: (ub_code, packed_prov)
  (tag $ub_exn (param i32 i64))

  (global $ub_throws (mut i32) (i32.const 0))

  (func (export "ub_reset")
    (global.set $ub_throws (i32.const 0))
  )

  (func (export "ub_throw") (param $code i32) (param $prov i64)
    (global.set $ub_throws (i32.add (global.get $ub_throws) (i32.const 1)))
    (throw $ub_exn (local.get $code) (local.get $prov))
  )

  ;; Executes MIR program idx under Wasm 3.0 try_table; catches UB exceptions and invokes callback
  (func (export "ub_try_run") (param $prog_idx i32) (result i64)
    (local $code i32)
    (local $prov i64)
    (block $on_ub (result i32 i64)
      (try_table (catch $ub_exn $on_ub)
        (return (call $mir_run_prog_cb (local.get $prog_idx)))
      )
    )
    (local.set $prov)
    (local.set $code)
    (call $mir_on_ub_caught (local.get $code) (local.get $prov))
    (i64.or
      (i64.shl (i64.extend_i32_u (local.get $code)) (i64.const 48))
      (i64.and (local.get $prov) (i64.const 0x0000FFFFFFFFFFFF))
    )
  )

  (func (export "ub_stat_throws") (result i32)
    (global.get $ub_throws)
  )
)
