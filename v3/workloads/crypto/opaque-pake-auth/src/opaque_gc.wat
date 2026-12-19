(module
  (import "env" "memory" (memory $mem0 1))
  (import "env" "c_opaque_hkdf_mix" (func $c_hkdf_mix (param i32 i32 i32 i32 i32 i32)))

  (rec
    (type $bytes (array (mut i8)))
    (type $kdf_fn (func (param i32 i32 i32 i32 i32 i32)))
    (type $oprf_state (struct
      (field $blind (ref $bytes))
      (field $blinded (ref $bytes))
      (field $evaluated (ref $bytes))
      (field $rwd (ref $bytes))
    ))
    (type $envelope_gc (struct
      (field $nonce (ref $bytes))
      (field $ct (ref $bytes))
      (field $tag (ref $bytes))
      (field $client_pk (ref $bytes))
      (field $server_pk (ref $bytes))
    ))
    (type $ake_session (struct
      (field $kdf (ref $kdf_fn))
      (field $oprf (ref $oprf_state))
      (field $env (ref $envelope_gc))
      (field $session_key (ref $bytes))
      (field $client_mac (ref $bytes))
      (field $server_mac (ref $bytes))
      (field $transcript (ref $bytes))
      (field $verified (mut i32))
    ))
  )

  (elem declare func $kdf_impl)

  (func $kdf_impl (type $kdf_fn) (param $sk i32) (param $sk_len i32) (param $tr i32) (param $tr_len i32) (param $out i32) (param $out_len i32)
    (call $c_hkdf_mix
      (local.get $sk) (local.get $sk_len)
      (local.get $tr) (local.get $tr_len)
      (local.get $out) (local.get $out_len)
    )
  )

  (func $alloc_bytes_from_mem (param $ptr i32) (param $len i32) (result (ref $bytes))
    (local $arr (ref $bytes))
    (local $i i32)
    (local.set $arr (array.new_default $bytes (local.get $len)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (array.set $bytes (local.get $arr) (local.get $i)
          (i32.load8_u $mem0 (i32.add (local.get $ptr) (local.get $i)))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $arr)
  )

  (func $hash_gc_bytes (param $h i64) (param $arr (ref $bytes)) (result i64)
    (local $i i32)
    (local $n i32)
    (local.set $n (array.len (local.get $arr)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $lp
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $h
          (i64.mul
            (i64.xor (local.get $h) (i64.extend_i32_u (array.get_u $bytes (local.get $arr) (local.get $i))))
            (i64.const 1099511628211)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $h)
  )

  (func (export "gc_run_opaque_session")
    (param $blind i32) (param $blinded i32) (param $eval i32) (param $rwd i32)
    (param $env_nonce i32) (param $env_ct i32) (param $env_tag i32)
    (param $client_pk i32) (param $server_pk i32)
    (param $session_key i32) (param $client_mac i32) (param $server_mac i32)
    (param $transcript i32) (param $digest_out i32)
    (result i32)
    (local $oprf (ref $oprf_state))
    (local $env (ref $envelope_gc))
    (local $sess_any anyref)
    (local $sess (ref $ake_session))
    (local $h i64)

    (local.set $oprf
      (struct.new $oprf_state
        (call $alloc_bytes_from_mem (local.get $blind) (i32.const 32))
        (call $alloc_bytes_from_mem (local.get $blinded) (i32.const 32))
        (call $alloc_bytes_from_mem (local.get $eval) (i32.const 32))
        (call $alloc_bytes_from_mem (local.get $rwd) (i32.const 64))
      )
    )

    (local.set $env
      (struct.new $envelope_gc
        (call $alloc_bytes_from_mem (local.get $env_nonce) (i32.const 12))
        (call $alloc_bytes_from_mem (local.get $env_ct) (i32.const 64))
        (call $alloc_bytes_from_mem (local.get $env_tag) (i32.const 16))
        (call $alloc_bytes_from_mem (local.get $client_pk) (i32.const 32))
        (call $alloc_bytes_from_mem (local.get $server_pk) (i32.const 32))
      )
    )

    (local.set $sess_any
      (struct.new $ake_session
        (ref.func $kdf_impl)
        (local.get $oprf)
        (local.get $env)
        (call $alloc_bytes_from_mem (local.get $session_key) (i32.const 64))
        (call $alloc_bytes_from_mem (local.get $client_mac) (i32.const 64))
        (call $alloc_bytes_from_mem (local.get $server_mac) (i32.const 64))
        (call $alloc_bytes_from_mem (local.get $transcript) (i32.const 64))
        (i32.const 0)
      )
    )

    (if (i32.eqz (ref.test (ref $ake_session) (local.get $sess_any)))
      (then (return (i32.const 0)))
    )
    (local.set $sess (ref.cast (ref $ake_session) (local.get $sess_any)))

    ;; Dispatch typed function reference to mix session key & transcript
    (call_ref $kdf_fn
      (local.get $session_key) (i32.const 64)
      (local.get $transcript) (i32.const 64)
      (local.get $digest_out) (i32.const 8)
      (struct.get $ake_session $kdf (local.get $sess))
    )

    (struct.set $ake_session $verified (local.get $sess) (i32.const 1))

    (local.set $h (i64.load $mem0 (local.get $digest_out)))
    (local.set $h (call $hash_gc_bytes (local.get $h) (struct.get $oprf_state $blinded (struct.get $ake_session $oprf (local.get $sess)))))
    (local.set $h (call $hash_gc_bytes (local.get $h) (struct.get $envelope_gc $tag (struct.get $ake_session $env (local.get $sess)))))
    (local.set $h (call $hash_gc_bytes (local.get $h) (struct.get $ake_session $session_key (local.get $sess))))
    (local.set $h (call $hash_gc_bytes (local.get $h) (struct.get $ake_session $client_mac (local.get $sess))))
    (i64.store $mem0 (local.get $digest_out) (local.get $h))

    (struct.get $ake_session $verified (local.get $sess))
  )
)
