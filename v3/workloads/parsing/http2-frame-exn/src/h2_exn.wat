(module
  (import "env" "memory" (memory $mem 1))

  ;; Typed Wasm 3.0 Exception Tags matching RFC 9113 HTTP/2 Error Codes
  (tag $PROTOCOL_ERROR (param i32 i32))     ;; (frame_type, stream_id)
  (tag $FRAME_SIZE_ERROR (param i32 i32))   ;; (frame_type, length)
  (tag $FLOW_CONTROL_ERROR (param i32 i32)) ;; (stream_id, detail)
  (tag $COMPRESSION_ERROR (param i32 i32))  ;; (offset, reason)

  (func $read_u24_be (param $p i32) (result i32)
    (i32.or
      (i32.shl (i32.load8_u $mem (local.get $p)) (i32.const 16))
      (i32.or
        (i32.shl (i32.load8_u $mem (i32.add (local.get $p) (i32.const 1))) (i32.const 8))
        (i32.load8_u $mem (i32.add (local.get $p) (i32.const 2)))
      )
    )
  )

  (func $read_u32_be (param $p i32) (result i32)
    (i32.or
      (i32.shl (i32.load8_u $mem (local.get $p)) (i32.const 24))
      (i32.or
        (i32.shl (i32.load8_u $mem (i32.add (local.get $p) (i32.const 1))) (i32.const 16))
        (i32.or
          (i32.shl (i32.load8_u $mem (i32.add (local.get $p) (i32.const 2))) (i32.const 8))
          (i32.load8_u $mem (i32.add (local.get $p) (i32.const 3)))
        )
      )
    )
  )

  (func $validate_frame_inner (param $hdr_ptr i32) (param $max_frame_size i32) (param $avail i32) (result i32)
    (local $len i32)
    (local $ftype i32)
    (local $flags i32)
    (local $sid i32)
    (local $pay i32)
    (local $pad_len i32)
    (local $min_len i32)
    (local $dep i32)
    (local $inc i32)

    (if (i32.lt_u (local.get $avail) (i32.const 9))
      (then (throw $FRAME_SIZE_ERROR (i32.const 255) (local.get $avail)))
    )

    (local.set $len (call $read_u24_be (local.get $hdr_ptr)))
    (local.set $ftype (i32.load8_u $mem (i32.add (local.get $hdr_ptr) (i32.const 3))))
    (local.set $flags (i32.load8_u $mem (i32.add (local.get $hdr_ptr) (i32.const 4))))
    (local.set $sid (i32.and (call $read_u32_be (i32.add (local.get $hdr_ptr) (i32.const 5))) (i32.const 0x7FFFFFFF)))
    (local.set $pay (i32.add (local.get $hdr_ptr) (i32.const 9)))

    (if (i32.gt_u (local.get $len) (local.get $max_frame_size))
      (then (throw $FRAME_SIZE_ERROR (local.get $ftype) (local.get $len)))
    )
    (if (i32.gt_u (i32.add (local.get $len) (i32.const 9)) (local.get $avail))
      (then (throw $FRAME_SIZE_ERROR (local.get $ftype) (local.get $len)))
    )

    ;; 0: DATA
    (if (i32.eq (local.get $ftype) (i32.const 0))
      (then
        (if (i32.eqz (local.get $sid))
          (then (throw $PROTOCOL_ERROR (local.get $ftype) (local.get $sid)))
        )
        (if (i32.and (local.get $flags) (i32.const 0x08)) ;; PADDED
          (then
            (if (i32.eqz (local.get $len))
              (then (throw $FRAME_SIZE_ERROR (local.get $ftype) (local.get $len)))
            )
            (local.set $pad_len (i32.load8_u $mem (local.get $pay)))
            (if (i32.ge_u (local.get $pad_len) (local.get $len))
              (then (throw $PROTOCOL_ERROR (local.get $ftype) (local.get $pad_len)))
            )
          )
        )
        (return (local.get $len))
      )
    )

    ;; 1: HEADERS
    (if (i32.eq (local.get $ftype) (i32.const 1))
      (then
        (if (i32.eqz (local.get $sid))
          (then (throw $PROTOCOL_ERROR (local.get $ftype) (local.get $sid)))
        )
        (local.set $min_len (i32.const 0))
        (if (i32.and (local.get $flags) (i32.const 0x08)) ;; PADDED
          (then
            (if (i32.lt_u (local.get $len) (i32.const 1))
              (then (throw $FRAME_SIZE_ERROR (local.get $ftype) (local.get $len)))
            )
            (local.set $pad_len (i32.load8_u $mem (local.get $pay)))
            (local.set $min_len (i32.add (i32.const 1) (local.get $pad_len)))
            (local.set $pay (i32.add (local.get $pay) (i32.const 1)))
          )
        )
        (if (i32.and (local.get $flags) (i32.const 0x20)) ;; PRIORITY
          (then
            (local.set $min_len (i32.add (local.get $min_len) (i32.const 5)))
            (if (i32.gt_u (local.get $min_len) (local.get $len))
              (then (throw $FRAME_SIZE_ERROR (local.get $ftype) (local.get $len)))
            )
            (local.set $dep (i32.and (call $read_u32_be (local.get $pay)) (i32.const 0x7FFFFFFF)))
            (if (i32.eq (local.get $dep) (local.get $sid))
              (then (throw $PROTOCOL_ERROR (local.get $ftype) (local.get $sid)))
            )
          )
        )
        (if (i32.gt_u (local.get $min_len) (local.get $len))
          (then (throw $PROTOCOL_ERROR (local.get $ftype) (local.get $min_len)))
        )
        (return (local.get $len))
      )
    )

    ;; 2: PRIORITY
    (if (i32.eq (local.get $ftype) (i32.const 2))
      (then
        (if (i32.eqz (local.get $sid)) (then (throw $PROTOCOL_ERROR (local.get $ftype) (local.get $sid))))
        (if (i32.ne (local.get $len) (i32.const 5)) (then (throw $FRAME_SIZE_ERROR (local.get $ftype) (local.get $len))))
        (local.set $dep (i32.and (call $read_u32_be (local.get $pay)) (i32.const 0x7FFFFFFF)))
        (if (i32.eq (local.get $dep) (local.get $sid)) (then (throw $PROTOCOL_ERROR (local.get $ftype) (local.get $sid))))
        (return (local.get $len))
      )
    )

    ;; 3: RST_STREAM
    (if (i32.eq (local.get $ftype) (i32.const 3))
      (then
        (if (i32.eqz (local.get $sid)) (then (throw $PROTOCOL_ERROR (local.get $ftype) (local.get $sid))))
        (if (i32.ne (local.get $len) (i32.const 4)) (then (throw $FRAME_SIZE_ERROR (local.get $ftype) (local.get $len))))
        (return (local.get $len))
      )
    )

    ;; 4: SETTINGS
    (if (i32.eq (local.get $ftype) (i32.const 4))
      (then
        (if (i32.ne (local.get $sid) (i32.const 0)) (then (throw $PROTOCOL_ERROR (local.get $ftype) (local.get $sid))))
        (if (i32.and (local.get $flags) (i32.const 0x01)) ;; ACK
          (then
            (if (i32.ne (local.get $len) (i32.const 0)) (then (throw $FRAME_SIZE_ERROR (local.get $ftype) (local.get $len))))
          )
          (else
            (if (i32.ne (i32.rem_u (local.get $len) (i32.const 6)) (i32.const 0))
              (then (throw $FRAME_SIZE_ERROR (local.get $ftype) (local.get $len)))
            )
          )
        )
        (return (local.get $len))
      )
    )

    ;; 6: PING
    (if (i32.eq (local.get $ftype) (i32.const 6))
      (then
        (if (i32.ne (local.get $sid) (i32.const 0)) (then (throw $PROTOCOL_ERROR (local.get $ftype) (local.get $sid))))
        (if (i32.ne (local.get $len) (i32.const 8)) (then (throw $FRAME_SIZE_ERROR (local.get $ftype) (local.get $len))))
        (return (local.get $len))
      )
    )

    ;; 7: GOAWAY
    (if (i32.eq (local.get $ftype) (i32.const 7))
      (then
        (if (i32.ne (local.get $sid) (i32.const 0)) (then (throw $PROTOCOL_ERROR (local.get $ftype) (local.get $sid))))
        (if (i32.lt_u (local.get $len) (i32.const 8)) (then (throw $FRAME_SIZE_ERROR (local.get $ftype) (local.get $len))))
        (return (local.get $len))
      )
    )

    ;; 8: WINDOW_UPDATE
    (if (i32.eq (local.get $ftype) (i32.const 8))
      (then
        (if (i32.ne (local.get $len) (i32.const 4)) (then (throw $FRAME_SIZE_ERROR (local.get $ftype) (local.get $len))))
        (local.set $inc (i32.and (call $read_u32_be (local.get $pay)) (i32.const 0x7FFFFFFF)))
        (if (i32.eqz (local.get $inc)) (then (throw $PROTOCOL_ERROR (local.get $ftype) (local.get $sid))))
        (return (local.get $len))
      )
    )

    ;; 9: CONTINUATION
    (if (i32.eq (local.get $ftype) (i32.const 9))
      (then
        (if (i32.eqz (local.get $sid)) (then (throw $PROTOCOL_ERROR (local.get $ftype) (local.get $sid))))
        (return (local.get $len))
      )
    )

    (local.get $len)
  )

  ;; Guarded HTTP/2 frame validator: returns >= 0 (payload len) or negative tagged error
  ;; -0x10000000 | ... => PROTOCOL_ERROR
  ;; -0x20000000 | ... => FRAME_SIZE_ERROR
  ;; -0x30000000 | ... => FLOW_CONTROL_ERROR
  ;; -0x40000000 | ... => COMPRESSION_ERROR
  (func (export "h2_validate_frame_exn") (param $hdr_ptr i32) (param $max_frame_size i32) (param $avail i32) (result i32)
    (local $a i32)
    (local $b i32)
    (block $on_comp (result i32 i32)
      (block $on_flow (result i32 i32)
        (block $on_size (result i32 i32)
          (block $on_proto (result i32 i32)
            (try_table
              (catch $PROTOCOL_ERROR $on_proto)
              (catch $FRAME_SIZE_ERROR $on_size)
              (catch $FLOW_CONTROL_ERROR $on_flow)
              (catch $COMPRESSION_ERROR $on_comp)
              (return (call $validate_frame_inner (local.get $hdr_ptr) (local.get $max_frame_size) (local.get $avail)))
            )
          )
          (local.set $b)
          (local.set $a)
          (return (i32.or (i32.const 0x90000000) (i32.or (i32.shl (local.get $a) (i32.const 16)) (i32.and (local.get $b) (i32.const 0xFFFF)))))
        )
        (local.set $b)
        (local.set $a)
        (return (i32.or (i32.const 0xA0000000) (i32.or (i32.shl (local.get $a) (i32.const 16)) (i32.and (local.get $b) (i32.const 0xFFFF)))))
      )
      (local.set $b)
      (local.set $a)
      (return (i32.or (i32.const 0xB0000000) (i32.or (i32.shl (local.get $a) (i32.const 16)) (i32.and (local.get $b) (i32.const 0xFFFF)))))
    )
    (local.set $b)
    (local.set $a)
    (i32.or (i32.const 0xC0000000) (i32.or (i32.shl (local.get $a) (i32.const 16)) (i32.and (local.get $b) (i32.const 0xFFFF))))
  )

  ;; Guarded SETTINGS / window-flow / HPACK check throwing typed tags
  (func $check_setting_inner (param $id i32) (param $val i32) (param $cur_win i32) (result i32)
    ;; SETTINGS_ENABLE_PUSH (2) must be 0 or 1
    (if (i32.eq (local.get $id) (i32.const 2))
      (then
        (if (i32.gt_u (local.get $val) (i32.const 1))
          (then (throw $PROTOCOL_ERROR (i32.const 4) (local.get $val)))
        )
      )
    )
    ;; SETTINGS_INITIAL_WINDOW_SIZE (4) must be <= 0x7FFFFFFF
    (if (i32.eq (local.get $id) (i32.const 4))
      (then
        (if (i32.lt_s (local.get $val) (i32.const 0))
          (then (throw $FLOW_CONTROL_ERROR (i32.const 0) (local.get $val)))
        )
      )
    )
    ;; SETTINGS_MAX_FRAME_SIZE (5) must be in [16384 .. 16777215]
    (if (i32.eq (local.get $id) (i32.const 5))
      (then
        (if (i32.or (i32.lt_u (local.get $val) (i32.const 16384)) (i32.gt_u (local.get $val) (i32.const 16777215)))
          (then (throw $PROTOCOL_ERROR (i32.const 4) (local.get $val)))
        )
      )
    )
    ;; Flow control window overflow check (> 2^31 - 1)
    (if (i32.gt_s (local.get $cur_win) (i32.const 0x7FFFFFFF))
      (then (throw $FLOW_CONTROL_ERROR (i32.const 0) (local.get $cur_win)))
    )
    (i32.const 0)
  )

  (func (export "h2_check_setting_exn") (param $id i32) (param $val i32) (param $cur_win i32) (result i32)
    (local $a i32)
    (local $b i32)
    (block $on_flow (result i32 i32)
      (block $on_proto (result i32 i32)
        (try_table
          (catch $PROTOCOL_ERROR $on_proto)
          (catch $FLOW_CONTROL_ERROR $on_flow)
          (return (call $check_setting_inner (local.get $id) (local.get $val) (local.get $cur_win)))
        )
      )
      (local.set $b)
      (local.set $a)
      (return (i32.or (i32.const 0x90000000) (i32.and (local.get $b) (i32.const 0xFFFFFF))))
    )
    (local.set $b)
    (local.set $a)
    (i32.or (i32.const 0xB0000000) (i32.and (local.get $b) (i32.const 0xFFFFFF)))
  )

  (func (export "h2_throw_compression_exn") (param $off i32) (param $reason i32) (result i32)
    (local $a i32)
    (local $b i32)
    (block $on_comp (result i32 i32)
      (try_table (catch $COMPRESSION_ERROR $on_comp)
        (throw $COMPRESSION_ERROR (local.get $off) (local.get $reason))
      )
    )
    (local.set $b)
    (local.set $a)
    (i32.or (i32.const 0xC0000000) (i32.or (i32.shl (local.get $a) (i32.const 16)) (i32.and (local.get $b) (i32.const 0xFFFF))))
  )
)
