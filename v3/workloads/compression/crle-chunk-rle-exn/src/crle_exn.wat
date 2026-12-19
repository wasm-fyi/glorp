(module
  (import "env" "memory" (memory $mem 1))

  ;; Typed Wasm 3.0 exception tags for strict CRLE framing
  (tag $tag_truncated (param i32 i32))   ;; (in_pos, needed_bytes)
  (tag $tag_overrun (param i32 i32))     ;; (out_pos, cap)
  (tag $tag_bad_header (param i32))      ;; (bad_magic_or_len)

  ;; Tail-recursive packet step:
  ;;   ctrl >= 128 => repeat run of (ctrl & 0x7F) + 3 bytes
  ;;   ctrl <  128 => literal run of (ctrl & 0x7F) + 1 bytes
  (func $decode_packet
    (param $in_ptr i32) (param $in_end i32)
    (param $out_ptr i32) (param $out_pos i32) (param $out_cap i32)
    (result i32)
    (local $ctrl i32)
    (local $run i32)
    (local $val i32)

    (if (i32.ge_u (local.get $in_ptr) (local.get $in_end))
      (then (return (local.get $out_pos)))
    )

    (local.set $ctrl (i32.load8_u $mem (local.get $in_ptr)))
    (local.set $in_ptr (i32.add (local.get $in_ptr) (i32.const 1)))

    (if (i32.and (local.get $ctrl) (i32.const 0x80))
      (then
        ;; Repeat run
        (local.set $run (i32.add (i32.and (local.get $ctrl) (i32.const 0x7F)) (i32.const 3)))
        (if (i32.ge_u (local.get $in_ptr) (local.get $in_end))
          (then (throw $tag_truncated (local.get $in_ptr) (i32.const 1)))
        )
        (if (i32.gt_u (i32.add (local.get $out_pos) (local.get $run)) (local.get $out_cap))
          (then (throw $tag_overrun (i32.add (local.get $out_pos) (local.get $run)) (local.get $out_cap)))
        )
        (local.set $val (i32.load8_u $mem (local.get $in_ptr)))
        (memory.fill $mem
          (i32.add (local.get $out_ptr) (local.get $out_pos))
          (local.get $val)
          (local.get $run))
        (return_call $decode_packet
          (i32.add (local.get $in_ptr) (i32.const 1))
          (local.get $in_end)
          (local.get $out_ptr)
          (i32.add (local.get $out_pos) (local.get $run))
          (local.get $out_cap))
      )
      (else
        ;; Literal run
        (local.set $run (i32.add (i32.and (local.get $ctrl) (i32.const 0x7F)) (i32.const 1)))
        (if (i32.gt_u (i32.add (local.get $in_ptr) (local.get $run)) (local.get $in_end))
          (then (throw $tag_truncated (local.get $in_ptr) (local.get $run)))
        )
        (if (i32.gt_u (i32.add (local.get $out_pos) (local.get $run)) (local.get $out_cap))
          (then (throw $tag_overrun (i32.add (local.get $out_pos) (local.get $run)) (local.get $out_cap)))
        )
        (memory.copy $mem $mem
          (i32.add (local.get $out_ptr) (local.get $out_pos))
          (local.get $in_ptr)
          (local.get $run))
        (return_call $decode_packet
          (i32.add (local.get $in_ptr) (local.get $run))
          (local.get $in_end)
          (local.get $out_ptr)
          (i32.add (local.get $out_pos) (local.get $run))
          (local.get $out_cap))
      )
    )
    (i32.const 0)
  )

  (func $decode_frame_inner
    (param $frame_ptr i32) (param $frame_len i32) (param $out_ptr i32) (param $out_cap i32)
    (result i32)
    (local $magic i32)
    (local $raw_len i32)
    (local $pay_len i32)
    (local $in_end i32)
    (local $decoded i32)

    (if (i32.lt_u (local.get $frame_len) (i32.const 16))
      (then (throw $tag_truncated (local.get $frame_len) (i32.const 16)))
    )
    (local.set $magic (i32.load $mem (local.get $frame_ptr)))
    (if (i32.ne (local.get $magic) (i32.const 0x43524C45))
      (then (throw $tag_bad_header (local.get $magic)))
    )
    (local.set $raw_len (i32.load $mem (i32.add (local.get $frame_ptr) (i32.const 4))))
    (local.set $pay_len (i32.load $mem (i32.add (local.get $frame_ptr) (i32.const 8))))
    (if (i32.gt_u (local.get $raw_len) (local.get $out_cap))
      (then (throw $tag_overrun (local.get $raw_len) (local.get $out_cap)))
    )

    ;; Limit in_end to min(frame_len, 16 + pay_len)
    (local.set $in_end (i32.add (local.get $frame_ptr) (local.get $frame_len)))
    (if (i32.lt_u (i32.add (i32.const 16) (local.get $pay_len)) (local.get $frame_len))
      (then (local.set $in_end (i32.add (local.get $frame_ptr) (i32.add (i32.const 16) (local.get $pay_len)))))
    )

    (local.set $decoded
      (call $decode_packet
        (i32.add (local.get $frame_ptr) (i32.const 16))
        (local.get $in_end)
        (local.get $out_ptr)
        (i32.const 0)
        (local.get $out_cap)))

    (if (i32.ne (local.get $decoded) (local.get $raw_len))
      (then (throw $tag_truncated (local.get $decoded) (local.get $raw_len)))
    )
    (local.get $decoded)
  )

  (func (export "crle_decode_chunk_exn")
    (param $frame_ptr i32) (param $frame_len i32) (param $out_ptr i32) (param $out_cap i32)
    (result i32)
    (local $a i32)
    (local $b i32)

    (block $on_bad_hdr (result i32)
      (block $on_overrun (result i32 i32)
        (block $on_trunc (result i32 i32)
          (try_table
            (catch $tag_truncated $on_trunc)
            (catch $tag_overrun $on_overrun)
            (catch $tag_bad_header $on_bad_hdr)
            (return
              (call $decode_frame_inner
                (local.get $frame_ptr)
                (local.get $frame_len)
                (local.get $out_ptr)
                (local.get $out_cap)))
          )
        )
        ;; Caught $tag_truncated (a, b)
        (local.set $b)
        (local.set $a)
        (return (i32.sub (i32.const -10000) (i32.and (i32.xor (local.get $a) (local.get $b)) (i32.const 0x1FFF))))
      )
      ;; Caught $tag_overrun (a, b)
      (local.set $b)
      (local.set $a)
      (return (i32.sub (i32.const -20000) (i32.and (i32.add (local.get $a) (local.get $b)) (i32.const 0x1FFF))))
    )
    ;; Caught $tag_bad_header (a)
    (local.set $a)
    (i32.sub (i32.const -30000) (i32.and (local.get $a) (i32.const 0x1FFF)))
  )
)
