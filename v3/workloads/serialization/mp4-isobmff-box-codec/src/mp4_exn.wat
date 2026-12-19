(module
  ;; Wasm 3.0 Exception Tags for corrupt ISOBMFF box sizes and largesize overflow
  (tag $tag_box_too_small (param i32 i32))   ;; (fourcc, raw_size32)
  (tag $tag_largesize_err (param i32 i64))   ;; (fourcc, largesize64)
  (tag $tag_box_overrun (param i32 i64 i64)) ;; (fourcc, declared_size, parent_rem)

  ;; Inner box header validator that throws typed Wasm exceptions on corrupt ISOBMFF framing
  ;; Returns header_bytes (8 or 16) on valid box; throws otherwise.
  (func $check_box_inner
    (param $fourcc i32) (param $size32 i32) (param $largesize64 i64) (param $parent_rem i64)
    (result i32)
    (local $hdr_bytes i32)
    (local $actual_size i64)

    (if (i32.eq (local.get $size32) (i32.const 1))
      (then
        ;; 64-bit largesize box: requires 16-byte header and largesize >= 16
        (if (i64.lt_u (local.get $largesize64) (i64.const 16))
          (then (throw $tag_largesize_err (local.get $fourcc) (local.get $largesize64)))
        )
        (local.set $hdr_bytes (i32.const 16))
        (local.set $actual_size (local.get $largesize64))
      )
      (else
        (if (i32.eq (local.get $size32) (i32.const 0))
          (then
            ;; size==0 extends to EOF/parent_rem; parent_rem must be >= 8
            (if (i64.lt_u (local.get $parent_rem) (i64.const 8))
              (then (throw $tag_box_too_small (local.get $fourcc) (local.get $size32)))
            )
            (return (i32.const 8))
          )
        )
        (if (i32.lt_u (local.get $size32) (i32.const 8))
          (then (throw $tag_box_too_small (local.get $fourcc) (local.get $size32)))
        )
        (local.set $hdr_bytes (i32.const 8))
        (local.set $actual_size (i64.extend_i32_u (local.get $size32)))
      )
    )

    (if (i64.gt_u (local.get $actual_size) (local.get $parent_rem))
      (then (throw $tag_box_overrun (local.get $fourcc) (local.get $actual_size) (local.get $parent_rem)))
    )

    (local.get $hdr_bytes)
  )

  ;; Guarded entry point using Wasm 3.0 try_table + catch
  ;; Returns 8 or 16 on valid box header, or negative diagnostic code on caught exception
  (func (export "mp4_exn_check_box_header")
    (param $fourcc i32) (param $size32 i32) (param $largesize64 i64) (param $parent_rem i64)
    (result i32)
    (local $fcc i32)
    (local $s32 i32)
    (local $l64 i64)
    (local $rem i64)

    (block $on_overrun (result i32 i64 i64)
      (block $on_largesize (result i32 i64)
        (block $on_small (result i32 i32)
          (try_table
            (catch $tag_box_too_small $on_small)
            (catch $tag_largesize_err $on_largesize)
            (catch $tag_box_overrun $on_overrun)
            (return
              (call $check_box_inner
                (local.get $fourcc)
                (local.get $size32)
                (local.get $largesize64)
                (local.get $parent_rem)))
          )
        )
        (local.set $s32) (local.set $fcc)
        (return (i32.sub (i32.const -1000) (i32.xor (i32.and (local.get $fcc) (i32.const 0xFF)) (local.get $s32))))
      )
      (local.set $l64) (local.set $fcc)
      (return (i32.sub (i32.const -2000) (i32.and (i32.wrap_i64 (local.get $l64)) (i32.const 0xFF))))
    )
    (local.set $rem) (local.set $l64) (local.set $fcc)
    (i32.sub (i32.const -3000) (i32.and (i32.wrap_i64 (i64.sub (local.get $l64) (local.get $rem))) (i32.const 0xFFFF)))
  )
)
