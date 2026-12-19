(module
  ;; ==========================================================================
  ;; QUIC v2 Dedicated Wasm 3.0 Multi-Memory Arenas + Exception Fault Guard
  ;;
  ;;   Memory 0 ($m0)           : Imported C++ linear memory (connections, CID map)
  ;;   Memory 1 ($pkt_arena)    : 1 MiB isolated UDP/QUIC coalesced packet ring
  ;;   Memory 2 ($crypto_arena) : 512 KiB isolated key-schedule & transcript arena
  ;;
  ;;   Exceptions (Wasm 3.0 tag + try_table + throw):
  ;;     $tag_version_mismatch   (1) : Non-QUICv2 unsupported version packet
  ;;     $tag_aead_decrypt_fail  (2) : ChaCha20-Poly1305 AEAD authentication fail
  ;;     $tag_retry_tag_invalid  (3) : RFC 9369 Retry Integrity Tag mismatch
  ;;     $tag_path_challenge_err (4) : PATH_RESPONSE token mismatch
  ;;     $tag_amplification_lim  (5) : RFC 9000 3x anti-amplification budget exceeded
  ;; ==========================================================================

  (import "env" "memory" (memory $m0 1))
  (memory $pkt_arena 16)
  (memory $crypto_arena 8)

  ;; Wasm 3.0 Exception Tags
  (tag $tag_version_mismatch (param i32))
  (tag $tag_aead_decrypt_fail (param i32))
  (tag $tag_retry_tag_invalid (param i32))
  (tag $tag_path_challenge_err (param i32))
  (tag $tag_amplification_lim (param i32))

  (global $pkt_writes    (mut i32) (i32.const 0))
  (global $pkt_reads     (mut i32) (i32.const 0))
  (global $crypto_stores (mut i32) (i32.const 0))
  (global $crypto_loads  (mut i32) (i32.const 0))
  (global $exn_caught    (mut i32) (i32.const 0))

  ;; Reset & zeroize both non-exported multi-memory arenas (pure & idempotent)
  (func (export "quic_arenas_reset")
    (global.set $pkt_writes (i32.const 0))
    (global.set $pkt_reads (i32.const 0))
    (global.set $crypto_stores (i32.const 0))
    (global.set $crypto_loads (i32.const 0))
    (global.set $exn_caught (i32.const 0))
    (memory.fill $pkt_arena (i32.const 0) (i32.const 0) (i32.const 1048576))
    (memory.fill $crypto_arena (i32.const 0) (i32.const 0) (i32.const 524288))
  )

  ;; Copy raw coalesced UDP datagram from C++ memory ($m0) -> $pkt_arena (Memory 1)
  (func (export "quic_pkt_arena_write")
    (param $arena_off i32) (param $src_m0 i32) (param $len i32)
    (memory.copy $pkt_arena $m0 (local.get $arena_off) (local.get $src_m0) (local.get $len))
    (global.set $pkt_writes (i32.add (global.get $pkt_writes) (i32.const 1)))
  )

  ;; Copy raw coalesced UDP datagram from $pkt_arena (Memory 1) -> C++ memory ($m0)
  (func (export "quic_pkt_arena_read")
    (param $dst_m0 i32) (param $arena_off i32) (param $len i32)
    (memory.copy $m0 $pkt_arena (local.get $dst_m0) (local.get $arena_off) (local.get $len))
    (global.set $pkt_reads (i32.add (global.get $pkt_reads) (i32.const 1)))
  )

  ;; Store isolated QUIC v2 key schedule / transcript block into $crypto_arena (Memory 2)
  (func (export "quic_crypto_arena_store")
    (param $arena_off i32) (param $src_m0 i32) (param $len i32)
    (memory.copy $crypto_arena $m0 (local.get $arena_off) (local.get $src_m0) (local.get $len))
    (global.set $crypto_stores (i32.add (global.get $crypto_stores) (i32.const 1)))
  )

  ;; Load isolated QUIC v2 key schedule / transcript block from $crypto_arena (Memory 2)
  (func (export "quic_crypto_arena_load")
    (param $dst_m0 i32) (param $arena_off i32) (param $len i32)
    (memory.copy $m0 $crypto_arena (local.get $dst_m0) (local.get $arena_off) (local.get $len))
    (global.set $crypto_loads (i32.add (global.get $crypto_loads) (i32.const 1)))
  )

  ;; Zeroize retired key-phase slot in $crypto_arena (Memory 2) using bulk memory.fill
  (func (export "quic_crypto_arena_wipe")
    (param $arena_off i32) (param $len i32)
    (memory.fill $crypto_arena (local.get $arena_off) (i32.const 0) (local.get $len))
  )

  ;; Inner protocol fault checker that throws typed Wasm 3.0 exceptions on violations
  (func $validate_quic_invariant (param $kind i32) (param $actual i32) (param $expected i32) (result i32)
    ;; kind 1: Version check (must match expected QUIC v2 0x6b3343cf)
    (if (i32.eq (local.get $kind) (i32.const 1))
      (then
        (if (i32.ne (local.get $actual) (local.get $expected))
          (then (throw $tag_version_mismatch (i32.const 1)))
        )
      )
    )
    ;; kind 2: AEAD ChaCha20-Poly1305 verify result (0 = ok, non-zero = auth fail)
    (if (i32.eq (local.get $kind) (i32.const 2))
      (then
        (if (i32.ne (local.get $actual) (i32.const 0))
          (then (throw $tag_aead_decrypt_fail (i32.const 2)))
        )
      )
    )
    ;; kind 3: Retry Integrity Tag verify (0 = ok)
    (if (i32.eq (local.get $kind) (i32.const 3))
      (then
        (if (i32.ne (local.get $actual) (i32.const 0))
          (then (throw $tag_retry_tag_invalid (i32.const 3)))
        )
      )
    )
    ;; kind 4: PATH_RESPONSE echo verification (0 = ok)
    (if (i32.eq (local.get $kind) (i32.const 4))
      (then
        (if (i32.ne (local.get $actual) (i32.const 0))
          (then (throw $tag_path_challenge_err (i32.const 4)))
        )
      )
    )
    ;; kind 5: Anti-amplification 3x budget check (actual <= expected)
    (if (i32.eq (local.get $kind) (i32.const 5))
      (then
        (if (i32.gt_u (local.get $actual) (local.get $expected))
          (then (throw $tag_amplification_lim (i32.const 5)))
        )
      )
    )
    (i32.const 0)
  )

  ;; Guarded Wasm 3.0 try_table dispatcher returning 0 on success or fault code 1..5 on catch
  (func (export "quic_guarded_check")
    (param $kind i32) (param $actual i32) (param $expected i32) (result i32)
    (block $on_amp (result i32)
      (block $on_path (result i32)
        (block $on_retry (result i32)
          (block $on_aead (result i32)
            (block $on_ver (result i32)
              (try_table (result i32)
                (catch $tag_version_mismatch $on_ver)
                (catch $tag_aead_decrypt_fail $on_aead)
                (catch $tag_retry_tag_invalid $on_retry)
                (catch $tag_path_challenge_err $on_path)
                (catch $tag_amplification_lim $on_amp)
                (call $validate_quic_invariant (local.get $kind) (local.get $actual) (local.get $expected))
              )
              (return)
            )
            (global.set $exn_caught (i32.add (global.get $exn_caught) (i32.const 1)))
            (return)
          )
          (global.set $exn_caught (i32.add (global.get $exn_caught) (i32.const 1)))
          (return)
        )
        (global.set $exn_caught (i32.add (global.get $exn_caught) (i32.const 1)))
        (return)
      )
      (global.set $exn_caught (i32.add (global.get $exn_caught) (i32.const 1)))
      (return)
    )
    (global.set $exn_caught (i32.add (global.get $exn_caught) (i32.const 1)))
    (return)
  )

  ;; Direct multi-memory FNV-1a 64-bit digest over $pkt_arena, $crypto_arena & counters
  (func (export "quic_arenas_digest") (result i64)
    (local $h i64)
    (local $off i32)
    (local.set $h (i64.const 0xcbf29ce484222325))

    ;; Mix telemetry counters
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $pkt_writes))) (i64.const 0x100000001b3)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $pkt_reads))) (i64.const 0x100000001b3)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $crypto_stores))) (i64.const 0x100000001b3)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $crypto_loads))) (i64.const 0x100000001b3)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (global.get $exn_caught))) (i64.const 0x100000001b3)))

    ;; Sample active region of $pkt_arena (Memory 1: first 256 KiB, stride 32 B)
    (local.set $off (i32.const 0))
    (block $d1
      (loop $l1
        (br_if $d1 (i32.ge_u (local.get $off) (i32.const 262144)))
        (local.set $h (i64.mul (i64.xor (local.get $h) (i64.load $pkt_arena (local.get $off))) (i64.const 0x100000001b3)))
        (local.set $off (i32.add (local.get $off) (i32.const 32)))
        (br $l1)
      )
    )

    ;; Hash active region of $crypto_arena (Memory 2: first 64 KiB, stride 16 B)
    (local.set $off (i32.const 0))
    (block $d2
      (loop $l2
        (br_if $d2 (i32.ge_u (local.get $off) (i32.const 65536)))
        (local.set $h (i64.mul (i64.xor (local.get $h) (i64.load $crypto_arena (local.get $off))) (i64.const 0x100000001b3)))
        (local.set $off (i32.add (local.get $off) (i32.const 16)))
        (br $l2)
      )
    )
    (local.get $h)
  )
)
