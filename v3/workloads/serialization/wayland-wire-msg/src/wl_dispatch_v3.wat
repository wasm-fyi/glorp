(module
  (import "main" "memory" (memory $mem0 1))

  ;; Wasm 3.0 extended-const globals for Wayland wire protocol constants
  (global $WL_HDR_MAGIC i32 (i32.add (i32.mul (i32.const 1) (i32.const 65536)) (i32.const 0x574c)))
  (global $WL_DIGEST_SALT i64
    (i64.add
      (i64.mul (i64.const 0x517cc1b7) (i64.const 0x100000000))
      (i64.const 0x27220a95)))

  ;; Wasm 3.0 typed-function-references vtable for Wayland object/opcode dispatch
  (type $WlHandler (func (param i32 i32 i32 i32) (result i64)))
  (table $wl_vtable 8 (ref null $WlHandler))

  (elem (i32.const 0) (ref $WlHandler)
    (ref.func $h_display)
    (ref.func $h_registry)
    (ref.func $h_shm)
    (ref.func $h_shm_pool)
    (ref.func $h_compositor)
    (ref.func $h_surface_attach)
    (ref.func $h_surface_commit)
    (ref.func $h_buffer)
  )

  (func $mix64 (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 1099511628211))
  )

  (func $hash_words (param $seed i64) (param $ptr i32) (param $len i32) (result i64)
    (local $i i32)
    (local $acc i64)
    (local.set $acc (local.get $seed))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.gt_u (i32.add (local.get $i) (i32.const 4)) (local.get $len)))
        (local.set $acc (call $mix64 (local.get $acc)
          (i64.extend_i32_u (i32.load $mem0 (i32.add (local.get $ptr) (local.get $i))))))
        (local.set $i (i32.add (local.get $i) (i32.const 4)))
        (br $lp)
      )
    )
    (local.get $acc)
  )

  (func $h_display (type $WlHandler) (param $obj i32) (param $op i32) (param $ptr i32) (param $len i32) (result i64)
    (local $s i64)
    (local.set $s (call $mix64 (global.get $WL_DIGEST_SALT) (i64.extend_i32_u (i32.xor (local.get $obj) (global.get $WL_HDR_MAGIC)))))
    (local.set $s (call $mix64 (local.get $s) (i64.extend_i32_u (local.get $op))))
    (call $hash_words (local.get $s) (local.get $ptr) (local.get $len))
  )

  (func $h_registry (type $WlHandler) (param $obj i32) (param $op i32) (param $ptr i32) (param $len i32) (result i64)
    (local $s i64)
    (local.set $s (call $mix64 (global.get $WL_DIGEST_SALT) (i64.const 0x1002)))
    (local.set $s (call $mix64 (local.get $s) (i64.extend_i32_u (i32.or (i32.shl (local.get $obj) (i32.const 8)) (local.get $op)))))
    (call $hash_words (local.get $s) (local.get $ptr) (local.get $len))
  )

  (func $h_shm (type $WlHandler) (param $obj i32) (param $op i32) (param $ptr i32) (param $len i32) (result i64)
    (local $s i64)
    (local.set $s (call $mix64 (global.get $WL_DIGEST_SALT) (i64.const 0x2003)))
    (local.set $s (call $mix64 (local.get $s) (i64.extend_i32_u (local.get $obj))))
    (call $hash_words (local.get $s) (local.get $ptr) (local.get $len))
  )

  (func $h_shm_pool (type $WlHandler) (param $obj i32) (param $op i32) (param $ptr i32) (param $len i32) (result i64)
    (local $s i64)
    (local.set $s (call $mix64 (global.get $WL_DIGEST_SALT) (i64.const 0x3004)))
    (local.set $s (call $mix64 (local.get $s) (i64.extend_i32_u (local.get $op))))
    (call $hash_words (local.get $s) (local.get $ptr) (local.get $len))
  )

  (func $h_compositor (type $WlHandler) (param $obj i32) (param $op i32) (param $ptr i32) (param $len i32) (result i64)
    (local $s i64)
    (local.set $s (call $mix64 (global.get $WL_DIGEST_SALT) (i64.const 0x4005)))
    (local.set $s (call $mix64 (local.get $s) (i64.extend_i32_u (local.get $op))))
    (call $hash_words (local.get $s) (local.get $ptr) (local.get $len))
  )

  (func $h_surface_attach (type $WlHandler) (param $obj i32) (param $op i32) (param $ptr i32) (param $len i32) (result i64)
    (local $s i64)
    (local.set $s (call $mix64 (global.get $WL_DIGEST_SALT) (i64.const 0x5006)))
    (local.set $s (call $mix64 (local.get $s) (i64.extend_i32_u (i32.xor (local.get $obj) (local.get $op)))))
    (call $hash_words (local.get $s) (local.get $ptr) (local.get $len))
  )

  (func $h_surface_commit (type $WlHandler) (param $obj i32) (param $op i32) (param $ptr i32) (param $len i32) (result i64)
    (local $s i64)
    (local.set $s (call $mix64 (global.get $WL_DIGEST_SALT) (i64.const 0x6007)))
    (local.set $s (call $mix64 (local.get $s) (i64.extend_i32_u (local.get $obj))))
    (call $hash_words (local.get $s) (local.get $ptr) (local.get $len))
  )

  (func $h_buffer (type $WlHandler) (param $obj i32) (param $op i32) (param $ptr i32) (param $len i32) (result i64)
    (local $s i64)
    (local.set $s (call $mix64 (global.get $WL_DIGEST_SALT) (i64.const 0x7008)))
    (local.set $s (call $mix64 (local.get $s) (i64.extend_i32_u (local.get $obj))))
    (call $hash_words (local.get $s) (local.get $ptr) (local.get $len))
  )

  (func (export "wl_dispatch_typed")
    (param $slot i32) (param $obj i32) (param $op i32) (param $ptr i32) (param $len i32) (result i64)
    (local $fn (ref $WlHandler))
    (local.set $fn (ref.as_non_null (table.get $wl_vtable (i32.and (local.get $slot) (i32.const 7)))))
    (call_ref $WlHandler (local.get $obj) (local.get $op) (local.get $ptr) (local.get $len) (local.get $fn))
  )
)
