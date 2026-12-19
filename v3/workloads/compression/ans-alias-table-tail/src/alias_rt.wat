(module
  (import "env" "memory" (memory $mem0 i64 1))

  ;; Typed-function-references state continuation for symbol-class tail-call dispatch
  ;; Params: state_u32, remaining_syms, src_ptr_i64, out_ptr_i64 -> returns checksum_i64
  (type $StateCont (func (param i32) (param i32) (param i64) (param i64) (param i64) (param i32) (result i64)))

  (table $class_tbl 4 (ref null $StateCont))

  ;; Global pointers set once per block decode: alias_tbl (64 * 8 bytes), freq_tbl (64 * 4 bytes)
  ;; AliasEntry (8 bytes): +0 u16 thresh, +2 u16 alias_sym, +4 u16 alias_base, +6 u16 pad
  (global $g_alias_ptr (mut i64) (i64.const 0))
  (global $g_freq_ptr (mut i64) (i64.const 0))
  (global $g_stream_end (mut i64) (i64.const 0))

  ;; Decode one rANS symbol via Walker alias table in O(1), renorm, and dispatch via return_call_ref
  (func $step_decode
    (param $state i32) (param $rem i32) (param $src i64) (param $out i64) (param $acc i64) (param $class_bonus i32)
    (result i64)
    (local $slot i32)
    (local $b i32)
    (local $k i32)
    (local $entry_ptr i64)
    (local $thresh i32)
    (local $sym i32)
    (local $r i32)
    (local $freq i32)
    (local $next_state i32)
    (local $cls i32)
    (local $cont (ref $StateCont))

    (local.set $acc (i64.xor (local.get $acc) (i64.extend_i32_u (local.get $class_bonus))))
    (if (i32.le_s (local.get $rem) (i32.const 0))
      (then (return (local.get $acc)))
    )

    ;; Walker alias O(1) lookup: slot = state & 4095; b = slot >> 6; k = slot & 63
    (local.set $slot (i32.and (local.get $state) (i32.const 4095)))
    (local.set $b (i32.shr_u (local.get $slot) (i32.const 6)))
    (local.set $k (i32.and (local.get $slot) (i32.const 63)))
    (local.set $entry_ptr (i64.add (global.get $g_alias_ptr) (i64.extend_i32_u (i32.shl (local.get $b) (i32.const 3)))))
    (local.set $thresh (i32.load16_u $mem0 (local.get $entry_ptr)))

    (if (i32.lt_u (local.get $k) (local.get $thresh))
      (then
        (local.set $sym (local.get $b))
        (local.set $r (local.get $k))
      )
      (else
        (local.set $sym (i32.load16_u $mem0 (i64.add (local.get $entry_ptr) (i64.const 2))))
        (local.set $r
          (i32.add
            (i32.load16_u $mem0 (i64.add (local.get $entry_ptr) (i64.const 4)))
            (i32.sub (local.get $k) (local.get $thresh))
          )
        )
      )
    )

    ;; Write decoded symbol byte
    (i32.store8 $mem0 (local.get $out) (local.get $sym))
    (local.set $out (i64.add (local.get $out) (i64.const 1)))

    ;; Update rANS state: state = (state >> 12) * freq[sym] + r
    (local.set $freq (i32.load $mem0 (i64.add (global.get $g_freq_ptr) (i64.extend_i32_u (i32.shl (local.get $sym) (i32.const 2))))))
    (local.set $next_state (i32.add (i32.mul (i32.shr_u (local.get $state) (i32.const 12)) (local.get $freq)) (local.get $r)))

    ;; Renormalize byte-by-byte while state < 65536 (RANS_L)
    (block $done_renorm
      (loop $lp_renorm
        (br_if $done_renorm (i32.ge_u (local.get $next_state) (i32.const 65536)))
        (br_if $done_renorm (i64.ge_u (local.get $src) (global.get $g_stream_end)))
        (local.set $next_state
          (i32.or
            (i32.shl (local.get $next_state) (i32.const 8))
            (i32.load8_u $mem0 (local.get $src))
          )
        )
        (local.set $src (i64.add (local.get $src) (i64.const 1)))
        (br $lp_renorm)
      )
    )

    ;; Update running digest and tail-call dispatch based on symbol class (sym >> 4 in 0..3)
    (local.set $acc (i64.mul (local.get $acc) (i64.const 1099511628211)))
    (local.set $acc (i64.xor (local.get $acc) (i64.extend_i32_u (local.get $sym))))

    (local.set $cls (i32.and (i32.shr_u (local.get $sym) (i32.const 4)) (i32.const 3)))
    (local.set $cont (ref.as_non_null (table.get $class_tbl (local.get $cls))))
    (return_call_ref $StateCont
      (local.get $next_state)
      (i32.sub (local.get $rem) (i32.const 1))
      (local.get $src)
      (local.get $out)
      (local.get $acc)
      (local.get $cls)
      (local.get $cont)
    )
  )

  ;; Symbol-class handlers (0=literal, 1=short-run, 2=match-dist, 3=control) tail-calling back into decoder
  (func $cls_literal (type $StateCont) (param $s i32) (param $rem i32) (param $src i64) (param $out i64) (param $acc i64) (param $tag i32) (result i64)
    (return_call $step_decode (local.get $s) (local.get $rem) (local.get $src) (local.get $out) (local.get $acc) (i32.const 0x11))
  )

  (func $cls_run (type $StateCont) (param $s i32) (param $rem i32) (param $src i64) (param $out i64) (param $acc i64) (param $tag i32) (result i64)
    (return_call $step_decode (local.get $s) (local.get $rem) (local.get $src) (local.get $out) (local.get $acc) (i32.const 0x22))
  )

  (func $cls_match (type $StateCont) (param $s i32) (param $rem i32) (param $src i64) (param $out i64) (param $acc i64) (param $tag i32) (result i64)
    (return_call $step_decode (local.get $s) (local.get $rem) (local.get $src) (local.get $out) (local.get $acc) (i32.const 0x33))
  )

  (func $cls_ctrl (type $StateCont) (param $s i32) (param $rem i32) (param $src i64) (param $out i64) (param $acc i64) (param $tag i32) (result i64)
    (return_call $step_decode (local.get $s) (local.get $rem) (local.get $src) (local.get $out) (local.get $acc) (i32.const 0x44))
  )

  (elem (table $class_tbl) (i32.const 0) (ref $StateCont)
    (ref.func $cls_literal)
    (ref.func $cls_run)
    (ref.func $cls_match)
    (ref.func $cls_ctrl)
  )

  (func (export "rt_rans_alias_decode")
    (param $alias_ptr i64) (param $freq_ptr i64)
    (param $stream_ptr i64) (param $stream_len i32)
    (param $out_ptr i64) (param $n_syms i32)
    (result i64)
    (local $init_state i32)
    (local $p i64)
    (global.set $g_alias_ptr (local.get $alias_ptr))
    (global.set $g_freq_ptr (local.get $freq_ptr))
    (global.set $g_stream_end (i64.add (local.get $stream_ptr) (i64.extend_i32_u (local.get $stream_len))))

    ;; Initial 32-bit big-endian rANS state from first 4 bytes
    (local.set $p (local.get $stream_ptr))
    (local.set $init_state
      (i32.or
        (i32.or
          (i32.shl (i32.load8_u $mem0 (local.get $p)) (i32.const 24))
          (i32.shl (i32.load8_u $mem0 (i64.add (local.get $p) (i64.const 1))) (i32.const 16))
        )
        (i32.or
          (i32.shl (i32.load8_u $mem0 (i64.add (local.get $p) (i64.const 2))) (i32.const 8))
          (i32.load8_u $mem0 (i64.add (local.get $p) (i64.const 3)))
        )
      )
    )

    (return_call $step_decode
      (local.get $init_state)
      (local.get $n_syms)
      (i64.add (local.get $p) (i64.const 4))
      (local.get $out_ptr)
      (i64.const 0xcbf29ce484222325)
      (i32.const 0)
    )
  )
)
