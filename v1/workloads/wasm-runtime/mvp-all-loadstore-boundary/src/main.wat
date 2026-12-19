(module
  ;; ============================================================================
  ;; mvp-all-loadstore-boundary (Wasm 1.0 MVP)
  ;; Exercises ALL 23 Wasm 1.0 load & store instructions:
  ;;   Loads (14):
  ;;     i32.load, i64.load, f32.load, f64.load,
  ;;     i32.load8_s, i32.load8_u, i32.load16_s, i32.load16_u,
  ;;     i64.load8_s, i64.load8_u, i64.load16_s, i64.load16_u,
  ;;     i64.load32_s, i64.load32_u
  ;;   Stores (9):
  ;;     i32.store, i64.store, f32.store, f64.store,
  ;;     i32.store8, i32.store16, i64.store8, i64.store16, i64.store32
  ;; Plus:
  ;;   - memory.grow (1 -> 4 pages, grow(0), max-cap failure returning -1)
  ;;   - memory.size
  ;;   - Unaligned accesses (align=1, byte residues 0..7) across 64 KiB page
  ;;     boundaries (0x10000, 0x20000, 0x30000) and exact final memory bytes
  ;;   - Large static offset=N immediates up to 262143 (0x3FFFF)
  ;; Strictly pure, zero imports, Wasm 1.0 MVP compliant, idempotent.
  ;; ============================================================================

  ;; Initial 1 page (64 KiB), maximum 4 pages (256 KiB = 262144 bytes).
  (memory 1 4)

  ;; ----------------------------------------------------------------------------
  ;; SplitMix64 mixing helper
  ;; ----------------------------------------------------------------------------
  (func $mix64 (param $acc i64) (param $val i64) (result i64)
    (local $z i64)
    (local.set $z (i64.xor (local.get $acc) (i64.add (local.get $val) (i64.const 0x9e3779b97f4a7c15))))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31)))
  )

  ;; ----------------------------------------------------------------------------
  ;; Ensure linear memory has grown to 4 pages, then verify memory.grow(0) == 4
  ;; and memory.grow(1) == -1 (capped at max=4), plus huge grow failure == -1.
  ;; Idempotent across repeated calls on the same instance.
  ;; ----------------------------------------------------------------------------
  (func $ensure_pages_and_probe_grow (param $acc i64) (result i64)
    (local $g0 i32)
    (local $g_fail1 i32)
    (local $g_fail2 i32)

    ;; Grow page-by-page from initial 1 page up to 4 pages
    (block $done
      (loop $grow_loop
        (br_if $done (i32.ge_u (memory.size) (i32.const 4)))
        (drop (memory.grow (i32.const 1)))
        (br $grow_loop)
      )
    )

    ;; Deterministic probes on every call (memory.size is now guaranteed 4)
    (local.set $g0 (memory.grow (i32.const 0)))
    (local.set $g_fail1 (memory.grow (i32.const 1)))
    (local.set $g_fail2 (memory.grow (i32.const 65536)))

    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_s (memory.size))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_s (local.get $g0))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_s (local.get $g_fail1))))
    (call $mix64 (local.get $acc) (i64.extend_i32_s (local.get $g_fail2)))
  )

  ;; ----------------------------------------------------------------------------
  ;; Deterministically seed a region [base, base + len) (len multiple of 8)
  ;; ----------------------------------------------------------------------------
  (func $seed_region (param $base i32) (param $len i32) (param $seed i64)
    (local $off i32)
    (local $cur i64)
    (local.set $cur (local.get $seed))
    (local.set $off (i32.const 0))
    (loop $L
      (local.set $cur (call $mix64 (local.get $cur) (i64.extend_i32_u (i32.add (local.get $base) (local.get $off)))))
      (i64.store align=1 (i32.add (local.get $base) (local.get $off)) (local.get $cur))
      (local.set $off (i32.add (local.get $off) (i32.const 8)))
      (br_if $L (i32.lt_u (local.get $off) (local.get $len)))
    )
  )

  ;; ----------------------------------------------------------------------------
  ;; Exercise ALL 23 MVP load/store instructions around a single base address
  ;; (used at page-boundary-straddling addresses and unaligned byte residues 0..7).
  ;; Requires at least 32 valid bytes at [base, base + 32).
  ;; ----------------------------------------------------------------------------
  (func $exercise_23_ops_at (param $base i32) (param $seed i64) (result i64)
    (local $acc i64)
    (local $v32 i32)
    (local $v64 i64)
    (local $f32_in f32)
    (local $f64_in f64)
    (local $f32_out f32)
    (local $f64_out f64)
    (local $i32_8s i32)
    (local $i32_8u i32)
    (local $i32_16s i32)
    (local $i32_16u i32)
    (local $i64_8s i64)
    (local $i64_8u i64)
    (local $i64_16s i64)
    (local $i64_16u i64)
    (local $i64_32s i64)
    (local $i64_32u i64)
    (local $err i64)

    (local.set $acc (local.get $seed))
    (local.set $v64 (call $mix64 (local.get $seed) (i64.const 0x1122334455667788)))
    ;; Guarantee MSB of low byte/halfword/word varies including sign bit = 1
    (local.set $v32 (i32.or (i32.wrap_i64 (local.get $v64)) (i32.const 0x80008080)))

    ;; Safe finite non-NaN IEEE-754 floats (clear bit 30 / bit 62 so exponent != all-1s)
    (local.set $f32_in (f32.reinterpret_i32 (i32.and (i32.wrap_i64 (local.get $v64)) (i32.const 0xbfffffff))))
    (local.set $f64_in (f64.reinterpret_i64 (i64.and (local.get $v64) (i64.const 0xbfffffffffffffff))))

    ;; --- 9 STORE INSTRUCTIONS (all unaligned align=1, straddling base+0..base+31) ---
    ;; 1. i64.store at base+0 (canary full 8B)
    (i64.store align=1 (local.get $base) (local.get $v64))
    ;; 2. i32.store at base+8
    (i32.store offset=8 align=1 (local.get $base) (local.get $v32))
    ;; 3. f32.store at base+12
    (f32.store offset=12 align=1 (local.get $base) (local.get $f32_in))
    ;; 4. f64.store at base+16
    (f64.store offset=16 align=1 (local.get $base) (local.get $f64_in))
    ;; 5. i32.store8 at base+24 (narrowing store)
    (i32.store8 offset=24 (local.get $base) (local.get $v32))
    ;; 6. i32.store16 at base+25 (unaligned narrowing store)
    (i32.store16 offset=25 align=1 (local.get $base) (i32.shr_u (local.get $v32) (i32.const 7)))
    ;; 7. i64.store8 at base+27 (narrowing store from i64)
    (i64.store8 offset=27 (local.get $base) (i64.shr_u (local.get $v64) (i64.const 11)))
    ;; 8. i64.store16 at base+28 (narrowing store from i64)
    (i64.store16 offset=28 align=1 (local.get $base) (i64.shr_u (local.get $v64) (i64.const 23)))
    ;; 9. i64.store32 at base+24 (overlaps & tests store-to-load forwarding with bytes 24..27)
    ;; Wait: first read back bytes 24..29 before overwriting 24..27!

    ;; --- 14 LOAD INSTRUCTIONS ---
    ;; Narrowing loads on bytes 24..29
    ;; 10. i32.load8_s & 11. i32.load8_u at base+24
    (local.set $i32_8s (i32.load8_s offset=24 (local.get $base)))
    (local.set $i32_8u (i32.load8_u offset=24 (local.get $base)))
    (if (i32.ne (i32.and (local.get $i32_8s) (i32.const 0xff)) (local.get $i32_8u))
      (then (local.set $err (i64.or (local.get $err) (i64.const 1))))
    )

    ;; 12. i32.load16_s & 13. i32.load16_u at base+25 (unaligned)
    (local.set $i32_16s (i32.load16_s offset=25 align=1 (local.get $base)))
    (local.set $i32_16u (i32.load16_u offset=25 align=1 (local.get $base)))
    (if (i32.ne (i32.and (local.get $i32_16s) (i32.const 0xffff)) (local.get $i32_16u))
      (then (local.set $err (i64.or (local.get $err) (i64.const 2))))
    )

    ;; 14. i64.load8_s & 15. i64.load8_u at base+27
    (local.set $i64_8s (i64.load8_s offset=27 (local.get $base)))
    (local.set $i64_8u (i64.load8_u offset=27 (local.get $base)))
    (if (i64.ne (i64.and (local.get $i64_8s) (i64.const 0xff)) (local.get $i64_8u))
      (then (local.set $err (i64.or (local.get $err) (i64.const 4))))
    )

    ;; 16. i64.load16_s & 17. i64.load16_u at base+28
    (local.set $i64_16s (i64.load16_s offset=28 align=1 (local.get $base)))
    (local.set $i64_16u (i64.load16_u offset=28 align=1 (local.get $base)))
    (if (i64.ne (i64.and (local.get $i64_16s) (i64.const 0xffff)) (local.get $i64_16u))
      (then (local.set $err (i64.or (local.get $err) (i64.const 8))))
    )

    ;; Now execute store #9: i64.store32 at base+26 (straddles 26..29 without touching 24,25,30,31)
    (i64.store32 offset=26 align=1 (local.get $base) (i64.or (i64.shr_u (local.get $v64) (i64.const 19)) (i64.const 0x80000000)))

    ;; 18. i64.load32_s & 19. i64.load32_u at base+26 (immediately forwarding from i64.store32)
    (local.set $i64_32s (i64.load32_s offset=26 align=1 (local.get $base)))
    (local.set $i64_32u (i64.load32_u offset=26 align=1 (local.get $base)))
    (if (i64.ne (i64.and (local.get $i64_32s) (i64.const 0xffffffff)) (local.get $i64_32u))
      (then (local.set $err (i64.or (local.get $err) (i64.const 16))))
    )

    ;; 20. i64.load at base+0 (unaligned straddling load) & base+3 (cross-store forwarding)
    (local.set $acc (call $mix64 (local.get $acc) (i64.load align=1 (local.get $base))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.load offset=3 align=1 (local.get $base))))

    ;; 21. i32.load at base+8 & base+5 (unaligned cross-boundary load)
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (i32.load offset=8 align=1 (local.get $base)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (i32.load offset=5 align=1 (local.get $base)))))

    ;; 22. f32.load at base+12 (exact round-trip check)
    (local.set $f32_out (f32.load offset=12 align=1 (local.get $base)))
    (if (i32.ne (i32.reinterpret_f32 (local.get $f32_out)) (i32.reinterpret_f32 (local.get $f32_in)))
      (then (local.set $err (i64.or (local.get $err) (i64.const 32))))
    )
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (i32.reinterpret_f32 (local.get $f32_out)))))

    ;; 23. f64.load at base+16 (exact round-trip check)
    (local.set $f64_out (f64.load offset=16 align=1 (local.get $base)))
    (if (i64.ne (i64.reinterpret_f64 (local.get $f64_out)) (i64.reinterpret_f64 (local.get $f64_in)))
      (then (local.set $err (i64.or (local.get $err) (i64.const 64))))
    )
    (local.set $acc (call $mix64 (local.get $acc) (i64.reinterpret_f64 (local.get $f64_out))))

    ;; Mix all narrowing load outputs & error bits
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_s (local.get $i32_8s))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (local.get $i32_8u))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_s (local.get $i32_16s))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (local.get $i32_16u))))
    (local.set $acc (call $mix64 (local.get $acc) (local.get $i64_8s)))
    (local.set $acc (call $mix64 (local.get $acc) (local.get $i64_8u)))
    (local.set $acc (call $mix64 (local.get $acc) (local.get $i64_16s)))
    (local.set $acc (call $mix64 (local.get $acc) (local.get $i64_16u)))
    (local.set $acc (call $mix64 (local.get $acc) (local.get $i64_32s)))
    (local.set $acc (call $mix64 (local.get $acc) (local.get $i64_32u)))
    (call $mix64 (local.get $acc) (i64.shl (local.get $err) (i64.const 48)))
  )

  ;; ----------------------------------------------------------------------------
  ;; Exercise large static offset=N immediates directly crossing 64 KiB page
  ;; boundaries and hitting the exact last valid bytes (262136..262143) of page 3.
  ;; Dynamic $delta is in [0..7].
  ;; ----------------------------------------------------------------------------
  (func $exercise_static_offsets (param $delta i32) (param $acc i64) (result i64)
    (local $f32v f32)
    (local $f64v f64)

    ;; Page 0 -> Page 1 static boundary: offset=65532 (0xFFFC) + delta (0..7)
    (i64.store offset=65532 align=1 (local.get $delta) (local.get $acc))
    (local.set $acc (call $mix64 (local.get $acc) (i64.load offset=65532 align=1 (local.get $delta))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_s (i32.load16_s offset=65535 align=1 (local.get $delta)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.load32_s offset=65534 align=1 (local.get $delta))))

    ;; Page 1 -> Page 2 static boundary: offset=131068 (0x1FFFC) + delta
    (local.set $f64v (f64.reinterpret_i64 (i64.and (local.get $acc) (i64.const 0xbfffffffffffffff))))
    (f64.store offset=131068 align=1 (local.get $delta) (local.get $f64v))
    (local.set $acc (call $mix64 (local.get $acc) (i64.reinterpret_f64 (f64.load offset=131068 align=1 (local.get $delta)))))
    (i32.store16 offset=131071 align=1 (local.get $delta) (i32.wrap_i64 (local.get $acc)))
    (local.set $acc (call $mix64 (local.get $acc) (i64.load16_s offset=131071 align=1 (local.get $delta))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.load16_u offset=131071 align=1 (local.get $delta))))

    ;; Page 2 -> Page 3 static boundary: offset=196605 (0x2FFFD) + delta
    (local.set $f32v (f32.reinterpret_i32 (i32.and (i32.wrap_i64 (local.get $acc)) (i32.const 0xbfffffff))))
    (f32.store offset=196605 align=1 (local.get $delta) (local.get $f32v))
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (i32.reinterpret_f32 (f32.load offset=196605 align=1 (local.get $delta))))))
    (i64.store32 offset=196606 align=1 (local.get $delta) (local.get $acc))
    (local.set $acc (call $mix64 (local.get $acc) (i64.load32_u offset=196606 align=1 (local.get $delta))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (i32.load offset=196606 align=1 (local.get $delta)))))

    ;; Exact tail edge of 4-page linear memory (262144 bytes -> last index 262143)
    ;; Using base = 0 so effective address == static offset exactly!
    (i64.store offset=262136 align=1 (i32.const 0) (local.get $acc))
    (local.set $acc (call $mix64 (local.get $acc) (i64.load offset=262136 align=1 (i32.const 0))))

    (i32.store offset=262140 align=1 (i32.const 0) (i32.wrap_i64 (local.get $acc)))
    (local.set $acc (call $mix64 (local.get $acc) (i64.load32_s offset=262140 align=1 (i32.const 0))))

    (i64.store16 offset=262142 align=1 (i32.const 0) (i64.shr_u (local.get $acc) (i64.const 16)))
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_s (i32.load16_s offset=262142 align=1 (i32.const 0)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_u (i32.load16_u offset=262142 align=1 (i32.const 0)))))

    (i32.store8 offset=262143 (i32.const 0) (i32.wrap_i64 (local.get $acc)))
    (local.set $acc (call $mix64 (local.get $acc) (i64.extend_i32_s (i32.load8_s offset=262143 (i32.const 0)))))
    (local.set $acc (call $mix64 (local.get $acc) (i64.load8_u offset=262143 (i32.const 0))))

    (i64.store8 offset=262143 (i32.const 0) (i64.xor (local.get $acc) (i64.const 0x81)))
    (local.set $acc (call $mix64 (local.get $acc) (i64.load8_s offset=262143 (i32.const 0))))
    (call $mix64 (local.get $acc) (i64.extend_i32_u (i32.load8_u offset=262143 (i32.const 0))))
  )

  ;; ----------------------------------------------------------------------------
  ;; Byte-by-byte unaligned sweep across a 128-byte window straddling a page edge
  ;; ----------------------------------------------------------------------------
  (func $sweep_boundary_window (param $start i32) (param $count i32) (param $acc i64) (result i64)
    (local $i i32)
    (local $addr i32)
    (local.set $i (i32.const 0))
    (loop $L
      (local.set $addr (i32.add (local.get $start) (local.get $i)))
      (local.set $acc (call $exercise_23_ops_at (local.get $addr) (local.get $acc)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br_if $L (i32.lt_u (local.get $i) (local.get $count)))
    )
    (local.get $acc)
  )

  ;; ----------------------------------------------------------------------------
  ;; Exported benchmark entry point
  ;; ----------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $acc i64)
    (local $round i32)
    (local $delta i32)

    (local.set $acc (i64.const 0x6a09e667f3bcc908))
    (local.set $acc (call $ensure_pages_and_probe_grow (local.get $acc)))

    ;; Re-seed all 4 boundary windows deterministically every call for 100% idempotency
    (call $seed_region (i32.const 0x0FE00) (i32.const 1024) (i64.const 0x10000001))
    (call $seed_region (i32.const 0x1FE00) (i32.const 1024) (i64.const 0x20000002))
    (call $seed_region (i32.const 0x2FE00) (i32.const 1024) (i64.const 0x30000003))
    (call $seed_region (i32.const 0x3FC00) (i32.const 1024) (i64.const 0x40000004))

    (local.set $round (i32.const 0))
    (loop $L_rounds
      ;; Sweep 64 consecutive byte offsets across each 64 KiB page boundary:
      ;; Page 0 -> Page 1 (0x0FFE0..0x1001F, accessing up to +31 -> crosses 0x10000)
      (local.set $acc (call $sweep_boundary_window (i32.const 0x0FFE0) (i32.const 64) (local.get $acc)))
      ;; Page 1 -> Page 2 (0x1FFE0..0x2001F -> crosses 0x20000)
      (local.set $acc (call $sweep_boundary_window (i32.const 0x1FFE0) (i32.const 64) (local.get $acc)))
      ;; Page 2 -> Page 3 (0x2FFE0..0x3001F -> crosses 0x30000)
      (local.set $acc (call $sweep_boundary_window (i32.const 0x2FFE0) (i32.const 64) (local.get $acc)))
      ;; Tail of Page 3 (0x3FFA0..0x3FFDF, accessing up to 0x3FFDF+31 = 0x3FFFE)
      (local.set $acc (call $sweep_boundary_window (i32.const 0x3FFA0) (i32.const 64) (local.get $acc)))

      ;; Static offset=N sweeps across all 8 alignment residues (delta = 0..7)
      (local.set $delta (i32.const 0))
      (loop $L_delta
        (local.set $acc (call $exercise_static_offsets (local.get $delta) (local.get $acc)))
        (local.set $delta (i32.add (local.get $delta) (i32.const 1)))
        (br_if $L_delta (i32.lt_u (local.get $delta) (i32.const 8)))
      )

      (local.set $round (i32.add (local.get $round) (i32.const 1)))
      (br_if $L_rounds (i32.lt_u (local.get $round) (i32.const 16)))
    )

    (local.get $acc)
  )
)
