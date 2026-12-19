(module
  (import "env" "memory" (memory $m0 1))
  ;; Dedicated auxiliary linear memory for 5-face hemicube Z-buffer + Patch-ID framebuffer
  ;; Layout:
  ;;   0x0000..0x3FFF : f32 depth[1728]
  ;;   0x4000..0x7FFF : i32 patch_id[1728]
  (memory $zbuf_mem 1)

  ;; Extended-const pixel count: 24*24 + 4*24*12 = 1728 pixels
  (global $HC_PIXELS i32 (i32.add (i32.mul (i32.const 24) (i32.const 24)) (i32.mul (i32.const 4) (i32.mul (i32.const 24) (i32.const 12)))))
  (global $ID_BASE i32 (i32.mul (i32.const 16) (i32.const 1024)))

  ;; Wasm 3.0 exception tag for form-factor energy conservation guard (row sum > 1.05)
  (tag $tag_row_sum (param f32))
  (global $sum_clamped (mut i32) (i32.const 0))

  (func (export "hc_v3_reset")
    (global.set $sum_clamped (i32.const 0))
    (memory.fill $zbuf_mem (i32.const 0) (i32.const 0) (i32.const 32768))
  )

  (func (export "hc_zbuf_clear")
    (local $i i32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (global.get $HC_PIXELS)))
        (f32.store $zbuf_mem (i32.shl (local.get $i) (i32.const 2)) (f32.const 1e30))
        (i32.store $zbuf_mem (i32.add (global.get $ID_BASE) (i32.shl (local.get $i) (i32.const 2))) (i32.const -1))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  (func (export "hc_zbuf_test_write") (param $pix i32) (param $depth f32) (param $patch_id i32)
    (local $off i32)
    (local $cur f32)
    (local.set $off (i32.shl (local.get $pix) (i32.const 2)))
    (local.set $cur (f32.load $zbuf_mem (local.get $off)))
    (if (f32.lt (local.get $depth) (local.get $cur))
      (then
        (f32.store $zbuf_mem (local.get $off) (local.get $depth))
        (i32.store $zbuf_mem (i32.add (global.get $ID_BASE) (local.get $off)) (local.get $patch_id))
      )
    )
  )

  (func (export "hc_zbuf_read_id") (param $pix i32) (result i32)
    (i32.load $zbuf_mem (i32.add (global.get $ID_BASE) (i32.shl (local.get $pix) (i32.const 2))))
  )

  (func $check_sum_inner (param $s f32) (result f32)
    (if (f32.gt (local.get $s) (f32.const 1.02))
      (then (throw $tag_row_sum (local.get $s)))
    )
    (local.get $s)
  )

  ;; Uses Wasm 3.0 `try_table` exception handling to normalize over-unity hemicube discrete rows
  (func (export "hc_guard_row_sum") (param $s f32) (result f32)
    (local $v f32)
    (block $on_over (result f32)
      (try_table (catch $tag_row_sum $on_over)
        (return (call $check_sum_inner (local.get $s)))
      )
      (unreachable)
    )
    (local.set $v)
    (global.set $sum_clamped (i32.add (global.get $sum_clamped) (i32.const 1)))
    (f32.const 1.0)
  )

  (func (export "hc_clamped_rows") (result i32)
    (global.get $sum_clamped)
  )
)
