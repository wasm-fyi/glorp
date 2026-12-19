(module
  (import "env" "memory" (memory $m0 1))

  ;; Wasm 3.0 Exception tags for degenerate zero-length convolution segments and collinear overlaps
  (tag $tag_degen_seg (param i32))
  (tag $tag_collinear (param i32))

  (func $check_seg_inner (param $len2 f64) (param $det f64) (param $seg_id i32) (result i32)
    (if (f64.lt (local.get $len2) (f64.const 1e-10))
      (then (throw $tag_degen_seg (local.get $seg_id)))
    )
    (if (f64.lt (f64.abs (local.get $det)) (f64.const 1e-12))
      (then (throw $tag_collinear (local.get $seg_id)))
    )
    (i32.const 0)
  )

  ;; Guarded Wasm 3.0 try_table dispatcher:
  ;;   0 = clean non-degenerate non-collinear intersection
  ;;   1 = degenerate zero-length segment caught
  ;;   2 = collinear / parallel segment pair caught
  (func (export "minkowski_guard_segment_exn")
    (param $len2 f64) (param $det f64) (param $seg_id i32) (result i32)
    (block $on_collinear (result i32)
      (block $on_degen (result i32)
        (try_table (result i32)
          (catch $tag_degen_seg $on_degen)
          (catch $tag_collinear $on_collinear)
          (call $check_seg_inner (local.get $len2) (local.get $det) (local.get $seg_id))
        )
        (return)
      )
      (drop)
      (return (i32.const 1))
    )
    (drop)
    (return (i32.const 2))
  )
)
