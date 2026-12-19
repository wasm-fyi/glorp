(module
  (import "env" "memory" (memory $mem0 i64 1))

  (tag $tag_corrupt_header (param i32 i32))
  (tag $tag_truncated_stream (param i64 i64))
  (tag $tag_decode_fail (param i32))

  (global $exn_count (mut i32) (i32.const 0))
  (global $exn_digest (mut i64) (i64.const 0xcbf29ce484222325))

  (func (export "exn_codec_reset")
    (global.set $exn_count (i32.const 0))
    (global.set $exn_digest (i64.const 0xcbf29ce484222325))
  )

  (func $mix64 (param $v i64)
    (global.set $exn_digest
      (i64.mul
        (i64.xor (global.get $exn_digest) (local.get $v))
        (i64.const 0x100000001b3)))
  )

  ;; Inner staging worker that throws Wasm 3.0 exceptions on invalid/truncated streams
  (func $stage_checked (param $src i64) (param $src_len i64) (param $dst i64) (param $dst_cap i64) (param $expected_hi i32)
    (local $b0 i32)
    (if (i64.lt_u (local.get $src_len) (i64.const 4))
      (then
        (throw $tag_truncated_stream (local.get $src_len) (i64.const 4))
      )
    )
    (if (i64.gt_u (local.get $src_len) (local.get $dst_cap))
      (then
        (throw $tag_truncated_stream (local.get $src_len) (local.get $dst_cap))
      )
    )
    (local.set $b0 (i32.load8_u $mem0 (local.get $src)))
    (if (i32.ne (i32.and (local.get $b0) (i32.const 0xf0)) (local.get $expected_hi))
      (then
        (throw $tag_corrupt_header (local.get $b0) (local.get $expected_hi))
      )
    )
    ;; Bulk-memory copy in 64-bit address space (memory64 + bulk-memory)
    (memory.copy $mem0 $mem0 (local.get $dst) (local.get $src) (local.get $src_len))
  )

  ;; Outer try_table with catch_ref + throw_ref rethrow & recovery
  (func (export "exn_stage_stream")
    (param $src i64) (param $src_len i64) (param $dst i64) (param $dst_cap i64) (param $expected_hi i32) (param $decode_rc i32)
    (result i32)
    (local $ex exnref)
    (local $a32 i32)
    (local $b32 i32)
    (local $a64 i64)
    (local $b64 i64)

    (block $outer_fail (result i32)
      (try_table (catch $tag_decode_fail $outer_fail)
        (block $on_corrupt (result i32 i32 exnref)
          (block $on_trunc (result i64 i64 exnref)
            (try_table
              (catch_ref $tag_corrupt_header $on_corrupt)
              (catch_ref $tag_truncated_stream $on_trunc)
              (call $stage_checked (local.get $src) (local.get $src_len) (local.get $dst) (local.get $dst_cap) (local.get $expected_hi))
              (if (i32.ne (local.get $decode_rc) (i32.const 0))
                (then
                  (throw $tag_decode_fail (local.get $decode_rc))
                )
              )
              (return (i32.const 0))
            )
            (unreachable)
          )
          ;; Caught truncated_stream with exnref
          (local.set $ex)
          (local.set $b64)
          (local.set $a64)
          (global.set $exn_count (i32.add (global.get $exn_count) (i32.const 1)))
          (call $mix64 (i64.xor (local.get $a64) (local.get $b64)))
          ;; Zero destination slice safely via bulk-memory fill before returning error code
          (memory.fill $mem0 (local.get $dst) (i32.const 0) (i64.const 16))
          (return (i32.const -2))
        )
        ;; Caught corrupt_header with exnref
        (local.set $ex)
        (local.set $b32)
        (local.set $a32)
        (global.set $exn_count (i32.add (global.get $exn_count) (i32.const 1)))
        (call $mix64 (i64.extend_i32_u (i32.xor (local.get $a32) (i32.shl (local.get $b32) (i32.const 8)))))
        (if (i32.ne (local.get $decode_rc) (i32.const 0))
          (then
            ;; Re-throw as decode failure or rethrow ref if decode_rc < -10
            (if (i32.lt_s (local.get $decode_rc) (i32.const -10))
              (then (throw_ref (local.get $ex)))
            )
            (throw $tag_decode_fail (local.get $decode_rc))
          )
        )
        (return (i32.const -1))
      )
      (unreachable)
    )
    (local.set $a32)
    (global.set $exn_count (i32.add (global.get $exn_count) (i32.const 1)))
    (call $mix64 (i64.extend_i32_s (local.get $a32)))
    (local.get $a32)
  )

  (func (export "exn_get_digest") (result i64)
    (i64.xor (global.get $exn_digest) (i64.extend_i32_u (global.get $exn_count)))
  )
)
