(module
  ;; ==========================================================================
  ;; crf-viterbi-tagger: Linear-chain CRF Viterbi BIO entity sequence tagger
  ;; in handwritten Wasm 3.0 WAT.
  ;;
  ;; Wasm 3.0 features actively exercised:
  ;;   - multi-memory   (3 dedicated memories: $params, $emit, $lattice)
  ;;   - simd128        (f32x4 emission/transition arithmetic, v128 load/store)
  ;;   - relaxed-simd   (f32x4.relaxed_madd, f32x4.relaxed_max, i32x4.relaxed_laneselect)
  ;;   - tail-call      (return_call for Viterbi DP steps, backtrace, and batch loop)
  ;;
  ;; BIO Tagset (K = 16 states):
  ;;   0: O
  ;;   1: B-PER,  2: I-PER
  ;;   3: B-ORG,  4: I-ORG
  ;;   5: B-LOC,  6: I-LOC
  ;;   7: B-MISC, 8: I-MISC
  ;;   9: B-DATE, 10: I-DATE
  ;;  11: B-NUM,  12: I-NUM
  ;;  13: B-PROD, 14: I-PROD
  ;;  15: B-EVT
  ;;
  ;; Exact-dyadic f32 arithmetic (multiples of 1/16) guarantees 0-ULP bit-exact
  ;; agreement on f32x4.relaxed_madd and f32x4.relaxed_max across V8 & Wasmtime.
  ;; ==========================================================================

  ;; Memory 0 ($params): CRF transition matrix T[16][16], start[16], end[16],
  ;;                     emission weights W[16][32], bias b[16]
  ;;   0x0000..0x03FF : T[prev][curr]  (16 x 16 x 4 = 1024 B)
  ;;   0x0400..0x043F : start[16]      (64 B)
  ;;   0x0440..0x047F : end[16]        (64 B)
  ;;   0x0480..0x0C7F : W[16][32]      (2048 B)
  ;;   0x0C80..0x0CBF : b[16]          (64 B)
  (memory $params (export "memory") 2)

  ;; Memory 1 ($emit): Token feature vectors X[L][32] and emission logits E[L][16]
  ;;   0x0000..0xFFFF  : X[L][32] (L <= 512, 128 B per token)
  ;;   0x10000..0x1FFFF: E[L][16] (L <= 512, 64 B per token)
  (memory $emit 4)

  ;; Memory 2 ($lattice): Viterbi DP ping-pong rows, backpointer lattice, decoded tags
  ;;   0x0000..0x003F : dp_prev[16] (64 B)
  ;;   0x0040..0x007F : dp_curr[16] (64 B)
  ;;   0x0100..0x80FF : bp[L][16]   (L <= 512, 64 B per token)
  ;;   0x9000..0x97FF : tags[L]     (L <= 512, 4 B per token)
  (memory $lattice 4)

  ;; --------------------------------------------------------------------------
  ;; Helpers: deterministic LCG, exact dyadic quantization, FNV-1a 64-bit
  ;; --------------------------------------------------------------------------
  (func $lcg (param $s i32) (result i32)
    (i32.add (i32.mul (local.get $s) (i32.const 1664525)) (i32.const 1013904223))
  )

  (func $fnv_mix (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 1099511628211))
  )

  ;; Returns 1 if tag k is an I-* tag (even tag in {2, 4, 6, 8, 10, 12, 14}), else 0
  (func $is_i_tag (param $k i32) (result i32)
    (i32.and
      (i32.and (i32.gt_u (local.get $k) (i32.const 0)) (i32.lt_u (local.get $k) (i32.const 15)))
      (i32.eqz (i32.and (local.get $k) (i32.const 1)))
    )
  )

  ;; Returns 1 if transition prev -> curr is strictly valid under BIO grammar
  (func $bio_valid_trans (param $prev i32) (param $curr i32) (result i32)
    (if (call $is_i_tag (local.get $curr))
      (then
        ;; I-X (even k >= 2) can ONLY follow B-X (k - 1) or I-X (k)
        (return
          (i32.or
            (i32.eq (local.get $prev) (i32.sub (local.get $curr) (i32.const 1)))
            (i32.eq (local.get $prev) (local.get $curr))
          )
        )
      )
    )
    (i32.const 1)
  )

  ;; --------------------------------------------------------------------------
  ;; Initialize CRF parameters in $params (exact dyadic multiples of 0.25)
  ;; --------------------------------------------------------------------------
  (func $init_crf_params
    (local $p i32)
    (local $c i32)
    (local $d i32)
    (local $rng i32)
    (local $q i32)
    (local $score f32)
    (local $addr i32)

    (local.set $rng (i32.const 0x43524631))

    ;; 1. Transition matrix T[16][16] at $params 0x0000
    (local.set $p (i32.const 0))
    (block $bp_done
      (loop $bp_loop
        (br_if $bp_done (i32.ge_u (local.get $p) (i32.const 16)))
        (local.set $c (i32.const 0))
        (block $bc_done
          (loop $bc_loop
            (br_if $bc_done (i32.ge_u (local.get $c) (i32.const 16)))
            (local.set $rng (call $lcg (local.get $rng)))
            (local.set $addr (i32.shl (i32.add (i32.shl (local.get $p) (i32.const 4)) (local.get $c)) (i32.const 2)))
            (if (i32.eqz (call $bio_valid_trans (local.get $p) (local.get $c)))
              (then
                ;; Hard BIO constraint penalty: exact -65536.0
                (local.set $score (f32.const -65536.0))
              )
              (else
                ;; Learned dyadic potential in [-2.0, +4.5]
                (local.set $q (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 12)) (i32.const 15)) (i32.const 8)))
                ;; Boost self-continuation for O->O, B-X->I-X, and I-X->I-X
                (if (i32.and (i32.eqz (local.get $p)) (i32.eqz (local.get $c)))
                  (then (local.set $q (i32.add (local.get $q) (i32.const 6))))
                )
                (if (call $is_i_tag (local.get $c))
                  (then (local.set $q (i32.add (local.get $q) (i32.const 10))))
                )
                (local.set $score (f32.mul (f32.convert_i32_s (local.get $q)) (f32.const 0.25)))
              )
            )
            (f32.store $params (local.get $addr) (local.get $score))
            (local.set $c (i32.add (local.get $c) (i32.const 1)))
            (br $bc_loop)
          )
        )
        (local.set $p (i32.add (local.get $p) (i32.const 1)))
        (br $bp_loop)
      )
    )

    ;; 2. Start potentials start[16] at 0x0400 (1024) and end[16] at 0x0440 (1088)
    (local.set $c (i32.const 0))
    (block $bs_done
      (loop $bs_loop
        (br_if $bs_done (i32.ge_u (local.get $c) (i32.const 16)))
        (local.set $rng (call $lcg (local.get $rng)))
        (local.set $q (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 10)) (i32.const 7)) (i32.const 3)))
        (if (call $is_i_tag (local.get $c))
          (then
            ;; Sequence cannot begin on an I-* tag
            (f32.store $params (i32.add (i32.const 1024) (i32.shl (local.get $c) (i32.const 2))) (f32.const -65536.0))
          )
          (else
            (f32.store $params (i32.add (i32.const 1024) (i32.shl (local.get $c) (i32.const 2)))
              (f32.mul (f32.convert_i32_s (local.get $q)) (f32.const 0.25)))
          )
        )
        (local.set $rng (call $lcg (local.get $rng)))
        (local.set $q (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 10)) (i32.const 7)) (i32.const 3)))
        (f32.store $params (i32.add (i32.const 1088) (i32.shl (local.get $c) (i32.const 2)))
          (f32.mul (f32.convert_i32_s (local.get $q)) (f32.const 0.25)))
        ;; Emission bias b[16] at 0x0C80 (3200)
        (local.set $rng (call $lcg (local.get $rng)))
        (local.set $q (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 11)) (i32.const 7)) (i32.const 3)))
        (f32.store $params (i32.add (i32.const 3200) (i32.shl (local.get $c) (i32.const 2)))
          (f32.mul (f32.convert_i32_s (local.get $q)) (f32.const 0.25)))
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (br $bs_loop)
      )
    )

    ;; 3. Linear emission projection matrix W[16][32] at 0x0480 (1152)
    ;; Exact dyadic multiples of 0.25 in [-2.0, +2.0] with diagonal tag affinity
    (local.set $c (i32.const 0))
    (block $bw_done
      (loop $bw_loop
        (br_if $bw_done (i32.ge_u (local.get $c) (i32.const 16)))
        (local.set $d (i32.const 0))
        (block $bd_done
          (loop $bd_loop
            (br_if $bd_done (i32.ge_u (local.get $d) (i32.const 32)))
            (local.set $rng (call $lcg (local.get $rng)))
            (local.set $q (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 14)) (i32.const 7)) (i32.const 4)))
            ;; Give features (2*c) and (2*c + 1) positive affinity for tag c
            (if (i32.eq (i32.shr_u (local.get $d) (i32.const 1)) (local.get $c))
              (then (local.set $q (i32.add (local.get $q) (i32.const 6))))
            )
            (local.set $addr
              (i32.add (i32.const 1152)
                (i32.shl (i32.add (i32.shl (local.get $c) (i32.const 5)) (local.get $d)) (i32.const 2))))
            (f32.store $params (local.get $addr)
              (f32.mul (f32.convert_i32_s (local.get $q)) (f32.const 0.25)))
            (local.set $d (i32.add (local.get $d) (i32.const 1)))
            (br $bd_loop)
          )
        )
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (br $bw_loop)
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Synthesize token feature sequence X[L][32] in $emit with planted BIO entity spans
  ;; --------------------------------------------------------------------------
  (func $generate_token_features (param $len i32) (param $seed i32)
    (local $t i32)
    (local $d i32)
    (local $rng i32)
    (local $span_rem i32)
    (local $active_ent i32)
    (local $target_tag i32)
    (local $q i32)
    (local $addr i32)

    (local.set $rng (i32.xor (local.get $seed) (i32.const 0x1A2B3C4D)))
    (local.set $span_rem (i32.const 0))
    (local.set $active_ent (i32.const 0))

    (local.set $t (i32.const 0))
    (block $bt_done
      (loop $bt_loop
        (br_if $bt_done (i32.ge_u (local.get $t) (local.get $len)))
        (local.set $rng (call $lcg (local.get $rng)))

        ;; Sample latent BIO entity cue for realistic emission profiles
        (if (i32.gt_u (local.get $span_rem) (i32.const 0))
          (then
            ;; Continue entity with I-X (active_ent + 1) if < 15
            (local.set $target_tag
              (select (i32.add (local.get $active_ent) (i32.const 1)) (i32.const 0)
                      (i32.lt_u (local.get $active_ent) (i32.const 15))))
            (local.set $span_rem (i32.sub (local.get $span_rem) (i32.const 1)))
          )
          (else
            ;; With probability ~3/8 start a new entity span, else O (0)
            (if (i32.lt_u (i32.and (i32.shr_u (local.get $rng) (i32.const 8)) (i32.const 7)) (i32.const 3))
              (then
                (local.set $rng (call $lcg (local.get $rng)))
                ;; Pick B-* tag in {1, 3, 5, 7, 9, 11, 13, 15}
                (local.set $active_ent
                  (i32.or (i32.shl (i32.and (i32.shr_u (local.get $rng) (i32.const 12)) (i32.const 7)) (i32.const 1))
                          (i32.const 1)))
                (local.set $target_tag (local.get $active_ent))
                (local.set $span_rem (i32.and (i32.shr_u (local.get $rng) (i32.const 16)) (i32.const 3)))
              )
              (else
                (local.set $target_tag (i32.const 0))
              )
            )
          )
        )

        ;; Fill 32 exact-dyadic features for token t at $emit[t * 128 .. t * 128 + 124]
        (local.set $d (i32.const 0))
        (block $bd_done
          (loop $bd_loop
            (br_if $bd_done (i32.ge_u (local.get $d) (i32.const 32)))
            (local.set $rng (call $lcg (local.get $rng)))
            (local.set $q (i32.sub (i32.and (i32.shr_u (local.get $rng) (i32.const 15)) (i32.const 7)) (i32.const 3)))
            (if (i32.eq (i32.shr_u (local.get $d) (i32.const 1)) (local.get $target_tag))
              (then (local.set $q (i32.add (local.get $q) (i32.const 5))))
            )
            (local.set $addr (i32.add (i32.shl (local.get $t) (i32.const 7)) (i32.shl (local.get $d) (i32.const 2))))
            (f32.store $emit (local.get $addr) (f32.mul (f32.convert_i32_s (local.get $q)) (f32.const 0.25)))
            (local.set $d (i32.add (local.get $d) (i32.const 1)))
            (br $bd_loop)
          )
        )

        (local.set $t (i32.add (local.get $t) (i32.const 1)))
        (br $bt_loop)
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Compute Emission Logit Matrix E[L][16] = X[L][32] * W[16][32]^T + b[16]
  ;; Uses multi-memory ($emit x $params) and f32x4.relaxed_madd (exact dyadic)
  ;; --------------------------------------------------------------------------
  (func $compute_emissions (param $len i32)
    (local $t i32)
    (local $k i32)
    (local $x_base i32)
    (local $w_base i32)
    (local $e_addr i32)
    (local $acc v128)
    (local $sum f32)

    (local.set $t (i32.const 0))
    (block $bt_done
      (loop $bt_loop
        (br_if $bt_done (i32.ge_u (local.get $t) (local.get $len)))
        (local.set $x_base (i32.shl (local.get $t) (i32.const 7)))

        (local.set $k (i32.const 0))
        (block $bk_done
          (loop $bk_loop
            (br_if $bk_done (i32.ge_u (local.get $k) (i32.const 16)))
            (local.set $w_base (i32.add (i32.const 1152) (i32.shl (local.get $k) (i32.const 7))))

            ;; 32-element dot product via 8 unrolled f32x4.relaxed_madd operations
            (local.set $acc (v128.const f32x4 0.0 0.0 0.0 0.0))
            (local.set $acc (f32x4.relaxed_madd (v128.load $emit (local.get $x_base))                       (v128.load $params (local.get $w_base))                       (local.get $acc)))
            (local.set $acc (f32x4.relaxed_madd (v128.load $emit (i32.add (local.get $x_base) (i32.const 16)))  (v128.load $params (i32.add (local.get $w_base) (i32.const 16)))  (local.get $acc)))
            (local.set $acc (f32x4.relaxed_madd (v128.load $emit (i32.add (local.get $x_base) (i32.const 32)))  (v128.load $params (i32.add (local.get $w_base) (i32.const 32)))  (local.get $acc)))
            (local.set $acc (f32x4.relaxed_madd (v128.load $emit (i32.add (local.get $x_base) (i32.const 48)))  (v128.load $params (i32.add (local.get $w_base) (i32.const 48)))  (local.get $acc)))
            (local.set $acc (f32x4.relaxed_madd (v128.load $emit (i32.add (local.get $x_base) (i32.const 64)))  (v128.load $params (i32.add (local.get $w_base) (i32.const 64)))  (local.get $acc)))
            (local.set $acc (f32x4.relaxed_madd (v128.load $emit (i32.add (local.get $x_base) (i32.const 80)))  (v128.load $params (i32.add (local.get $w_base) (i32.const 80)))  (local.get $acc)))
            (local.set $acc (f32x4.relaxed_madd (v128.load $emit (i32.add (local.get $x_base) (i32.const 96)))  (v128.load $params (i32.add (local.get $w_base) (i32.const 96)))  (local.get $acc)))
            (local.set $acc (f32x4.relaxed_madd (v128.load $emit (i32.add (local.get $x_base) (i32.const 112))) (v128.load $params (i32.add (local.get $w_base) (i32.const 112))) (local.get $acc)))

            ;; Horizontal sum of 4 exact dyadic lanes + bias b[k]
            (local.set $sum
              (f32.add
                (f32.add
                  (f32.add (f32x4.extract_lane 0 (local.get $acc)) (f32x4.extract_lane 1 (local.get $acc)))
                  (f32.add (f32x4.extract_lane 2 (local.get $acc)) (f32x4.extract_lane 3 (local.get $acc)))
                )
                (f32.load $params (i32.add (i32.const 3200) (i32.shl (local.get $k) (i32.const 2))))
              )
            )
            (local.set $e_addr (i32.add (i32.const 65536) (i32.add (i32.shl (local.get $t) (i32.const 6)) (i32.shl (local.get $k) (i32.const 2)))))
            (f32.store $emit (local.get $e_addr) (local.get $sum))

            (local.set $k (i32.add (local.get $k) (i32.const 1)))
            (br $bk_loop)
          )
        )

        (local.set $t (i32.add (local.get $t) (i32.const 1)))
        (br $bt_loop)
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Tail-recursive Viterbi Forward DP Step (t = 1 .. L-1)
  ;; Computes dp_curr[c] = E[t][c] + max_p (dp_prev[p] + T[p][c])
  ;; and backpointer bp[t][c] = argmax_p (dp_prev[p] + T[p][c])
  ;; using f32x4.relaxed_max + i32x4.relaxed_laneselect across $params/$emit/$lattice.
  ;; --------------------------------------------------------------------------
  (func $viterbi_step (param $t i32) (param $len i32)
    (local $blk i32)
    (local $p i32)
    (local $best_v v128)
    (local $best_bp v128)
    (local $cand v128)
    (local $mask v128)
    (local $emit_off i32)
    (local $bp_off i32)

    (if (i32.ge_u (local.get $t) (local.get $len))
      (then (return))
    )

    ;; Process 16 target states in 4 SIMD blocks of 4 states (byte offsets 0, 16, 32, 48)
    (local.set $blk (i32.const 0))
    (block $bblk_done
      (loop $bblk_loop
        (br_if $bblk_done (i32.ge_u (local.get $blk) (i32.const 64)))

        ;; Initialize with prev = 0
        (local.set $best_v
          (f32x4.add
            (f32x4.splat (f32.load $lattice (i32.const 0)))
            (v128.load $params (local.get $blk))
          )
        )
        (local.set $best_bp (v128.const i32x4 0 0 0 0))

        ;; Scan prev = 1 .. 15
        (local.set $p (i32.const 1))
        (block $bp_done
          (loop $bp_loop
            (br_if $bp_done (i32.ge_u (local.get $p) (i32.const 16)))
            (local.set $cand
              (f32x4.add
                (f32x4.splat (f32.load $lattice (i32.shl (local.get $p) (i32.const 2))))
                (v128.load $params (i32.add (i32.shl (local.get $p) (i32.const 6)) (local.get $blk)))
              )
            )
            (local.set $mask (f32x4.gt (local.get $cand) (local.get $best_v)))
            ;; Relaxed SIMD max & laneselect (mask is all-0 or all-1 from f32x4.gt; finite exact values)
            (local.set $best_v (f32x4.relaxed_max (local.get $cand) (local.get $best_v)))
            (local.set $best_bp
              (i32x4.relaxed_laneselect
                (i32x4.splat (local.get $p))
                (local.get $best_bp)
                (local.get $mask)
              )
            )
            (local.set $p (i32.add (local.get $p) (i32.const 1)))
            (br $bp_loop)
          )
        )

        ;; Add emission score E[t][blk..blk+3] from $emit and store dp_curr + bp into $lattice
        (local.set $emit_off (i32.add (i32.const 65536) (i32.add (i32.shl (local.get $t) (i32.const 6)) (local.get $blk))))
        (local.set $best_v (f32x4.add (local.get $best_v) (v128.load $emit (local.get $emit_off))))
        (v128.store $lattice (i32.add (i32.const 64) (local.get $blk)) (local.get $best_v))

        (local.set $bp_off (i32.add (i32.const 256) (i32.add (i32.shl (local.get $t) (i32.const 6)) (local.get $blk))))
        (v128.store $lattice (local.get $bp_off) (local.get $best_bp))

        (local.set $blk (i32.add (local.get $blk) (i32.const 16)))
        (br $bblk_loop)
      )
    )

    ;; Copy dp_curr (0x0040..0x007F) -> dp_prev (0x0000..0x003F) in 4 v128 transfers
    (v128.store $lattice (i32.const 0)  (v128.load $lattice (i32.const 64)))
    (v128.store $lattice (i32.const 16) (v128.load $lattice (i32.const 80)))
    (v128.store $lattice (i32.const 32) (v128.load $lattice (i32.const 96)))
    (v128.store $lattice (i32.const 48) (v128.load $lattice (i32.const 112)))

    (return_call $viterbi_step (i32.add (local.get $t) (i32.const 1)) (local.get $len))
  )

  ;; --------------------------------------------------------------------------
  ;; Tail-recursive Viterbi Backtrace: fills $lattice tags[0..L-1] at 0x9000 (36864)
  ;; --------------------------------------------------------------------------
  (func $backtrace_step (param $t i32) (param $cur_tag i32)
    (local $prev_tag i32)
    (i32.store $lattice (i32.add (i32.const 36864) (i32.shl (local.get $t) (i32.const 2))) (local.get $cur_tag))
    (if (i32.eqz (local.get $t))
      (then (return))
    )
    (local.set $prev_tag
      (i32.load $lattice
        (i32.add (i32.const 256)
          (i32.add (i32.shl (local.get $t) (i32.const 6)) (i32.shl (local.get $cur_tag) (i32.const 2))))))
    (return_call $backtrace_step (i32.sub (local.get $t) (i32.const 1)) (local.get $prev_tag))
  )

  ;; --------------------------------------------------------------------------
  ;; Decode one sequence of length L, independently verify exact path score
  ;; and strict BIO grammar, and mix decoded tags + score into FNV-1a checksum.
  ;; --------------------------------------------------------------------------
  (func $decode_and_verify (param $len i32) (param $seed i32) (param $h i64) (result i64)
    (local $k i32)
    (local $t i32)
    (local $best_k i32)
    (local $best_score f32)
    (local $s f32)
    (local $verify_score f32)
    (local $prev_tag i32)
    (local $cur_tag i32)
    (local $entity_spans i32)

    ;; Generate features and compute emission logit matrix E[L][16]
    (call $generate_token_features (local.get $len) (local.get $seed))
    (call $compute_emissions (local.get $len))

    ;; Initialize dp_prev[0..15] = start[0..15] + E[0][0..15] (4 SIMD blocks)
    (v128.store $lattice (i32.const 0)
      (f32x4.add (v128.load $params (i32.const 1024)) (v128.load $emit (i32.const 65536))))
    (v128.store $lattice (i32.const 16)
      (f32x4.add (v128.load $params (i32.const 1040)) (v128.load $emit (i32.const 65552))))
    (v128.store $lattice (i32.const 32)
      (f32x4.add (v128.load $params (i32.const 1056)) (v128.load $emit (i32.const 65568))))
    (v128.store $lattice (i32.const 48)
      (f32x4.add (v128.load $params (i32.const 1072)) (v128.load $emit (i32.const 65584))))

    ;; Forward Viterbi DP via tail calls
    (call $viterbi_step (i32.const 1) (local.get $len))

    ;; Add terminal end potentials end[0..15] ($params 1088) to dp_prev and pick argmax
    (v128.store $lattice (i32.const 0)
      (f32x4.add (v128.load $lattice (i32.const 0))  (v128.load $params (i32.const 1088))))
    (v128.store $lattice (i32.const 16)
      (f32x4.add (v128.load $lattice (i32.const 16)) (v128.load $params (i32.const 1104))))
    (v128.store $lattice (i32.const 32)
      (f32x4.add (v128.load $lattice (i32.const 32)) (v128.load $params (i32.const 1120))))
    (v128.store $lattice (i32.const 48)
      (f32x4.add (v128.load $lattice (i32.const 48)) (v128.load $params (i32.const 1136))))

    (local.set $best_k (i32.const 0))
    (local.set $best_score (f32.load $lattice (i32.const 0)))
    (local.set $k (i32.const 1))
    (block $bf_done
      (loop $bf_loop
        (br_if $bf_done (i32.ge_u (local.get $k) (i32.const 16)))
        (local.set $s (f32.load $lattice (i32.shl (local.get $k) (i32.const 2))))
        (if (f32.gt (local.get $s) (local.get $best_score))
          (then
            (local.set $best_score (local.get $s))
            (local.set $best_k (local.get $k))
          )
        )
        (local.set $k (i32.add (local.get $k) (i32.const 1)))
        (br $bf_loop)
      )
    )

    ;; Backtrace globally optimal BIO tag path via tail calls
    (call $backtrace_step (i32.sub (local.get $len) (i32.const 1)) (local.get $best_k))

    ;; Independently recompute exact path score & assert strict BIO validity
    (local.set $prev_tag (i32.load $lattice (i32.const 36864)))
    (if (call $is_i_tag (local.get $prev_tag))
      (then (unreachable)) ;; Illegal BIO start
    )
    (local.set $verify_score
      (f32.add
        (f32.load $params (i32.add (i32.const 1024) (i32.shl (local.get $prev_tag) (i32.const 2))))
        (f32.load $emit   (i32.add (i32.const 65536) (i32.shl (local.get $prev_tag) (i32.const 2))))
      )
    )
    (local.set $entity_spans (i32.and (local.get $prev_tag) (i32.const 1))) ;; B-* tags are odd!
    (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (local.get $prev_tag))))

    (local.set $t (i32.const 1))
    (block $bv_done
      (loop $bv_loop
        (br_if $bv_done (i32.ge_u (local.get $t) (local.get $len)))
        (local.set $cur_tag (i32.load $lattice (i32.add (i32.const 36864) (i32.shl (local.get $t) (i32.const 2)))))
        (if (i32.eqz (call $bio_valid_trans (local.get $prev_tag) (local.get $cur_tag)))
          (then (unreachable)) ;; Illegal BIO transition
        )
        (local.set $verify_score
          (f32.add
            (f32.add
              (local.get $verify_score)
              (f32.load $params (i32.shl (i32.add (i32.shl (local.get $prev_tag) (i32.const 4)) (local.get $cur_tag)) (i32.const 2)))
            )
            (f32.load $emit (i32.add (i32.const 65536) (i32.add (i32.shl (local.get $t) (i32.const 6)) (i32.shl (local.get $cur_tag) (i32.const 2)))))
          )
        )
        (if (i32.and (local.get $cur_tag) (i32.const 1))
          (then (local.set $entity_spans (i32.add (local.get $entity_spans) (i32.const 1))))
        )
        (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (local.get $cur_tag))))
        (local.set $prev_tag (local.get $cur_tag))
        (local.set $t (i32.add (local.get $t) (i32.const 1)))
        (br $bv_loop)
      )
    )

    ;; Add terminal end potential and verify bit-exact match with Viterbi DP optimum
    (local.set $verify_score
      (f32.add
        (local.get $verify_score)
        (f32.load $params (i32.add (i32.const 1088) (i32.shl (local.get $prev_tag) (i32.const 2))))
      )
    )
    (if (f32.ne (local.get $verify_score) (local.get $best_score))
      (then (unreachable))
    )

    ;; Mix exact score bits and entity span count into checksum
    (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (i32.reinterpret_f32 (local.get $best_score)))))
    (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (local.get $entity_spans))))
    (local.get $h)
  )

  ;; --------------------------------------------------------------------------
  ;; Tail-recursive batch runner over 12 variable-length token sequences
  ;; --------------------------------------------------------------------------
  (func $run_batch (param $idx i32) (param $h i64) (result i64)
    (local $len i32)
    (local $seed i32)
    (local $nh i64)
    (if (i32.ge_u (local.get $idx) (i32.const 12))
      (then (return (local.get $h)))
    )
    ;; Sequence lengths from 64 to 240 tokens
    (local.set $len (i32.add (i32.const 64) (i32.mul (local.get $idx) (i32.const 16))))
    (local.set $seed (i32.add (i32.mul (local.get $idx) (i32.const 2654435761)) (i32.const 9001)))
    (local.set $nh (call $decode_and_verify (local.get $len) (local.get $seed) (local.get $h)))
    (return_call $run_batch (i32.add (local.get $idx) (i32.const 1)) (local.get $nh))
  )

  ;; Exported pure, idempotent benchmark entrypoint
  (func (export "benchmark") (result i64)
    (call $init_crf_params)
    (return_call $run_batch (i32.const 0) (i64.const -3750763034362895579))
  )
)
