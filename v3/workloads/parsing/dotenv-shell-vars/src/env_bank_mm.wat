(module
  (import "env" "memory" (memory $mem0 1))
  ;; Auxiliary memory 1 ($env_bank): isolated 64 KiB environment variable bank
  ;; Layout:
  ;;   0..4095:     up to 256 entry slots * 16 bytes: (key_off, key_len, val_off, val_len)
  ;;   4096..65535: key/value byte arena
  (memory $env_bank 1)

  (global $count (mut i32) (i32.const 0))
  (global $arena_ptr (mut i32) (i32.const 4096))

  (func (export "env_bank_reset")
    (memory.fill $env_bank (i32.const 0) (i32.const 0) (i32.const 4096))
    (global.set $count (i32.const 0))
    (global.set $arena_ptr (i32.const 4096))
  )

  (func (export "env_bank_count") (result i32)
    (global.get $count)
  )

  (func $key_eq (param $k_ptr i32) (param $k_len i32) (param $b_off i32) (param $b_len i32) (result i32)
    (local $i i32)
    (if (i32.ne (local.get $k_len) (local.get $b_len))
      (then (return (i32.const 0)))
    )
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $k_len)))
        (if (i32.ne
              (i32.load8_u $mem0 (i32.add (local.get $k_ptr) (local.get $i)))
              (i32.load8_u $env_bank (i32.add (local.get $b_off) (local.get $i))))
          (then (return (i32.const 0)))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (i32.const 1)
  )

  (func $copy_from_mem0 (param $src i32) (param $dst i32) (param $len i32)
    (local $i i32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (i32.store8 $env_bank
          (i32.add (local.get $dst) (local.get $i))
          (i32.load8_u $mem0 (i32.add (local.get $src) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  (func $copy_to_mem0 (param $src i32) (param $dst i32) (param $len i32)
    (local $i i32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (i32.store8 $mem0
          (i32.add (local.get $dst) (local.get $i))
          (i32.load8_u $env_bank (i32.add (local.get $src) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
  )

  (func $find_slot (param $k_ptr i32) (param $k_len i32) (result i32)
    (local $i i32)
    (local $n i32)
    (local $base i32)
    (local.set $n (global.get $count))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $base (i32.shl (local.get $i) (i32.const 4)))
        (if (call $key_eq
              (local.get $k_ptr) (local.get $k_len)
              (i32.load $env_bank (local.get $base))
              (i32.load $env_bank (i32.add (local.get $base) (i32.const 4))))
          (then (return (local.get $i)))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (i32.const -1)
  )

  (func (export "env_bank_put") (param $k_ptr i32) (param $k_len i32) (param $v_ptr i32) (param $v_len i32) (result i32)
    (local $slot i32)
    (local $base i32)
    (local $k_off i32)
    (local $v_off i32)
    (local $ap i32)

    (local.set $slot (call $find_slot (local.get $k_ptr) (local.get $k_len)))
    (local.set $ap (global.get $arena_ptr))
    (if (i32.gt_u (i32.add (local.get $ap) (i32.add (local.get $k_len) (local.get $v_len))) (i32.const 65536))
      (then (return (i32.const -1)))
    )

    (if (i32.ge_s (local.get $slot) (i32.const 0))
      (then
        ;; Update existing key's value in $env_bank
        (local.set $base (i32.shl (local.get $slot) (i32.const 4)))
        (local.set $v_off (local.get $ap))
        (call $copy_from_mem0 (local.get $v_ptr) (local.get $v_off) (local.get $v_len))
        (global.set $arena_ptr (i32.add (local.get $ap) (local.get $v_len)))
        (i32.store $env_bank (i32.add (local.get $base) (i32.const 8)) (local.get $v_off))
        (i32.store $env_bank (i32.add (local.get $base) (i32.const 12)) (local.get $v_len))
        (return (local.get $slot))
      )
    )

    (if (i32.ge_u (global.get $count) (i32.const 256))
      (then (return (i32.const -1)))
    )
    (local.set $slot (global.get $count))
    (global.set $count (i32.add (local.get $slot) (i32.const 1)))
    (local.set $base (i32.shl (local.get $slot) (i32.const 4)))

    (local.set $k_off (local.get $ap))
    (call $copy_from_mem0 (local.get $k_ptr) (local.get $k_off) (local.get $k_len))
    (local.set $v_off (i32.add (local.get $k_off) (local.get $k_len)))
    (call $copy_from_mem0 (local.get $v_ptr) (local.get $v_off) (local.get $v_len))
    (global.set $arena_ptr (i32.add (local.get $v_off) (local.get $v_len)))

    (i32.store $env_bank (local.get $base) (local.get $k_off))
    (i32.store $env_bank (i32.add (local.get $base) (i32.const 4)) (local.get $k_len))
    (i32.store $env_bank (i32.add (local.get $base) (i32.const 8)) (local.get $v_off))
    (i32.store $env_bank (i32.add (local.get $base) (i32.const 12)) (local.get $v_len))
    (local.get $slot)
  )

  ;; Returns value length (>= 0) if found, or -1 if unset
  (func (export "env_bank_get") (param $k_ptr i32) (param $k_len i32) (param $out_ptr i32) (param $out_cap i32) (result i32)
    (local $slot i32)
    (local $base i32)
    (local $v_off i32)
    (local $v_len i32)
    (local $n i32)
    (local.set $slot (call $find_slot (local.get $k_ptr) (local.get $k_len)))
    (if (i32.lt_s (local.get $slot) (i32.const 0))
      (then (return (i32.const -1)))
    )
    (local.set $base (i32.shl (local.get $slot) (i32.const 4)))
    (local.set $v_off (i32.load $env_bank (i32.add (local.get $base) (i32.const 8))))
    (local.set $v_len (i32.load $env_bank (i32.add (local.get $base) (i32.const 12))))
    (local.set $n (if (result i32) (i32.lt_u (local.get $v_len) (local.get $out_cap)) (then (local.get $v_len)) (else (local.get $out_cap))))
    (call $copy_to_mem0 (local.get $v_off) (local.get $out_ptr) (local.get $n))
    (local.get $v_len)
  )

  ;; Hash all active keys and values directly inside $env_bank
  (func (export "env_bank_hash") (result i64)
    (local $h i64)
    (local $i i32)
    (local $n i32)
    (local $base i32)
    (local $off i32)
    (local $len i32)
    (local $j i32)
    (local.set $h (i64.const -3750763034362895579)) ;; 14695981039346656037
    (local.set $n (global.get $count))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $base (i32.shl (local.get $i) (i32.const 4)))

        ;; Hash key
        (local.set $off (i32.load $env_bank (local.get $base)))
        (local.set $len (i32.load $env_bank (i32.add (local.get $base) (i32.const 4))))
        (local.set $j (i32.const 0))
        (block $kd
          (loop $kl
            (br_if $kd (i32.ge_u (local.get $j) (local.get $len)))
            (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (i32.load8_u $env_bank (i32.add (local.get $off) (local.get $j))))) (i64.const 1099511628211)))
            (local.set $j (i32.add (local.get $j) (i32.const 1)))
            (br $kl)
          )
        )
        (local.set $h (i64.mul (i64.xor (local.get $h) (i64.const 61)) (i64.const 1099511628211)))

        ;; Hash value
        (local.set $off (i32.load $env_bank (i32.add (local.get $base) (i32.const 8))))
        (local.set $len (i32.load $env_bank (i32.add (local.get $base) (i32.const 12))))
        (local.set $j (i32.const 0))
        (block $vd
          (loop $vl
            (br_if $vd (i32.ge_u (local.get $j) (local.get $len)))
            (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (i32.load8_u $env_bank (i32.add (local.get $off) (local.get $j))))) (i64.const 1099511628211)))
            (local.set $j (i32.add (local.get $j) (i32.const 1)))
            (br $vl)
          )
        )
        (local.set $h (i64.mul (i64.xor (local.get $h) (i64.const 10)) (i64.const 1099511628211)))

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )
)
