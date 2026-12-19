(module
  (tag $tag_antipodal (param i32))
  (tag $tag_polar_clip (param i32))

  (func $validate_lat_lon (param $kind i32) (param $idx i32)
    (if (i32.eq (local.get $kind) (i32.const 1))
      (then (throw $tag_polar_clip (local.get $idx)))
    )
    (if (i32.eq (local.get $kind) (i32.const 2))
      (then (throw $tag_antipodal (local.get $idx)))
    )
  )

  ;; Guarded projection check using Wasm 3.0 try_table + typed exception tags.
  ;; Returns 0 if clean, 1 if polar-clamped, 2 if antipodal-skipped.
  (func (export "geo_guard_proj") (param $kind i32) (param $idx i32) (result i32)
    (local $caught i32)
    (block $on_polar (result i32)
      (block $on_antipodal (result i32)
        (try_table
          (catch $tag_polar_clip $on_polar)
          (catch $tag_antipodal $on_antipodal)
          (call $validate_lat_lon (local.get $kind) (local.get $idx))
          (return (i32.const 0))
        )
        (return (i32.const 0))
      )
      (local.set $caught)
      (return (i32.add (i32.const 2) (i32.and (local.get $caught) (i32.const 0))))
    )
    (local.set $caught)
    (i32.add (i32.const 1) (i32.and (local.get $caught) (i32.const 0)))
  )
)
