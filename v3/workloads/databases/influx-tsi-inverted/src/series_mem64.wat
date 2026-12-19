(module
  ;; Wasm 3.0 Memory64 Series File:
  ;; Record layout (32 bytes each starting at byte offset 64):
  ;;   +0:  i64 series_id
  ;;   +8:  i64 meas_hash
  ;;   +16: i64 tag_fp
  ;;   +24: i32 epoch
  ;;   +28: i32 flags (bit 0 = live, bit 1 = tombstone)
  (memory $sfile i64 32 512)
  (global $cursor (mut i64) (i64.const 64))
  (global $count (mut i32) (i32.const 0))

  (func (export "sfile_reset")
    (global.set $cursor (i64.const 64))
    (global.set $count (i32.const 0))
  )

  (func (export "sfile_append_record")
    (param $sid i64) (param $meas_h i64) (param $tag_fp i64) (param $epoch i32) (result i64)
    (local $off i64)
    (local $need_pages i64)
    (local $cur_pages i64)
    (local.set $off (global.get $cursor))
    (local.set $need_pages (i64.shr_u (i64.add (local.get $off) (i64.const 65567)) (i64.const 16)))
    (local.set $cur_pages (memory.size $sfile))
    (if (i64.gt_u (local.get $need_pages) (local.get $cur_pages))
      (then
        (drop (memory.grow $sfile (i64.sub (local.get $need_pages) (local.get $cur_pages))))
      )
    )
    (i64.store $sfile (local.get $off) (local.get $sid))
    (i64.store $sfile (i64.add (local.get $off) (i64.const 8)) (local.get $meas_h))
    (i64.store $sfile (i64.add (local.get $off) (i64.const 16)) (local.get $tag_fp))
    (i32.store $sfile (i64.add (local.get $off) (i64.const 24)) (local.get $epoch))
    (i32.store $sfile (i64.add (local.get $off) (i64.const 28)) (i32.const 1))
    (global.set $cursor (i64.add (local.get $off) (i64.const 32)))
    (global.set $count (i32.add (global.get $count) (i32.const 1)))
    (local.get $off)
  )

  (func (export "sfile_get_series_id") (param $off i64) (result i64)
    (i64.load $sfile (local.get $off))
  )

  (func (export "sfile_get_tag_fp") (param $off i64) (result i64)
    (i64.load $sfile (i64.add (local.get $off) (i64.const 16)))
  )

  (func (export "sfile_mark_tombstone") (param $off i64)
    (i32.store $sfile (i64.add (local.get $off) (i64.const 28)) (i32.const 2))
  )

  (func (export "sfile_scan_live_digest") (result i64)
    (local $i i32)
    (local $n i32)
    (local $off i64)
    (local $flags i32)
    (local $acc i64)
    (local.set $n (global.get $count))
    (local.set $i (i32.const 0))
    (local.set $acc (i64.const -3750763034362895579))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $off (i64.add (i64.const 64) (i64.mul (i64.extend_i32_u (local.get $i)) (i64.const 32))))
        (local.set $flags (i32.load $sfile (i64.add (local.get $off) (i64.const 28))))
        (if (i32.eq (local.get $flags) (i32.const 1))
          (then
            (local.set $acc
              (i64.mul
                (i64.xor
                  (local.get $acc)
                  (i64.xor
                    (i64.load $sfile (local.get $off))
                    (i64.load $sfile (i64.add (local.get $off) (i64.const 16)))
                  )
                )
                (i64.const 1099511628211)
              )
            )
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $acc)
  )
)
