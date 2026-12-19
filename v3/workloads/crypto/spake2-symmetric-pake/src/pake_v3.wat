(module
  (import "main" "memory" (memory $m0 1))

  ;; extended-const global initializer expressions (Wasm 3.0 extended-const)
  (global $tt_scratch_base i32 (i32.add (i32.mul (i32.const 16) (i32.const 64)) (i32.const 256)))
  (global $domain_mix i32 (i32.sub (i32.mul (i32.const 0x9e37) (i32.const 0x10001)) (i32.const 0x4242)))

  ;; typed-function-references for SPAKE2 transcript & confirmation MAC dispatch
  (type $transcript_fn (func (param i32 i32 i32) (result i32)))

  (func $tt_fnv1a (type $transcript_fn) (param $ptr i32) (param $len i32) (param $seed i32) (result i32)
    (local $i i32)
    (local $h i32)
    (local.set $h (i32.xor (local.get $seed) (global.get $domain_mix)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $h
          (i32.mul
            (i32.xor (local.get $h) (i32.load8_u $m0 (i32.add (local.get $ptr) (local.get $i))))
            (i32.const 0x01000193)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )

  (func $tt_rotmix (type $transcript_fn) (param $ptr i32) (param $len i32) (param $seed i32) (result i32)
    (local $i i32)
    (local $h i32)
    (local.set $h (i32.add (local.get $seed) (global.get $tt_scratch_base)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $h
          (i32.xor
            (i32.rotl (local.get $h) (i32.const 5))
            (i32.mul (i32.load8_u $m0 (i32.add (local.get $ptr) (local.get $i))) (i32.const 0x85ebca6b))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )

  (table $mac_tbl 2 (ref null $transcript_fn))
  (elem (table $mac_tbl) (i32.const 0) (ref $transcript_fn)
    (ref.func $tt_fnv1a)
    (ref.func $tt_rotmix)
  )

  (func (export "pake_dispatch_digest") (param $kind i32) (param $ptr i32) (param $len i32) (param $seed i32) (result i32)
    (local $fn (ref $transcript_fn))
    (local.set $fn (ref.as_non_null (table.get $mac_tbl (i32.and (local.get $kind) (i32.const 1)))))
    (call_ref $transcript_fn (local.get $ptr) (local.get $len) (local.get $seed) (local.get $fn))
  )
)
