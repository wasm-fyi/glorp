(module
  (import "env" "memory" (memory $m0 1))

  ;; Wasm 3.0 Exceptions + Branch-Hinting SROA Escape-Guard & Trace Verifier
  (tag $tag_escape (param i32))
  (tag $tag_bad_field (param i32))

  ;; Access-path record in linear memory (16 bytes):
  ;;   +0: ssa_id
  ;;   +4: escape_flag (0 = local non-escaping, 1 = escaped)
  ;;   +8: field_idx (0..3, or >= 4 invalid)
  ;;  +12: field_mask (bitmask of read fields)
  (func $inspect_access_path (param $rec_ptr i32) (result i32)
    (local $ssa i32)
    (local $esc i32)
    (local $fidx i32)
    (local $fmask i32)
    (local.set $ssa (i32.load (local.get $rec_ptr)))
    (local.set $esc (i32.load (i32.add (local.get $rec_ptr) (i32.const 4))))
    (local.set $fidx (i32.load (i32.add (local.get $rec_ptr) (i32.const 8))))
    (local.set $fmask (i32.load (i32.add (local.get $rec_ptr) (i32.const 12))))

    ;; Cold bailout when aggregate escapes
    (@metadata.code.branch_hint "\00")
    (if (i32.ne (local.get $esc) (i32.const 0))
      (then (throw $tag_escape (local.get $ssa)))
    )

    ;; Cold bailout when field index is out of aggregate descriptor bounds
    (@metadata.code.branch_hint "\00")
    (if (i32.ge_u (local.get $fidx) (i32.const 4))
      (then (throw $tag_bad_field (local.get $fidx)))
    )

    ;; Hot path: non-escaping field read/write eligible for scalar replacement
    (@metadata.code.branch_hint "\01")
    (if (i32.ne (i32.and (local.get $fmask) (i32.shl (i32.const 1) (local.get $fidx))) (i32.const 0))
      (then (return (i32.add (i32.shl (local.get $ssa) (i32.const 3)) (local.get $fidx))))
    )
    (i32.const 0)
  )

  (func (export "sroa_verify_escape_paths") (param $recs_ptr i32) (param $count i32) (result i32)
    (local $i i32)
    (local $ptr i32)
    (local $acc i32)
    (local $escs i32)
    (local $bads i32)
    (local $val i32)

    (local.set $acc (i32.const 0x9e3779b9))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $count)))
        (local.set $ptr (i32.add (local.get $recs_ptr) (i32.mul (local.get $i) (i32.const 16))))

        (block $after_catch
          (block $on_bad_field (result i32)
            (block $on_escape (result i32)
              (try_table (result i32)
                (catch $tag_escape $on_escape)
                (catch $tag_bad_field $on_bad_field)
                (call $inspect_access_path (local.get $ptr))
              )
              (local.set $val)
              (local.set $acc (i32.xor (i32.mul (local.get $acc) (i32.const 33)) (local.get $val)))
              (br $after_catch)
            )
            ;; Caught $tag_escape
            (drop)
            (local.set $escs (i32.add (local.get $escs) (i32.const 1)))
            (local.set $acc (i32.xor (local.get $acc) (i32.const 0x455343)))
            (br $after_catch)
          )
          ;; Caught $tag_bad_field
          (drop)
          (local.set $bads (i32.add (local.get $bads) (i32.const 1)))
        )

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (i32.xor (local.get $acc) (i32.add (i32.shl (local.get $escs) (i32.const 8)) (local.get $bads)))
  )
)
