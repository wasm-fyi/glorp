(module
  ;; Wasm 3.0 Exceptions (tag, try_table, throw) for singular EKF innovation
  ;; matrix guard and degenerate bounding-box sanity validation.
  (tag $SingularInnov (param i32))
  (tag $DegenerateBBox (param i32))

  (func $validate_pivot (param $abs_pivot f64) (param $row i32) (result i32)
    (if (f64.lt (local.get $abs_pivot) (f64.const 1e-9))
      (then (throw $SingularInnov (local.get $row)))
    )
    (i32.const 1)
  )

  (func $validate_bbox (param $w f64) (param $h f64) (param $det_id i32) (result i32)
    (if (i32.or (f64.le (local.get $w) (f64.const 0.5)) (f64.le (local.get $h) (f64.const 0.5)))
      (then (throw $DegenerateBBox (local.get $det_id)))
    )
    (i32.const 1)
  )

  ;; Returns 1 if pivot >= 1e-9, or -(row + 1) if singular exception caught
  (func (export "sort_guard_pivot") (param $abs_pivot f64) (param $row i32) (result i32)
    (local $r i32)
    (block $on_singular (result i32)
      (try_table (catch $SingularInnov $on_singular)
        (return (call $validate_pivot (local.get $abs_pivot) (local.get $row)))
      )
      (return (i32.const 0))
    )
    (local.set $r)
    (i32.sub (i32.const -1) (local.get $r))
  )

  ;; Returns 1 if bbox valid, or -(det_id + 100) if degenerate bbox exception caught
  (func (export "sort_guard_bbox") (param $w f64) (param $h f64) (param $det_id i32) (result i32)
    (local $id i32)
    (block $on_degen (result i32)
      (try_table (catch $DegenerateBBox $on_degen)
        (return (call $validate_bbox (local.get $w) (local.get $h) (local.get $det_id)))
      )
      (return (i32.const 0))
    )
    (local.set $id)
    (i32.sub (i32.const -100) (local.get $id))
  )
)
