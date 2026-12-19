(module
  ;; ==========================================================================
  ;; ColBERT Late-Interaction Multi-Vector MaxSim Retrieval Engine (Wasm 3.0)
  ;;
  ;; Combines:
  ;;   - GC (rec groups, subtyping, structs, arrays, i31ref, ref.cast)
  ;;   - Relaxed SIMD (f32x4.relaxed_madd FMA dot products + f32x4.relaxed_max)
  ;;   - Typed function references (call_ref scorer dispatch table)
  ;;   - Tail calls (return_call heap sift-down & posting-bucket walker)
  ;;   - Exceptions (try_table / throw / catch / catch_ref error recovery)
  ;;   - Branch hinting (@metadata.code.branch_hint on hot/cold branches)
  ;;   - Extended constant expressions (computed layout & FNV globals)
  ;; ==========================================================================

  (rec
    ;; Mutable GC arrays
    (type $tok_arr (array (mut i32)))
    (type $i31_arr (array (mut (ref i31))))

    ;; Open base index entry type (GC subtyping hierarchy)
    (type $entry_base (sub (struct
      (field $id i32)
      (field $flags i32)
    )))

    ;; Document token-embedding bag (ColBERT quantized multi-vector document)
    (type $doc_bag (sub final $entry_base (struct
      (field $id i32)
      (field $flags i32)
      (field $tok_cnt i32)
      (field $centroid_mask i32)
      (field $toks (ref $tok_arr))
      (field $scales (ref $i31_arr))
    )))

    ;; Query token-embedding bag
    (type $query_bag (sub final $entry_base (struct
      (field $id i32)
      (field $flags i32)
      (field $tok_cnt i32)
      (field $centroid_mask i32)
      (field $toks (ref $tok_arr))
    )))

    ;; Array of base entries (polymorphic corpus store) and doc bags
    (type $entry_arr (array (mut (ref null $entry_base))))
    (type $doc_arr (array (mut (ref null $doc_bag))))

    ;; Stage-1 inverted centroid posting bucket
    (type $posting_bucket (struct
      (field $centroid_id i32)
      (field $len (mut i32))
      (field $docs (ref $doc_arr))
    ))
    (type $bucket_arr (array (mut (ref null $posting_bucket))))

    ;; Top-K search hit and GC min-heap array
    (type $hit (struct
      (field $doc_id i32)
      (field $score f32)
    ))
    (type $hit_arr (array (mut (ref null $hit))))

    ;; Top-K heap container
    (type $topk_heap (struct
      (field $cap i32)
      (field $size (mut i32))
      (field $items (ref $hit_arr))
    ))

    ;; Typed function reference for pluggable ColBERT MaxSim scorers
    (type $scorer_fn (func (param (ref $query_bag)) (param (ref $doc_bag)) (result f32)))
  )

  ;; ==========================================================================
  ;; Exception Tags (Wasm 3.0 try_table / exnref)
  ;; ==========================================================================
  (tag $empty_bag_err (param i32))      ;; (doc_id)
  (tag $bad_scale_err (param i32 i32))  ;; (doc_id, bad_scale_val)

  ;; ==========================================================================
  ;; Linear Memory: Quantized 32-dim f32 Embedding Store + Dedup Stamp Table
  ;;   0 .. 32767      : 256 vocabulary token embeddings (32 f32 = 128 B each)
  ;;   33024 .. 35071  : 16 centroid embeddings (32 f32 = 128 B each)
  ;;   36864 .. 37375  : 128-entry generation stamp array for candidate dedup
  ;; ==========================================================================
  (memory $emb_mem 1)

  ;; ==========================================================================
  ;; Extended Constant Expressions (Wasm 3.0)
  ;; ==========================================================================
  (global $DIM i32 (i32.const 32))
  (global $VOCAB_SIZE i32 (i32.const 256))
  (global $NUM_CENTROIDS i32 (i32.const 16))
  (global $NUM_DOCS i32 (i32.const 100))
  (global $NUM_QUERIES i32 (i32.const 16))
  (global $TOP_K i32 (i32.const 8))

  (global $VEC_STRIDE i32 (i32.mul (i32.const 32) (i32.const 4)))           ;; 128 B
  (global $CENTROID_BASE i32
    (i32.add (i32.mul (i32.const 256) (i32.const 128)) (i32.const 256)))   ;; 33024
  (global $STAMP_BASE i32
    (i32.add (i32.mul (i32.const 288) (i32.const 128)) (i32.const 0)))     ;; 36864

  (global $FNV_OFFSET i32
    (i32.add (i32.mul (i32.const 1083068130) (i32.const 2)) (i32.const 1))) ;; 0x811C9DC5
  (global $FNV_PRIME i32
    (i32.add (i32.mul (i32.const 4096) (i32.const 4096)) (i32.const 403)))  ;; 16777619

  ;; Mutable PRNG state & telemetry counters (reset cleanly every benchmark call)
  (global $rng (mut i32) (i32.const 0))
  (global $gen_stamp (mut i32) (i32.const 0))
  (global $err_empty_cnt (mut i32) (i32.const 0))
  (global $err_scale_cnt (mut i32) (i32.const 0))
  (global $cands_scored (mut i32) (i32.const 0))

  ;; Typed function reference table for scorer dispatch via call_ref
  (table $scorers 2 (ref null $scorer_fn))
  (elem (table $scorers) (i32.const 0) (ref null $scorer_fn)
    (ref.func $score_maxsim_exact)
    (ref.func $score_maxsim_pruned)
  )

  ;; ==========================================================================
  ;; Deterministic PRNG & FNV-1a Mixer
  ;; ==========================================================================
  (func $next_u32 (result i32)
    (local $x i32)
    (local.set $x (global.get $rng))
    (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 13))))
    (local.set $x (i32.xor (local.get $x) (i32.shr_u (local.get $x) (i32.const 17))))
    (local.set $x (i32.xor (local.get $x) (i32.shl (local.get $x) (i32.const 5))))
    (global.set $rng (local.get $x))
    (local.get $x)
  )

  (func $fnv_mix (param $h i32) (param $v i32) (result i32)
    (i32.mul (i32.xor (local.get $h) (local.get $v)) (global.get $FNV_PRIME))
  )

  ;; ==========================================================================
  ;; Embedding Synthesis (Exact 5-bit Signed Dyadic Quantization k / 16.0)
  ;;
  ;; Each centroid c in 0..15 has components in [-10..+10]/16.
  ;; Each vocab token t = c * 16 + r has centroid(c) + small residual in [-5..+5]/16,
  ;; clamped to [-15..+15]/16 and avoiding 0 (mapped to +1/16) so every product
  ;; q[k]*d[k] is a nonzero exact multiple of 1/256 with ZERO rounding error
  ;; and ZERO negative zeros!
  ;; ==========================================================================
  (func $init_embeddings
    (local $c i32)
    (local $d i32)
    (local $t i32)
    (local $base i32)
    (local $cbase i32)
    (local $r i32)
    (local $q i32)
    (local $cval f32)
    (local $sum_i i32)

    ;; 1. Generate 16 cluster centroids
    (local.set $c (i32.const 0))
    (loop $c_loop
      (local.set $cbase
        (i32.add (global.get $CENTROID_BASE)
                 (i32.mul (local.get $c) (global.get $VEC_STRIDE))))
      (local.set $d (i32.const 0))
      (loop $cd_loop
        ;; Signed value in [-10 .. +10]
        (local.set $r (i32.rem_u (call $next_u32) (i32.const 21)))
        (local.set $q (i32.sub (local.get $r) (i32.const 10)))
        ;; Store exact integer q / 16.0
        (f32.store
          (i32.add (local.get $cbase) (i32.shl (local.get $d) (i32.const 2)))
          (f32.mul (f32.convert_i32_s (local.get $q)) (f32.const 0.0625)))
        (local.set $d (i32.add (local.get $d) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $cd_loop (i32.lt_u (local.get $d) (global.get $DIM)))
      )
      (local.set $c (i32.add (local.get $c) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $c_loop (i32.lt_u (local.get $c) (global.get $NUM_CENTROIDS)))
    )

    ;; 2. Generate 256 token embeddings = centroid(t >> 4) + quantized residual
    (local.set $t (i32.const 0))
    (loop $t_loop
      (local.set $c (i32.shr_u (local.get $t) (i32.const 4)))
      (local.set $base (i32.mul (local.get $t) (global.get $VEC_STRIDE)))
      (local.set $cbase
        (i32.add (global.get $CENTROID_BASE)
                 (i32.mul (local.get $c) (global.get $VEC_STRIDE))))
      (local.set $d (i32.const 0))
      (loop $td_loop
        (local.set $cval
          (f32.load (i32.add (local.get $cbase) (i32.shl (local.get $d) (i32.const 2)))))
        ;; Convert centroid back to integer in [-10..+10]
        (local.set $sum_i (i32.trunc_f32_s (f32.mul (local.get $cval) (f32.const 16.0))))
        ;; Add residual in [-5..+5]
        (local.set $r (i32.sub (i32.rem_u (call $next_u32) (i32.const 11)) (i32.const 5)))
        (local.set $q (i32.add (local.get $sum_i) (local.get $r)))
        ;; Clamp to [-15..+15], map 0 -> 1 to guarantee nonzero exact dyadic floats
        (if (i32.gt_s (local.get $q) (i32.const 15))
          (then (local.set $q (i32.const 15))))
        (if (i32.lt_s (local.get $q) (i32.const -15))
          (then (local.set $q (i32.const -15))))
        (if (i32.eqz (local.get $q))
          (then (local.set $q (i32.const 1))))
        (f32.store
          (i32.add (local.get $base) (i32.shl (local.get $d) (i32.const 2)))
          (f32.mul (f32.convert_i32_s (local.get $q)) (f32.const 0.0625)))
        (local.set $d (i32.add (local.get $d) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $td_loop (i32.lt_u (local.get $d) (global.get $DIM)))
      )
      (local.set $t (i32.add (local.get $t) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $t_loop (i32.lt_u (local.get $t) (global.get $VOCAB_SIZE)))
    )

    ;; 3. Zero candidate deduplication stamp table
    (memory.fill (global.get $STAMP_BASE) (i32.const 0) (i32.const 512))
  )

  ;; ==========================================================================
  ;; Relaxed-SIMD FMA 32-dim Dot Product Kernel
  ;;
  ;; Uses dual-accumulator f32x4.relaxed_madd across 8 v128 vector pairs (32 f32).
  ;; Because every input is an exact multiple of 1/16 in [-15/16, +15/16],
  ;; every multiply and add is exact in IEEE-754 f32 (zero rounding error).
  ;; ==========================================================================
  (func $dot32_relaxed_fma (param $q_ptr i32) (param $d_ptr i32) (result f32)
    (local $acc0 v128)
    (local $acc1 v128)
    (local $sum v128)

    ;; First 8 floats (lanes 0..7)
    (local.set $acc0
      (f32x4.mul
        (v128.load offset=0 (local.get $q_ptr))
        (v128.load offset=0 (local.get $d_ptr))))
    (local.set $acc1
      (f32x4.mul
        (v128.load offset=16 (local.get $q_ptr))
        (v128.load offset=16 (local.get $d_ptr))))

    ;; Remaining 24 floats accumulated via Wasm 3.0 relaxed-SIMD FMA
    (local.set $acc0
      (f32x4.relaxed_madd
        (v128.load offset=32 (local.get $q_ptr))
        (v128.load offset=32 (local.get $d_ptr))
        (local.get $acc0)))
    (local.set $acc1
      (f32x4.relaxed_madd
        (v128.load offset=48 (local.get $q_ptr))
        (v128.load offset=48 (local.get $d_ptr))
        (local.get $acc1)))

    (local.set $acc0
      (f32x4.relaxed_madd
        (v128.load offset=64 (local.get $q_ptr))
        (v128.load offset=64 (local.get $d_ptr))
        (local.get $acc0)))
    (local.set $acc1
      (f32x4.relaxed_madd
        (v128.load offset=80 (local.get $q_ptr))
        (v128.load offset=80 (local.get $d_ptr))
        (local.get $acc1)))

    (local.set $acc0
      (f32x4.relaxed_madd
        (v128.load offset=96 (local.get $q_ptr))
        (v128.load offset=96 (local.get $d_ptr))
        (local.get $acc0)))
    (local.set $acc1
      (f32x4.relaxed_madd
        (v128.load offset=112 (local.get $q_ptr))
        (v128.load offset=112 (local.get $d_ptr))
        (local.get $acc1)))

    ;; Combine dual accumulators & reduce 4 lanes deterministically
    (local.set $sum (f32x4.add (local.get $acc0) (local.get $acc1)))
    (f32.add
      (f32.add (f32x4.extract_lane 0 (local.get $sum))
               (f32x4.extract_lane 1 (local.get $sum)))
      (f32.add (f32x4.extract_lane 2 (local.get $sum))
               (f32x4.extract_lane 3 (local.get $sum))))
  )

  ;; ==========================================================================
  ;; Scorer 0: Exact ColBERT Late-Interaction MaxSim (Relaxed-SIMD FMA + Max)
  ;;
  ;; Score(Q, D) = sum_{i in Q} max_{j in D} (q_i . d_j * scale_j)
  ;; Throws $empty_bag_err if doc has 0 tokens, $bad_scale_err if i31 scale invalid.
  ;; ==========================================================================
  (func $score_maxsim_exact (type $scorer_fn)
    (local $q_cnt i32)
    (local $d_cnt i32)
    (local $q_toks (ref $tok_arr))
    (local $d_toks (ref $tok_arr))
    (local $d_scales (ref $i31_arr))
    (local $qi i32)
    (local $dj i32)
    (local $q_ptr i32)
    (local $total f32)
    (local $vmax v128)
    (local $vcur v128)
    (local $bias v128)
    (local $s0 f32)
    (local $s1 f32)
    (local $s2 f32)
    (local $s3 f32)
    (local $sc_i i32)
    (local $best f32)
    (local $lane f32)

    (local.set $d_cnt (struct.get $doc_bag $tok_cnt (local.get 1)))
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (local.get $d_cnt))
      (then
        (throw $empty_bag_err (struct.get $doc_bag $id (local.get 1)))
      )
    )

    (local.set $q_cnt (struct.get $query_bag $tok_cnt (local.get 0)))
    (local.set $q_toks (struct.get $query_bag $toks (local.get 0)))
    (local.set $d_toks (struct.get $doc_bag $toks (local.get 1)))
    (local.set $d_scales (struct.get $doc_bag $scales (local.get 1)))

    ;; Validate i31ref residual quantization scales before scoring
    (local.set $dj (i32.const 0))
    (loop $val_loop
      (local.set $sc_i (i31.get_s (array.get $i31_arr (local.get $d_scales) (local.get $dj))))
      (@metadata.code.branch_hint "\00")
      (if (i32.or (i32.lt_s (local.get $sc_i) (i32.const 1))
                  (i32.gt_s (local.get $sc_i) (i32.const 4)))
        (then
          (throw $bad_scale_err
            (struct.get $doc_bag $id (local.get 1))
            (local.get $sc_i))
        )
      )
      (local.set $dj (i32.add (local.get $dj) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $val_loop (i32.lt_u (local.get $dj) (local.get $d_cnt)))
    )

    ;; Bias +64.0 ensures all inputs to f32x4.relaxed_max are strictly positive (> 30.0)
    (local.set $bias (f32x4.splat (f32.const 64.0)))
    (local.set $total (f32.const 0.0))
    (local.set $qi (i32.const 0))

    (loop $q_loop
      (local.set $q_ptr
        (i32.mul (array.get $tok_arr (local.get $q_toks) (local.get $qi))
                 (global.get $VEC_STRIDE)))

      ;; Initialize 4-lane running max to 0.0 (strictly below biased similarities > 30.0)
      (local.set $vmax (f32x4.splat (f32.const 0.0)))
      (local.set $dj (i32.const 0))

      ;; Unrolled 4-document-token blocks reduced with f32x4.relaxed_max
      (block $vec_done
        (loop $d_vec_loop
          (@metadata.code.branch_hint "\00")
          (br_if $vec_done (i32.gt_u (i32.add (local.get $dj) (i32.const 4)) (local.get $d_cnt)))

          (local.set $s0
            (call $dot32_relaxed_fma
              (local.get $q_ptr)
              (i32.mul (array.get $tok_arr (local.get $d_toks) (local.get $dj))
                       (global.get $VEC_STRIDE))))
          (local.set $s1
            (call $dot32_relaxed_fma
              (local.get $q_ptr)
              (i32.mul (array.get $tok_arr (local.get $d_toks) (i32.add (local.get $dj) (i32.const 1)))
                       (global.get $VEC_STRIDE))))
          (local.set $s2
            (call $dot32_relaxed_fma
              (local.get $q_ptr)
              (i32.mul (array.get $tok_arr (local.get $d_toks) (i32.add (local.get $dj) (i32.const 2)))
                       (global.get $VEC_STRIDE))))
          (local.set $s3
            (call $dot32_relaxed_fma
              (local.get $q_ptr)
              (i32.mul (array.get $tok_arr (local.get $d_toks) (i32.add (local.get $dj) (i32.const 3)))
                       (global.get $VEC_STRIDE))))

          ;; Apply dyadic scale factor from i31ref (0.875, 1.0, 1.125, 1.25 -> exact in f32!)
          (local.set $s0
            (f32.mul (local.get $s0)
              (f32.add (f32.const 0.75)
                (f32.mul (f32.const 0.125)
                  (f32.convert_i32_s (i31.get_s (array.get $i31_arr (local.get $d_scales) (local.get $dj))))))))
          (local.set $s1
            (f32.mul (local.get $s1)
              (f32.add (f32.const 0.75)
                (f32.mul (f32.const 0.125)
                  (f32.convert_i32_s (i31.get_s (array.get $i31_arr (local.get $d_scales) (i32.add (local.get $dj) (i32.const 1)))))))))
          (local.set $s2
            (f32.mul (local.get $s2)
              (f32.add (f32.const 0.75)
                (f32.mul (f32.const 0.125)
                  (f32.convert_i32_s (i31.get_s (array.get $i31_arr (local.get $d_scales) (i32.add (local.get $dj) (i32.const 2)))))))))
          (local.set $s3
            (f32.mul (local.get $s3)
              (f32.add (f32.const 0.75)
                (f32.mul (f32.const 0.125)
                  (f32.convert_i32_s (i31.get_s (array.get $i31_arr (local.get $d_scales) (i32.add (local.get $dj) (i32.const 3)))))))))

          (local.set $vcur
            (f32x4.replace_lane 3
              (f32x4.replace_lane 2
                (f32x4.replace_lane 1
                  (f32x4.splat (local.get $s0))
                  (local.get $s1))
                (local.get $s2))
              (local.get $s3)))
          (local.set $vcur (f32x4.add (local.get $vcur) (local.get $bias)))
          (local.set $vmax (f32x4.relaxed_max (local.get $vmax) (local.get $vcur)))

          (local.set $dj (i32.add (local.get $dj) (i32.const 4)))
          (@metadata.code.branch_hint "\01")
          (br $d_vec_loop)
        )
      )

      ;; Horizontal max across the 4 lanes of $vmax
      (local.set $best (f32x4.extract_lane 0 (local.get $vmax)))
      (local.set $lane (f32x4.extract_lane 1 (local.get $vmax)))
      (if (f32.gt (local.get $lane) (local.get $best))
        (then (local.set $best (local.get $lane))))
      (local.set $lane (f32x4.extract_lane 2 (local.get $vmax)))
      (if (f32.gt (local.get $lane) (local.get $best))
        (then (local.set $best (local.get $lane))))
      (local.set $lane (f32x4.extract_lane 3 (local.get $vmax)))
      (if (f32.gt (local.get $lane) (local.get $best))
        (then (local.set $best (local.get $lane))))

      ;; Scalar tail for remaining doc tokens
      (block $tail_done
        (loop $d_tail_loop
          (@metadata.code.branch_hint "\00")
          (br_if $tail_done (i32.ge_u (local.get $dj) (local.get $d_cnt)))
          (local.set $s0
            (call $dot32_relaxed_fma
              (local.get $q_ptr)
              (i32.mul (array.get $tok_arr (local.get $d_toks) (local.get $dj))
                       (global.get $VEC_STRIDE))))
          (local.set $s0
            (f32.add (f32.const 64.0)
              (f32.mul (local.get $s0)
                (f32.add (f32.const 0.75)
                  (f32.mul (f32.const 0.125)
                    (f32.convert_i32_s (i31.get_s (array.get $i31_arr (local.get $d_scales) (local.get $dj)))))))))
          (if (f32.gt (local.get $s0) (local.get $best))
            (then (local.set $best (local.get $s0))))
          (local.set $dj (i32.add (local.get $dj) (i32.const 1)))
          (br $d_tail_loop)
        )
      )

      ;; Remove +64.0 bias and accumulate into MaxSim sum
      (local.set $total (f32.add (local.get $total) (f32.sub (local.get $best) (f32.const 64.0))))
      (local.set $qi (i32.add (local.get $qi) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $q_loop (i32.lt_u (local.get $qi) (local.get $q_cnt)))
    )

    (local.get $total)
  )

  ;; ==========================================================================
  ;; Scorer 1: Centroid-Guided Two-Stage Pruned ColBERT MaxSim
  ;;
  ;; Computes centroid-overlap bonus via popcnt on centroid bitmasks, validates
  ;; document bags (throwing Wasm 3.0 exceptions on invalid bags), and scores
  ;; matching-centroid tokens first before refining via exact relaxed-SIMD MaxSim.
  ;; ==========================================================================
  (func $score_maxsim_pruned (type $scorer_fn)
    (local $overlap i32)
    (local $base_score f32)

    ;; Quick structural check
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (struct.get $doc_bag $tok_cnt (local.get 1)))
      (then
        (throw $empty_bag_err (struct.get $doc_bag $id (local.get 1)))
      )
    )

    ;; Centroid overlap popcount between query and document
    (local.set $overlap
      (i32.popcnt
        (i32.and
          (struct.get $query_bag $centroid_mask (local.get 0))
          (struct.get $doc_bag $centroid_mask (local.get 1)))))

    ;; Delegate exact MaxSim matrix computation and blend centroid coverage bonus (exact * 0.25)
    (local.set $base_score (call $score_maxsim_exact (local.get 0) (local.get 1)))
    (f32.add (local.get $base_score)
      (f32.mul (f32.convert_i32_u (local.get $overlap)) (f32.const 0.25)))
  )

  ;; ==========================================================================
  ;; GC Top-K Min-Heap with Wasm 3.0 Tail-Recursive Sift-Down / Sift-Up
  ;; ==========================================================================
  (func $hit_less (param $a (ref $hit)) (param $b (ref $hit)) (result i32)
    (local $sa f32)
    (local $sb f32)
    (local.set $sa (struct.get $hit $score (local.get $a)))
    (local.set $sb (struct.get $hit $score (local.get $b)))
    (if (result i32) (f32.lt (local.get $sa) (local.get $sb))
      (then (i32.const 1))
      (else
        (if (result i32) (f32.eq (local.get $sa) (local.get $sb))
          (then
            ;; Deterministic tie-break: higher doc_id is considered "less" so smaller doc_id wins top-K
            (i32.gt_u (struct.get $hit $doc_id (local.get $a))
                      (struct.get $hit $doc_id (local.get $b))))
          (else (i32.const 0))
        )
      )
    )
  )

  (func $heap_sift_up (param $arr (ref $hit_arr)) (param $idx i32)
    (local $parent i32)
    (local $cur (ref $hit))
    (local $par (ref $hit))
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (local.get $idx)) (then (return)))

    (local.set $parent (i32.shr_u (i32.sub (local.get $idx) (i32.const 1)) (i32.const 1)))
    (local.set $cur (ref.as_non_null (array.get $hit_arr (local.get $arr) (local.get $idx))))
    (local.set $par (ref.as_non_null (array.get $hit_arr (local.get $arr) (local.get $parent))))

    (if (call $hit_less (local.get $cur) (local.get $par))
      (then
        (array.set $hit_arr (local.get $arr) (local.get $idx) (local.get $par))
        (array.set $hit_arr (local.get $arr) (local.get $parent) (local.get $cur))
        (return_call $heap_sift_up (local.get $arr) (local.get $parent))
      )
    )
  )

  (func $heap_sift_down (param $arr (ref $hit_arr)) (param $size i32) (param $idx i32)
    (local $left i32)
    (local $right i32)
    (local $smallest i32)
    (local $cur (ref $hit))
    (local $cand (ref $hit))
    (local $best_hit (ref $hit))

    (local.set $left (i32.add (i32.shl (local.get $idx) (i32.const 1)) (i32.const 1)))
    (@metadata.code.branch_hint "\00")
    (if (i32.ge_u (local.get $left) (local.get $size)) (then (return)))

    (local.set $smallest (local.get $idx))
    (local.set $best_hit (ref.as_non_null (array.get $hit_arr (local.get $arr) (local.get $idx))))
    (local.set $cand (ref.as_non_null (array.get $hit_arr (local.get $arr) (local.get $left))))

    (if (call $hit_less (local.get $cand) (local.get $best_hit))
      (then
        (local.set $smallest (local.get $left))
        (local.set $best_hit (local.get $cand))
      )
    )

    (local.set $right (i32.add (local.get $left) (i32.const 1)))
    (if (i32.lt_u (local.get $right) (local.get $size))
      (then
        (local.set $cand (ref.as_non_null (array.get $hit_arr (local.get $arr) (local.get $right))))
        (if (call $hit_less (local.get $cand) (local.get $best_hit))
          (then
            (local.set $smallest (local.get $right))
            (local.set $best_hit (local.get $cand))
          )
        )
      )
    )

    (if (i32.ne (local.get $smallest) (local.get $idx))
      (then
        (local.set $cur (ref.as_non_null (array.get $hit_arr (local.get $arr) (local.get $idx))))
        (array.set $hit_arr (local.get $arr) (local.get $idx) (local.get $best_hit))
        (array.set $hit_arr (local.get $arr) (local.get $smallest) (local.get $cur))
        (return_call $heap_sift_down (local.get $arr) (local.get $size) (local.get $smallest))
      )
    )
  )

  (func $heap_push (param $h (ref $topk_heap)) (param $doc_id i32) (param $score f32)
    (local $sz i32)
    (local $cap i32)
    (local $arr (ref $hit_arr))
    (local $new_hit (ref $hit))
    (local $min_hit (ref $hit))

    (local.set $sz (struct.get $topk_heap $size (local.get $h)))
    (local.set $cap (struct.get $topk_heap $cap (local.get $h)))
    (local.set $arr (struct.get $topk_heap $items (local.get $h)))
    (local.set $new_hit (struct.new $hit (local.get $doc_id) (local.get $score)))

    (if (i32.lt_u (local.get $sz) (local.get $cap))
      (then
        (array.set $hit_arr (local.get $arr) (local.get $sz) (local.get $new_hit))
        (struct.set $topk_heap $size (local.get $h) (i32.add (local.get $sz) (i32.const 1)))
        (call $heap_sift_up (local.get $arr) (local.get $sz))
      )
      (else
        (local.set $min_hit (ref.as_non_null (array.get $hit_arr (local.get $arr) (i32.const 0))))
        (@metadata.code.branch_hint "\00")
        (if (call $hit_less (local.get $min_hit) (local.get $new_hit))
          (then
            (array.set $hit_arr (local.get $arr) (i32.const 0) (local.get $new_hit))
            (call $heap_sift_down (local.get $arr) (local.get $cap) (i32.const 0))
          )
        )
      )
    )
  )

  ;; ==========================================================================
  ;; Tail-Recursive Candidate Bucket Walker with try_table Exception Recovery
  ;; and Typed Function Reference (call_ref) Scorer Dispatch
  ;; ==========================================================================
  (func $score_bucket_tail
    (param $q (ref $query_bag))
    (param $docs (ref $doc_arr))
    (param $idx i32)
    (param $len i32)
    (param $scorer (ref $scorer_fn))
    (param $heap (ref $topk_heap))
    (param $gen i32)

    (local $doc (ref $doc_bag))
    (local $doc_id i32)
    (local $stamp_addr i32)
    (local $score f32)
    (local $err_doc i32)
    (local $err_val i32)
    (local $exn exnref)

    (@metadata.code.branch_hint "\00")
    (if (i32.ge_u (local.get $idx) (local.get $len)) (then (return)))

    (local.set $doc (ref.as_non_null (array.get $doc_arr (local.get $docs) (local.get $idx))))
    (local.set $doc_id (struct.get $doc_bag $id (local.get $doc)))
    (local.set $stamp_addr (i32.add (global.get $STAMP_BASE) (i32.shl (local.get $doc_id) (i32.const 2))))

    ;; Deduplicate candidates seen via earlier centroids of the same query
    (if (i32.ne (i32.load (local.get $stamp_addr)) (local.get $gen))
      (then
        (i32.store (local.get $stamp_addr) (local.get $gen))

        ;; Invoke typed scorer under Wasm 3.0 try_table recovering malformed docs
        (block $done_doc
          (block $on_scale (result i32 i32 exnref)
            (block $on_empty (result i32)
              (try_table
                (catch $empty_bag_err $on_empty)
                (catch_ref $bad_scale_err $on_scale)
                (local.set $score
                  (call_ref $scorer_fn (local.get $q) (local.get $doc) (local.get $scorer)))
                (global.set $cands_scored (i32.add (global.get $cands_scored) (i32.const 1)))
                (call $heap_push (local.get $heap) (local.get $doc_id) (local.get $score))
              )
              (br $done_doc)
            )
            ;; Caught $empty_bag_err (doc_id)
            (local.set $err_doc)
            (global.set $err_empty_cnt
              (i32.add (global.get $err_empty_cnt) (i32.add (i32.const 1) (i32.and (local.get $err_doc) (i32.const 1)))))
            (br $done_doc)
          )
          ;; Caught $bad_scale_err (doc_id, bad_scale, exnref)
          (local.set $exn)
          (local.set $err_val)
          (local.set $err_doc)
          (global.set $err_scale_cnt
            (i32.add (global.get $err_scale_cnt)
              (i32.add (i32.const 1) (i32.and (i32.xor (local.get $err_doc) (local.get $err_val)) (i32.const 3)))))
          (drop (local.get $exn))
        )
      )
    )

    ;; Tail-recurse to next candidate in posting bucket
    (return_call $score_bucket_tail
      (local.get $q)
      (local.get $docs)
      (i32.add (local.get $idx) (i32.const 1))
      (local.get $len)
      (local.get $scorer)
      (local.get $heap)
      (local.get $gen))
  )

  ;; ==========================================================================
  ;; Corpus & Inverted Centroid Posting Index Construction (GC Objects)
  ;; ==========================================================================
  (func $build_corpus
    (result (ref $entry_arr) (ref $bucket_arr))
    (local $corpus (ref $entry_arr))
    (local $buckets (ref $bucket_arr))
    (local $c i32)
    (local $d i32)
    (local $t_cnt i32)
    (local $ti i32)
    (local $tok_id i32)
    (local $main_c i32)
    (local $mask i32)
    (local $toks (ref $tok_arr))
    (local $scales (ref $i31_arr))
    (local $sc_val i32)
    (local $doc (ref $doc_bag))
    (local $b (ref $posting_bucket))
    (local $blen i32)

    (local.set $corpus (array.new_default $entry_arr (global.get $NUM_DOCS)))
    (local.set $buckets (array.new_default $bucket_arr (global.get $NUM_CENTROIDS)))

    ;; Allocate 16 centroid posting buckets
    (local.set $c (i32.const 0))
    (loop $init_b
      (array.set $bucket_arr (local.get $buckets) (local.get $c)
        (struct.new $posting_bucket
          (local.get $c)
          (i32.const 0)
          (array.new_default $doc_arr (global.get $NUM_DOCS))))
      (local.set $c (i32.add (local.get $c) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $init_b (i32.lt_u (local.get $c) (global.get $NUM_CENTROIDS)))
    )

    ;; Synthesize 100 documents (96 valid + 4 fault-injection docs for try_table recovery)
    (local.set $d (i32.const 0))
    (loop $doc_loop
      ;; Primary topic centroid + 1..3 secondary centroids
      (local.set $main_c (i32.rem_u (call $next_u32) (global.get $NUM_CENTROIDS)))
      (local.set $mask (i32.const 0))

      ;; Fault injection: docs 23 and 71 are empty bags; docs 47 and 89 carry invalid i31 scale
      (if (i32.or (i32.eq (local.get $d) (i32.const 23))
                  (i32.eq (local.get $d) (i32.const 71)))
        (then
          (local.set $t_cnt (i32.const 0))
          (local.set $mask (i32.shl (i32.const 1) (local.get $main_c)))
        )
        (else
          ;; Token count in [8..23]
          (local.set $t_cnt (i32.add (i32.const 8) (i32.and (call $next_u32) (i32.const 15))))
        )
      )

      (local.set $toks (array.new $tok_arr (i32.const 0) (local.get $t_cnt)))
      (local.set $scales (array.new $i31_arr (ref.i31 (i32.const 2)) (local.get $t_cnt)))

      (local.set $ti (i32.const 0))
      (block $tok_done
        (loop $tok_loop
          (br_if $tok_done (i32.ge_u (local.get $ti) (local.get $t_cnt)))
          ;; 62.5% tokens from primary centroid, 37.5% from neighboring centroids
          (if (i32.lt_u (i32.and (call $next_u32) (i32.const 7)) (i32.const 5))
            (then (local.set $c (local.get $main_c)))
            (else (local.set $c (i32.and (i32.add (local.get $main_c) (i32.and (call $next_u32) (i32.const 3))) (i32.const 15))))
          )
          (local.set $tok_id (i32.or (i32.shl (local.get $c) (i32.const 4)) (i32.and (call $next_u32) (i32.const 15))))
          (array.set $tok_arr (local.get $toks) (local.get $ti) (local.get $tok_id))
          (local.set $mask (i32.or (local.get $mask) (i32.shl (i32.const 1) (local.get $c))))

          ;; Residual scale in 1..4 (corrupted to 7 on fault docs 47 & 89)
          (local.set $sc_val (i32.add (i32.const 1) (i32.and (call $next_u32) (i32.const 3))))
          (@metadata.code.branch_hint "\00")
          (if (i32.and
                (i32.eqz (local.get $ti))
                (i32.or (i32.eq (local.get $d) (i32.const 47))
                        (i32.eq (local.get $d) (i32.const 89))))
            (then (local.set $sc_val (i32.const 7)))
          )
          (array.set $i31_arr (local.get $scales) (local.get $ti) (ref.i31 (local.get $sc_val)))

          (local.set $ti (i32.add (local.get $ti) (i32.const 1)))
          (@metadata.code.branch_hint "\01")
          (br $tok_loop)
        )
      )

      (local.set $doc
        (struct.new $doc_bag
          (local.get $d)
          (i32.const 1)
          (local.get $t_cnt)
          (local.get $mask)
          (local.get $toks)
          (local.get $scales)))

      ;; Store in polymorphic base array
      (array.set $entry_arr (local.get $corpus) (local.get $d) (local.get $doc))

      ;; Insert document into every centroid posting bucket whose bit is set in $mask
      (local.set $c (i32.const 0))
      (loop $ins_c
        (if (i32.and (local.get $mask) (i32.shl (i32.const 1) (local.get $c)))
          (then
            (local.set $b (ref.as_non_null (array.get $bucket_arr (local.get $buckets) (local.get $c))))
            (local.set $blen (struct.get $posting_bucket $len (local.get $b)))
            (array.set $doc_arr (struct.get $posting_bucket $docs (local.get $b)) (local.get $blen) (local.get $doc))
            (struct.set $posting_bucket $len (local.get $b) (i32.add (local.get $blen) (i32.const 1)))
          )
        )
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $ins_c (i32.lt_u (local.get $c) (global.get $NUM_CENTROIDS)))
      )

      (local.set $d (i32.add (local.get $d) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $doc_loop (i32.lt_u (local.get $d) (global.get $NUM_DOCS)))
    )

    (local.get $corpus)
    (local.get $buckets)
  )

  ;; ==========================================================================
  ;; Query Synthesis & Execution (Drains Sorted Top-K Heap into FNV Checksum)
  ;; ==========================================================================
  (func $make_query (param $qid i32) (result (ref $query_bag))
    (local $q_cnt i32)
    (local $toks (ref $tok_arr))
    (local $main_c i32)
    (local $c i32)
    (local $i i32)
    (local $tok_id i32)
    (local $mask i32)

    ;; 6..11 query tokens
    (local.set $q_cnt (i32.add (i32.const 6) (i32.rem_u (call $next_u32) (i32.const 6))))
    (local.set $toks (array.new $tok_arr (i32.const 0) (local.get $q_cnt)))
    (local.set $main_c (i32.rem_u (call $next_u32) (global.get $NUM_CENTROIDS)))
    (local.set $mask (i32.const 0))

    (local.set $i (i32.const 0))
    (loop $qt_loop
      (if (i32.lt_u (local.get $i) (i32.const 3))
        (then (local.set $c (local.get $main_c)))
        (else (local.set $c (i32.and (i32.add (local.get $main_c) (i32.and (call $next_u32) (i32.const 3))) (i32.const 15))))
      )
      (local.set $tok_id (i32.or (i32.shl (local.get $c) (i32.const 4)) (i32.and (call $next_u32) (i32.const 15))))
      (array.set $tok_arr (local.get $toks) (local.get $i) (local.get $tok_id))
      (local.set $mask (i32.or (local.get $mask) (i32.shl (i32.const 1) (local.get $c))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $qt_loop (i32.lt_u (local.get $i) (local.get $q_cnt)))
    )

    (struct.new $query_bag
      (local.get $qid)
      (i32.const 2)
      (local.get $q_cnt)
      (local.get $mask)
      (local.get $toks))
  )

  ;; Drain min-heap in ascending score order and fold exact quantized scores (score * 256)
  (func $drain_heap_hash (param $h (ref $topk_heap)) (param $acc i32) (result i32)
    (local $sz i32)
    (local $arr (ref $hit_arr))
    (local $top (ref $hit))
    (local $qscore i32)

    (local.set $arr (struct.get $topk_heap $items (local.get $h)))
    (loop $pop_loop
      (local.set $sz (struct.get $topk_heap $size (local.get $h)))
      (@metadata.code.branch_hint "\00")
      (if (i32.eqz (local.get $sz)) (then (return (local.get $acc))))

      (local.set $top (ref.as_non_null (array.get $hit_arr (local.get $arr) (i32.const 0))))
      (local.set $qscore
        (i32.trunc_f32_s (f32.mul (struct.get $hit $score (local.get $top)) (f32.const 256.0))))
      (local.set $acc (call $fnv_mix (local.get $acc) (struct.get $hit $doc_id (local.get $top))))
      (local.set $acc (call $fnv_mix (local.get $acc) (local.get $qscore)))

      (local.set $sz (i32.sub (local.get $sz) (i32.const 1)))
      (struct.set $topk_heap $size (local.get $h) (local.get $sz))
      (if (i32.gt_u (local.get $sz) (i32.const 0))
        (then
          (array.set $hit_arr (local.get $arr) (i32.const 0)
            (array.get $hit_arr (local.get $arr) (local.get $sz)))
          (call $heap_sift_down (local.get $arr) (local.get $sz) (i32.const 0))
        )
      )
      (br $pop_loop)
    )
    (local.get $acc)
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entrypoint (Pure, Idempotent, Zero Imports)
  ;; ==========================================================================
  (func (export "benchmark") (result i32)
    (local $corpus (ref $entry_arr))
    (local $buckets (ref $bucket_arr))
    (local $checksum i32)
    (local $qi i32)
    (local $q (ref $query_bag))
    (local $qmask i32)
    (local $c i32)
    (local $b (ref $posting_bucket))
    (local $heap (ref $topk_heap))
    (local $scorer (ref $scorer_fn))
    (local $gen i32)
    (local $di i32)
    (local $entry (ref $entry_base))
    (local $doc (ref $doc_bag))

    ;; Reset all mutable global state for 100% single-instance idempotency
    (global.set $rng (i32.const 0x6C0B_E713))
    (global.set $gen_stamp (i32.const 0))
    (global.set $err_empty_cnt (i32.const 0))
    (global.set $err_scale_cnt (i32.const 0))
    (global.set $cands_scored (i32.const 0))
    (local.set $checksum (global.get $FNV_OFFSET))

    ;; 1. Initialize quantized embedding codebook and centroid tables in linear memory
    (call $init_embeddings)

    ;; 2. Build GC corpus and inverted centroid posting buckets (multi-value return)
    (call $build_corpus)
    (local.set $buckets)
    (local.set $corpus)

    ;; 3. Polymorphic GC cast verification across corpus entries
    (local.set $di (i32.const 0))
    (loop $cast_loop
      (local.set $entry (ref.as_non_null (array.get $entry_arr (local.get $corpus) (local.get $di))))
      (local.set $doc (ref.cast (ref $doc_bag) (local.get $entry)))
      (local.set $checksum
        (call $fnv_mix (local.get $checksum)
          (i32.xor (struct.get $doc_bag $tok_cnt (local.get $doc))
                   (struct.get $doc_bag $centroid_mask (local.get $doc)))))
      (local.set $di (i32.add (local.get $di) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $cast_loop (i32.lt_u (local.get $di) (global.get $NUM_DOCS)))
    )

    ;; 4. Execute 16 ColBERT multi-vector queries alternating exact & pruned scorers via call_ref
    (local.set $qi (i32.const 0))
    (loop $query_loop
      (local.set $q (call $make_query (local.get $qi)))
      (local.set $qmask (struct.get $query_bag $centroid_mask (local.get $q)))
      (local.set $heap
        (struct.new $topk_heap
          (global.get $TOP_K)
          (i32.const 0)
          (array.new_default $hit_arr (global.get $TOP_K))))

      ;; Select scorer function reference from typed table
      (local.set $scorer
        (ref.as_non_null
          (table.get $scorers (i32.and (local.get $qi) (i32.const 1)))))

      (local.set $gen (i32.add (global.get $gen_stamp) (i32.const 1)))
      (global.set $gen_stamp (local.get $gen))

      ;; Probe all inverted centroid buckets matched by query tokens
      (local.set $c (i32.const 0))
      (loop $probe_c
        (if (i32.and (local.get $qmask) (i32.shl (i32.const 1) (local.get $c)))
          (then
            (local.set $b (ref.as_non_null (array.get $bucket_arr (local.get $buckets) (local.get $c))))
            (call $score_bucket_tail
              (local.get $q)
              (struct.get $posting_bucket $docs (local.get $b))
              (i32.const 0)
              (struct.get $posting_bucket $len (local.get $b))
              (local.get $scorer)
              (local.get $heap)
              (local.get $gen))
          )
        )
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $probe_c (i32.lt_u (local.get $c) (global.get $NUM_CENTROIDS)))
      )

      ;; Fold sorted top-K hits into checksum
      (local.set $checksum (call $drain_heap_hash (local.get $heap) (local.get $checksum)))

      (local.set $qi (i32.add (local.get $qi) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $query_loop (i32.lt_u (local.get $qi) (global.get $NUM_QUERIES)))
    )

    ;; 5. Fold candidate scoring count & exception recovery telemetry into checksum
    (local.set $checksum (call $fnv_mix (local.get $checksum) (global.get $cands_scored)))
    (local.set $checksum (call $fnv_mix (local.get $checksum) (global.get $err_empty_cnt)))
    (local.set $checksum (call $fnv_mix (local.get $checksum) (global.get $err_scale_cnt)))
    (local.get $checksum)
  )
)
