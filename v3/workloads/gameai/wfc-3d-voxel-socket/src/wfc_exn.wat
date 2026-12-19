(module
  (import "main" "memory" (memory $m0 1))
  (import "main" "wfc_propagate_inner" (func $wfc_propagate_inner (param i32) (result i32)))

  ;; Wasm 3.0 exception tag carrying (cell_idx, dir) on WFC domain wipeout
  (tag $tag_wfc_contradiction (param i32 i32))

  ;; Called by C propagator when a voxel domain reaches 0 possibilities
  (func (export "wfc_throw_contradiction") (param $cell i32) (param $dir i32)
    (throw $tag_wfc_contradiction (local.get $cell) (local.get $dir))
  )

  ;; Wraps C propagation inside a Wasm 3.0 try_table catch block.
  ;; Returns 0 on consistent propagation, or -(cell_idx + 1) on caught contradiction,
  ;; writing packed (cell, dir) telemetry into *out_info_ptr.
  (func (export "wfc_try_propagate") (param $seed_cell i32) (param $out_info_ptr i32) (result i32)
    (local $cell i32)
    (local $dir i32)
    (block $on_contradict (result i32 i32)
      (try_table (result i32) (catch $tag_wfc_contradiction $on_contradict)
        (call $wfc_propagate_inner (local.get $seed_cell))
      )
      (return)
    )
    (local.set $dir)
    (local.set $cell)
    (i32.store $m0 (local.get $out_info_ptr) (i32.or (i32.shl (local.get $dir) (i32.const 16)) (local.get $cell)))
    (i32.sub (i32.const -1) (local.get $cell))
  )
)
