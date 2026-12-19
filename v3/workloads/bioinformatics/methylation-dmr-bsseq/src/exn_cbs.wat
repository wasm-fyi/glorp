(module
  (import "env" "nim_cbs_scan_raw" (func $nim_cbs_scan_raw (param i32 i32 i32) (result i64)))
  (import "env" "nim_write_ab" (func $nim_write_ab (param i32 i32 i32)))

  ;; Wasm 3.0 typed exception for degenerate / zero-variance bisulfite-seq segments
  (tag $DegenerateSegment (param i32 i32))

  (global $exn_caught (mut i32) (i32.const 0))

  (func (export "exn_cbs_reset")
    (global.set $exn_caught (i32.const 0))
  )

  (func (export "exn_cbs_caught") (result i32)
    (global.get $exn_caught)
  )

  (func (export "cbs_throw_degenerate") (param $l i32) (param $r i32)
    (throw $DegenerateSegment (local.get $l) (local.get $r))
  )

  ;; Multivalue helper returning (is_valid: i32, stat_scaled: i64)
  ;; via Wasm 3.0 try_table exception handling
  (func $cbs_eval_multivalue (param $l i32) (param $r i32) (param $out_ab i32) (result i32 i64)
    (local $stat i64)
    (local $cl i32)
    (local $cr i32)
    (block $on_degen (result i32 i32)
      (try_table (result i64)
        (catch $DegenerateSegment $on_degen)
        (call $nim_cbs_scan_raw (local.get $l) (local.get $r) (local.get $out_ab))
      )
      (local.set $stat)
      (return (i32.const 1) (local.get $stat))
    )
    (local.set $cr)
    (local.set $cl)
    (global.set $exn_caught (i32.add (global.get $exn_caught) (i32.const 1)))
    (call $nim_write_ab (local.get $out_ab) (local.get $cl) (local.get $cl))
    (return (i32.const 0) (i64.const 0))
  )

  ;; Exported bridge unpacking multivalue (valid, stat) for Nim caller
  (func (export "cbs_scan_guarded") (param $l i32) (param $r i32) (param $out_ab i32) (result i64)
    (local $valid i32)
    (local $stat i64)
    (call $cbs_eval_multivalue (local.get $l) (local.get $r) (local.get $out_ab))
    (local.set $stat)
    (local.set $valid)
    (if (i32.eqz (local.get $valid))
      (then (return (i64.const 0)))
    )
    (local.get $stat)
  )

  ;; Nontrapping float-to-int helper
  (func (export "sat_f64_to_i32") (param $v f64) (result i32)
    (i32.trunc_sat_f64_s (local.get $v))
  )
)
