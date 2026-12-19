(module
  ;; ============================================================================
  ;; multivalue-tuple-coroutine (Wasm 2.0)
  ;; Pure operand-stack multi-value coroutine pipeline (ZERO linear memory!).
  ;; Passes and returns 4-, 5-, and 6-wide heterogeneous tuples directly across:
  ;;   - multi-value func calls:
  ;;       4-tuple: (i64, i64, i32, i32)
  ;;       5-tuple: (i64, i64, i32, i32, i32)
  ;;       6-tuple: (i64, i64, i32, i32, f64, i32)
  ;;   - multi-value block (param ...) (result ...) with early br & br_if
  ;;   - multi-value loop  (param ...) (result ...) with stack-carried br_if
  ;;   - multi-value if    (param ...) (result ...) (then ...) (else ...)
  ;;   - multi-value br_table coroutine state dispatch across nested blocks
  ;; Strictly pure, zero imports, 100% deterministic across V8 and Wasmtime.
  ;; ============================================================================

  (type $sig4 (func (param i64 i64 i32 i32) (result i64 i64 i32 i32)))
  (type $sig5 (func (param i64 i64 i32 i32 i32) (result i64 i64 i32 i32 i32)))
  (type $sig6 (func (param i64 i64 i32 i32 f64 i32) (result i64 i64 i32 i32 f64 i32)))

  ;; ----------------------------------------------------------------------------
  ;; Stage A: 4-tuple ARX/Speck-like mixer with multi-value block + early br_if
  ;;          and multi-value if (param i64 i64 i32 i32) (result i64 i64 i32 i32)
  ;; ----------------------------------------------------------------------------
  (func $coro_arx4 (type $sig4)
    (param $x i64) (param $y i64) (param $k i32) (param $mode i32)
    (result i64 i64 i32 i32)
    (local $a i64)
    (local $b i64)
    (local $c i32)
    (local $d i32)

    ;; Push 4-tuple onto stack and enter multi-value block
    local.get $x
    local.get $y
    local.get $k
    local.get $mode
    block $fast_exit (param i64 i64 i32 i32) (result i64 i64 i32 i32)
      local.set $d
      local.set $c
      local.set $b
      local.set $a

      ;; Speck-style 64-bit ARX step
      (local.set $a (i64.add (i64.rotr (local.get $a) (i64.const 8)) (local.get $b)))
      (local.set $a (i64.xor (local.get $a) (i64.extend_i32_u (local.get $c))))
      (local.set $b (i64.xor (i64.rotl (local.get $b) (i64.const 3)) (local.get $a)))
      (local.set $c (i32.add (i32.rotl (local.get $c) (i32.const 5)) (i32.const 0x9e3779b9)))

      ;; Early multi-value exit when (mode & 3) == 0: returns 4-tuple directly on stack
      local.get $a
      local.get $b
      local.get $c
      local.get $d
      (i32.eqz (i32.and (local.get $d) (i32.const 3)))
      br_if $fast_exit

      ;; Otherwise consume the 4-tuple through a multi-value if/else
      (i32.and (local.get $d) (i32.const 1))
      if (param i64 i64 i32 i32) (result i64 i64 i32 i32)
        local.set $d
        local.set $c
        local.set $b
        local.set $a
        (i64.xor (local.get $a) (i64.rotl (local.get $b) (i64.const 17)))
        (i64.add (local.get $b) (i64.const 0x517cc1b727220a95))
        (i32.xor (local.get $c) (i32.wrap_i64 (local.get $a)))
        (i32.add (local.get $d) (i32.const 1))
      else
        local.set $d
        local.set $c
        local.set $b
        local.set $a
        (i64.add (local.get $a) (i64.const 0x9e3779b97f4a7c15))
        (i64.xor (local.get $b) (i64.rotr (local.get $a) (i64.const 23)))
        (i32.add (local.get $c) (i32.wrap_i64 (local.get $b)))
        (i32.xor (local.get $d) (i32.const 3))
      end
    end
  )

  ;; ----------------------------------------------------------------------------
  ;; Stage B: 5-tuple Feistel coroutine with multi-value loop carrying all 5 values
  ;;          across the loop back-edge strictly on the operand stack!
  ;; ----------------------------------------------------------------------------
  (func $coro_feistel5 (type $sig5)
    (param $s0 i64) (param $s1 i64) (param $t0 i32) (param $t1 i32) (param $rounds i32)
    (result i64 i64 i32 i32 i32)
    (local $a i64)
    (local $b i64)
    (local $u i32)
    (local $v i32)
    (local $rem i32)
    (local $f i64)

    local.get $s0
    local.get $s1
    local.get $t0
    local.get $t1
    local.get $rounds
    loop $feistel_lp (param i64 i64 i32 i32 i32) (result i64 i64 i32 i32 i32)
      local.set $rem
      local.set $v
      local.set $u
      local.set $b
      local.set $a

      ;; Round function F(b, u, v)
      (local.set $f
        (i64.mul
          (i64.xor (local.get $b) (i64.extend_i32_u (i32.rotl (local.get $u) (i32.const 7))))
          (i64.const 0xbf58476d1ce4e5b9)
        )
      )
      (local.set $f (i64.xor (local.get $f) (i64.shr_u (local.get $f) (i64.const 27))))

      ;; Push next 5-tuple onto stack: (b, a ^ f, u + v, v ^ low32(f), rem - 1)
      local.get $b
      (i64.xor (local.get $a) (local.get $f))
      (i32.add (local.get $u) (i32.rotl (local.get $v) (i32.const 11)))
      (i32.xor (local.get $v) (i32.wrap_i64 (local.get $f)))
      (local.tee $rem (i32.sub (local.get $rem) (i32.const 1)))

      ;; Stack now holds 5-tuple (i64 i64 i32 i32 i32); loop while rem > 0
      (i32.gt_s (local.get $rem) (i32.const 0))
      br_if $feistel_lp
    end
  )

  ;; ----------------------------------------------------------------------------
  ;; Stage C: 6-tuple coroutine state dispatcher using nested multi-value blocks
  ;;          and br_table across 4 coroutine yield states.
  ;;          Tuple: (s0: i64, s1: i64, s2: i32, s3: i32, phase: f64, tag: i32)
  ;; ----------------------------------------------------------------------------
  (func $coro_dispatch6 (type $sig6)
    (param $s0 i64) (param $s1 i64) (param $s2 i32) (param $s3 i32) (param $ph f64) (param $tag i32)
    (result i64 i64 i32 i32 f64 i32)
    (local $a i64)
    (local $b i64)
    (local $c i32)
    (local $d i32)
    (local $e f64)
    (local $g i32)
    (local $u i64)

    ;; Outer multi-value block collects the 6-tuple returned from any br_table arm
    block $done (result i64 i64 i32 i32 f64 i32)
      block $st3 (result i64 i64 i32 i32 f64 i32)
        block $st2 (result i64 i64 i32 i32 f64 i32)
          block $st1 (result i64 i64 i32 i32 f64 i32)
            block $st0 (result i64 i64 i32 i32 f64 i32)
              ;; Push all 6 values once on stack before br_table dispatch!
              local.get $s0
              local.get $s1
              local.get $s2
              local.get $s3
              local.get $ph
              local.get $tag
              (i32.and (local.get $tag) (i32.const 3))
              br_table $st0 $st1 $st2 $st3
            end
            ;; Arm 0: Producer -> invokes 4-tuple ARX coroutine directly on lower 4 lanes
            local.set $g
            local.set $e
            ;; Stack currently has (s0, s1, s2, s3) — feed directly into $coro_arx4!
            call $coro_arx4
            ;; Stack now has transformed (s0', s1', s2', s3'); push updated (ph, tag)
            (f64.add (f64.mul (local.get $e) (f64.const 0.75)) (f64.const 0.3125))
            (i32.add (local.get $g) (i32.const 1))
            br $done
          end
          ;; Arm 1: Feistel filter -> invokes 5-tuple loop coroutine on (s0, s1, s2, s3, 4)
          local.set $g
          local.set $e
          ;; Stack holds (s0, s1, s2, s3); push rounds=4 and call $coro_feistel5
          i32.const 4
          call $coro_feistel5
          drop ;; drop final rem (0)
          ;; Stack holds (s0', s1', s2', s3'); push damped f64 phase and next tag
          (f64.sub (f64.mul (local.get $e) (f64.const -0.625)) (f64.const 0.1875))
          (i32.add (local.get $g) (i32.const 1))
          br $done
        end
        ;; Arm 2: Bounded f64 Kalman/oscillator step feeding bit-exact integer back into lanes
        local.set $g
        local.set $e
        local.set $d
        local.set $c
        local.set $b
        local.set $a

        ;; Drive phase with bounded normalized sample in [-1.0, 1.0], keeping |e| <= 4.0 (strictly finite)
        (local.set $e
          (f64.add
            (f64.mul (local.get $e) (f64.const 0.5))
            (f64.mul
              (f64.convert_i32_s (i32.sub (i32.and (local.get $c) (i32.const 255)) (i32.const 128)))
              (f64.const 0.0078125)
            )
          )
        )
        ;; Normalize -0.0 -> +0.0 before reinterpreting guaranteed-finite f64 bits
        (local.set $e (f64.add (local.get $e) (f64.const 0.0)))
        (local.set $u (i64.reinterpret_f64 (local.get $e)))

        (i64.xor (local.get $a) (local.get $u))
        (i64.add (local.get $b) (i64.rotr (local.get $u) (i64.const 19)))
        (i32.xor (local.get $c) (i32.wrap_i64 (local.get $u)))
        (i32.add (local.get $d) (i32.const 7))
        local.get $e
        (i32.add (local.get $g) (i32.const 1))
        br $done
      end
      ;; Arm 3: Cross-lane fold & phase reflection via multi-value if on 6-tuple
      local.set $g
      local.set $e
      local.set $d
      local.set $c
      local.set $b
      local.set $a

      local.get $a
      local.get $b
      local.get $c
      local.get $d
      local.get $e
      local.get $g
      (f64.ge (local.get $e) (f64.const 0.0))
      if (param i64 i64 i32 i32 f64 i32) (result i64 i64 i32 i32 f64 i32)
        local.set $g
        local.set $e
        local.set $d
        local.set $c
        local.set $b
        local.set $a
        (i64.rotl (i64.xor (local.get $a) (local.get $b)) (i64.const 13))
        (i64.add (local.get $b) (i64.extend_i32_u (local.get $c)))
        (i32.rotl (i32.xor (local.get $c) (local.get $d)) (i32.const 9))
        (i32.add (local.get $d) (i32.const 13))
        (f64.mul (local.get $e) (f64.const -0.5))
        (i32.add (local.get $g) (i32.const 1))
      else
        local.set $g
        local.set $e
        local.set $d
        local.set $c
        local.set $b
        local.set $a
        (i64.add (local.get $a) (i64.extend_i32_u (local.get $d)))
        (i64.rotr (i64.xor (local.get $b) (local.get $a)) (i64.const 11))
        (i32.add (local.get $c) (i32.const 29))
        (i32.rotr (i32.xor (local.get $d) (local.get $c)) (i32.const 5))
        (f64.add (f64.mul (local.get $e) (f64.const -0.5)) (f64.const 0.25))
        (i32.add (local.get $g) (i32.const 1))
      end
    end
  )

  ;; ----------------------------------------------------------------------------
  ;; Coroutine stream driver: 6-tuple loop running $steps ticks strictly on stack
  ;; ----------------------------------------------------------------------------
  (func $run_stream
    (param $s0 i64) (param $s1 i64) (param $s2 i32) (param $s3 i32) (param $ph f64) (param $steps i32)
    (result i64 i64 i32 i32 f64 i32)
    (local $tick i32)
    (local $tmp_tag i32)
    (local $tmp_ph f64)

    (local.set $tick (i32.const 0))

    ;; Push initial 6-tuple onto operand stack before entering 6-wide multi-value loop
    local.get $s0
    local.get $s1
    local.get $s2
    local.get $s3
    local.get $ph
    i32.const 0
    loop $coro_loop (param i64 i64 i32 i32 f64 i32) (result i64 i64 i32 i32 f64 i32)
      ;; Feed 6-tuple directly into coroutine dispatcher
      call $coro_dispatch6

      ;; Feed returned 6-tuple directly into a multi-value post-yield hook (if/else on 6-tuple)
      (i32.and (local.get $tick) (i32.const 1))
      if (param i64 i64 i32 i32 f64 i32) (result i64 i64 i32 i32 f64 i32)
        ;; Even/odd branch 1: peel top 2 lanes, run 4-tuple ARX, re-push top 2 lanes
        local.set $tmp_tag
        local.set $tmp_ph
        call $coro_arx4
        local.get $tmp_ph
        local.get $tmp_tag
      else
        ;; Even/odd branch 2: peel top 2 lanes, run 5-tuple Feistel (2 rounds), re-push
        local.set $tmp_tag
        local.set $tmp_ph
        i32.const 2
        call $coro_feistel5
        drop
        local.get $tmp_ph
        local.get $tmp_tag
      end

      ;; Advance tick counter; stack still holds the complete 6-tuple for loop back-edge!
      (local.set $tick (i32.add (local.get $tick) (i32.const 1)))
      (i32.lt_u (local.get $tick) (local.get $steps))
      br_if $coro_loop
    end
  )

  ;; ----------------------------------------------------------------------------
  ;; Helper: fold a 6-tuple directly from the operand stack into an i64 digest
  ;; ----------------------------------------------------------------------------
  (func $fold_tuple6
    (param $s0 i64) (param $s1 i64) (param $s2 i32) (param $s3 i32) (param $ph f64) (param $tag i32)
    (result i64)
    (local $h i64)
    (local.set $h (i64.xor (local.get $s0) (i64.rotl (local.get $s1) (i64.const 17))))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (local.get $s2))) (i64.const 0x100000001b3)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.extend_i32_u (local.get $s3))) (i64.const 0x100000001b3)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.reinterpret_f64 (f64.add (local.get $ph) (f64.const 0.0)))) (i64.const 0x100000001b3)))
    (local.set $h (i64.xor (local.get $h) (i64.extend_i32_u (local.get $tag))))
    (i64.xor (local.get $h) (i64.shr_u (local.get $h) (i64.const 33)))
  )

  ;; ----------------------------------------------------------------------------
  ;; Exported benchmark: runs 4 multi-value 6-tuple coroutine streams (1024 ticks
  ;; each = 4096 yields) with zero memory spills and returns a u64 checksum.
  ;; ----------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $acc i64)

    ;; Stream 0: directly pipe 6-tuple return from $run_stream into $fold_tuple6!
    (call $run_stream
      (i64.const 0x0123456789abcdef)
      (i64.const 0xfedcba9876543210)
      (i32.const 0x13579bdf)
      (i32.const 0x2468ace0)
      (f64.const 0.125)
      (i32.const 1024)
    )
    call $fold_tuple6
    local.set $acc

    ;; Stream 1
    (call $run_stream
      (i64.xor (local.get $acc) (i64.const 0x6a09e667f3bcc908))
      (i64.const 0xbb67ae8584caa73b)
      (i32.const 0x3c6ef372)
      (i32.const 0xa54ff53a)
      (f64.const -0.375)
      (i32.const 1024)
    )
    call $fold_tuple6
    (i64.xor (local.get $acc))
    (i64.mul (i64.const 0x94d049bb133111eb))
    local.set $acc

    ;; Stream 2
    (call $run_stream
      (i64.const 0x510e527fade682d1)
      (i64.xor (local.get $acc) (i64.const 0x9b05688c2b3e6c1f))
      (i32.const 0x1f83d9ab)
      (i32.const 0x5be0cd19)
      (f64.const 0.625)
      (i32.const 1024)
    )
    call $fold_tuple6
    (i64.xor (local.get $acc))
    (i64.mul (i64.const 0xbf58476d1ce4e5b9))
    local.set $acc

    ;; Stream 3
    (call $run_stream
      (local.get $acc)
      (i64.rotl (local.get $acc) (i64.const 29))
      (i32.wrap_i64 (local.get $acc))
      (i32.wrap_i64 (i64.shr_u (local.get $acc) (i64.const 32)))
      (f64.const -0.875)
      (i32.const 1024)
    )
    call $fold_tuple6
    (i64.xor (local.get $acc))
    (local.tee $acc)
    (i64.shr_u (local.get $acc) (i64.const 31))
    i64.xor
  )
)
