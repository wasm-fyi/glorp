(module
  ;; ==========================================================================
  ;; credit-card-fraud-gbdt: Quantized GBDT Payment Fraud Inference Engine
  ;;
  ;; Wasm 3.0 features actively exercised:
  ;;   - branch-hinting : (@metadata.code.branch_hint "\00"/"\01") on hot GBDT
  ;;                      split traversal loops, rare leaf exits, rare missing-
  ;;                      feature guards, and rare fraud-decline escalation
  ;;   - extended-const : Constant arithmetic (i32.add / i32.mul) for slab
  ;;                      layout globals & data segment offsets
  ;;   - relaxed-simd   : i8x16.relaxed_swizzle (MCC/geo/channel risk embeddings),
  ;;                      i32x4.relaxed_dot_i8x16_i7x16_add_s (composite linear
  ;;                      interaction features), i32x4.relaxed_laneselect
  ;;                      (4-transaction vectorized depth-4 tree traversal)
  ;;   - bulk-memory    : memory.fill (idempotent state/forest reset) &
  ;;                      memory.copy (high-risk review ring buffer archiving)
  ;; ==========================================================================

  ;; 16 pages = 1 MiB linear memory
  (memory (export "memory") 16)

  ;; --------------------------------------------------------------------------
  ;; Memory Layout Constants (Wasm 3.0 extended-const expressions)
  ;; --------------------------------------------------------------------------
  (global $MCC_LUT_BASE      i32 (i32.const 0x0000))
  (global $GEO_LUT_BASE      i32 (i32.add (i32.const 0x0000) (i32.const 16)))
  (global $CHAN_LUT_BASE     i32 (i32.add (i32.const 0x0000) (i32.mul (i32.const 2) (i32.const 16))))
  (global $INTER_W_BASE      i32 (i32.add (i32.const 0x0000) (i32.mul (i32.const 4) (i32.const 16))))  ;; 0x0040 (4 x 16B)
  (global $SIGMOID_LUT_BASE  i32 (i32.mul (i32.const 16) (i32.const 16)))                              ;; 0x0100 (65 x i16)

  ;; Online entity velocity tables (reset every benchmark() call)
  ;; 256 cardholders x 32B = 8 KiB at 0x1000; 128 merchants x 32B = 4 KiB at 0x3000
  (global $CARD_STATE_BASE   i32 (i32.mul (i32.const 16) (i32.const 256)))                             ;; 0x1000
  (global $MERCH_STATE_BASE  i32 (i32.add (i32.const 0x1000) (i32.mul (i32.const 256) (i32.const 32)))) ;; 0x3000

  ;; 4-transaction SIMD feature arena:
  ;;   0x4000: 4 x 32 x i16 = 256 B quantized feature vectors (stride 64 B per tx)
  ;;   0x4200: 4 x 16 x i8  = 64 B non-negative [0..127] packed risk vectors for relaxed dot
  ;;   0x4300: 4 x 16 B     = 64 B swizzle index packs (MCC, geo, channel)
  ;;   0x4400: 4 x i32      = 16 B ground-truth fraud labels for batch
  ;;   0x4440: 4 x i32      = 16 B batch log-odds accumulators (Q12)
  ;;   0x4800: 64 x 64 B    = 4 KiB fraud-review ring buffer (archived via memory.copy)
  (global $FEAT_BATCH_BASE   i32 (i32.mul (i32.const 64) (i32.const 256)))                             ;; 0x4000
  (global $PACKED_U7_BASE    i32 (i32.add (i32.const 0x4000) (i32.const 0x0200)))                      ;; 0x4200
  (global $SWIZ_IDX_BASE     i32 (i32.add (i32.const 0x4000) (i32.const 0x0300)))                      ;; 0x4300
  (global $BATCH_LABEL_BASE  i32 (i32.add (i32.const 0x4000) (i32.const 0x0400)))                      ;; 0x4400
  (global $BATCH_SCORE_BASE  i32 (i32.add (i32.const 0x4000) (i32.const 0x0440)))                      ;; 0x4440
  (global $REVIEW_RING_BASE  i32 (i32.add (i32.const 0x4000) (i32.const 0x0800)))                      ;; 0x4800

  ;; Decision & confusion counters + 16-bucket probability histogram at 0x6000
  (global $STATS_BASE        i32 (i32.mul (i32.const 96) (i32.const 256)))                             ;; 0x6000

  ;; Quantized GBDT Ensemble:
  ;;   Tree Directory at 0x08000: 160 trees x 8 B = 1,280 B
  ;;   Flat QuantNode Array at 0x10000: capacity 16,384 nodes x 8 B = 128 KiB
  ;;     Node layout (8 bytes):
  ;;       +0 (u16): ctrl = (is_leaf << 15) | (default_left << 14) | (hot_left << 13) | feat_id[0..31]
  ;;       +2 (i16): threshold_q8 (internal) or leaf_delta_q12 (leaf)
  ;;       +4 (u16): left_child_idx  (node index in flat array)
  ;;       +6 (u16): right_child_idx (node index in flat array)
  (global $TREE_DIR_BASE     i32 (i32.mul (i32.const 128) (i32.const 256)))                            ;; 0x08000
  (global $NODES_BASE        i32 (i32.mul (i32.const 256) (i32.const 256)))                            ;; 0x10000
  (global $NUM_SIMD_TREES    i32 (i32.const 64))                                                       ;; depth-4 dense trees
  (global $NUM_DEEP_TREES    i32 (i32.const 96))                                                       ;; depth-6 asymmetric trees
  (global $TOTAL_TREES       i32 (i32.add (i32.const 64) (i32.const 96)))                              ;; 160 trees
  (global $NUM_BATCHES       i32 (i32.const 1024))                                                     ;; 4,096 card auths

  ;; Runtime mutable globals (reset at start of benchmark())
  (global $rng_state         (mut i64) (i64.const 0))
  (global $node_alloc        (mut i32) (i32.const 0))
  (global $review_cursor     (mut i32) (i32.const 0))

  ;; --------------------------------------------------------------------------
  ;; Static Risk Embedding LUTs (values in [0..127]) & Interaction Weight Vectors
  ;; --------------------------------------------------------------------------
  ;; 0x0000: 16-entry MCC risk embedding (grocery=8 .. crypto/wire/gambling=118)
  (data (i32.const 0x0000)
    "\08\0c\10\14\18\1e\24\2c\36\42\4e\58\62\6b\72\76"
  )
  ;; 0x0010: 16-entry Geo-corridor risk embedding (domestic=6 .. high-risk offshore=120)
  (data (i32.add (i32.const 0x0000) (i32.const 16))
    "\06\0a\0e\14\1c\24\2c\34\40\4c\56\60\68\70\74\78"
  )
  ;; 0x0020: 16-entry Entry-Mode / Channel risk embedding (EMV chip=5 .. keyed CNP no-3DS=115)
  (data (i32.add (i32.const 0x0000) (i32.mul (i32.const 2) (i32.const 16)))
    "\05\08\0c\12\1a\22\2c\36\44\50\5a\62\68\6e\71\73"
  )

  ;; 0x0040: 4 x 16B signed i8 interaction model weights (used in i32x4.relaxed_dot_i8x16_i7x16_add_s)
  (data (i32.add (i32.const 0x0000) (i32.mul (i32.const 4) (i32.const 16)))
    ;; Weight vector 0: Velocity + Amount Burst interaction
    "\18\14\10\0c\08\06\04\f8\12\0e\0a\04\f4\08\0c\10"
    ;; Weight vector 1: Geo-Impossible-Travel + Device Novelty interaction
    "\06\04\1a\18\16\12\0c\f6\04\14\10\08\0a\ec\06\12"
    ;; Weight vector 2: Card-Not-Present + 3DS/CVV/AVS Failure interaction
    "\0c\08\06\04\18\1c\14\e8\10\0c\0a\14\ec\0e\12\08"
    ;; Weight vector 3: Merchant Bust-Out + Night-Time + MCC Risk interaction
    "\10\12\0a\08\06\0c\18\f0\16\14\10\0c\f4\12\18\14"
  )

  ;; 0x0100: 33-entry Q16 Sigmoid Calibration LUT for log-odds z in [-8.0, +8.0] step 0.5
  ;; Each entry is u16 = round(65535 / (1 + exp(-z)))
  (data (i32.mul (i32.const 16) (i32.const 16))
    "\16\00" "\24\00" "\3b\00" "\61\00" "\9f\00" "\05\01" "\a9\01" "\b2\02"
    "\63\04" "\2d\07" "\aa\0b" "\c4\12" "\bc\1d" "\7c\2e" "\80\47" "\a5\69"
    "\ff\7f"
    "\5a\96" "\7f\b8" "\83\d1" "\43\e2" "\3b\ed" "\55\f4" "\d2\f8" "\9c\fb"
    "\4d\fd" "\56\fe" "\fa\fe" "\60\ff" "\9e\ff" "\c4\ff" "\db\ff" "\e9\ff"
  )

  ;; --------------------------------------------------------------------------
  ;; Utility Helpers: Deterministic PRNG & FNV-1a Mixer
  ;; --------------------------------------------------------------------------
  (func $rng_next (result i64)
    (local $x i64)
    (local.set $x (global.get $rng_state))
    (local.set $x (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 12))))
    (local.set $x (i64.xor (local.get $x) (i64.shl (local.get $x) (i64.const 25))))
    (local.set $x (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 27))))
    (global.set $rng_state (local.get $x))
    (i64.mul (local.get $x) (i64.const 2685821657736338717))
  )

  (func $rng_u32 (param $bound i32) (result i32)
    (i32.rem_u (i32.wrap_i64 (call $rng_next)) (local.get $bound))
  )

  (func $fnv_mix (param $h i64) (param $v i64) (result i64)
    (local $x i64)
    (local.set $x (i64.mul (i64.xor (local.get $h) (local.get $v)) (i64.const 0x100000001b3)))
    (i64.xor (local.get $x) (i64.shr_u (local.get $x) (i64.const 31)))
  )

  (func $clamp_i32 (param $x i32) (param $lo i32) (param $hi i32) (result i32)
    (if (i32.lt_s (local.get $x) (local.get $lo)) (then (return (local.get $lo))))
    (if (i32.gt_s (local.get $x) (local.get $hi)) (then (return (local.get $hi))))
    (local.get $x)
  )

  (func $inc_stat (param $slot i32) (param $delta i32)
    (local $addr i32)
    (local.set $addr (i32.add (global.get $STATS_BASE) (i32.shl (local.get $slot) (i32.const 2))))
    (i32.store (local.get $addr) (i32.add (i32.load (local.get $addr)) (local.get $delta)))
  )

  ;; --------------------------------------------------------------------------
  ;; Phase 1: Quantized GBDT Ensemble Synthesis (160 Boosted Trees)
  ;;
  ;; Feature schema (32 quantized Q8/scaled i16 features per authorization):
  ;;   0: log_amount          (0..1024)       16: mcc_risk_emb (relaxed_swizzle)
  ;;   1: amt_to_card_ema     (0..2048)       17: geo_risk_emb (relaxed_swizzle)
  ;;   2: vel_1h_count        (0..1024)       18: chan_risk_emb (relaxed_swizzle)
  ;;   3: vel_1h_spend_ratio  (0..2048)       19: inter_vel_burst (relaxed_dot)
  ;;   4: geo_jump_km         (0..2048)       20: inter_geo_dev   (relaxed_dot)
  ;;   5: impossible_travel   (0..1024)       21: inter_cnp_3ds   (relaxed_dot)
  ;;   6: device_novelty      (0..1024)       22: inter_merch_risk (relaxed_dot)
  ;;   7: cnp_no_3ds_flag     (0..1024)       23: spend_accel_q8
  ;;   8: cvv_avs_mismatch    (0..1024)       24: cross_border_amt
  ;;   9: bin_ip_mismatch     (0..1024)       25: night_high_val
  ;;  10: night_hour_risk     (0..1024)       26: decline_streak_score
  ;;  11: merch_cb_rate       (0..1024)       27: unique_card_burst
  ;;  12: merch_highval_ratio (0..1024)       28: digital_goods_cnp
  ;;  13: card_tenure_inv     (0..1024)       29: auth_latency_anom
  ;;  14: recurring_discount  (0..1024)       30: velocity_geo_cross
  ;;  15: emv_trust_score     (0..1024)       31: composite_tail_idx
  ;; --------------------------------------------------------------------------
  (func $alloc_node (result i32)
    (local $idx i32)
    (local.set $idx (global.get $node_alloc))
    (global.set $node_alloc (i32.add (local.get $idx) (i32.const 1)))
    (local.get $idx)
  )

  (func $write_node
    (param $idx i32) (param $ctrl i32) (param $val i32) (param $left i32) (param $right i32)
    (local $addr i32)
    (local.set $addr (i32.add (global.get $NODES_BASE) (i32.shl (local.get $idx) (i32.const 3))))
    (i32.store16 (local.get $addr) (local.get $ctrl))
    (i32.store16 (i32.add (local.get $addr) (i32.const 2)) (local.get $val))
    (i32.store16 (i32.add (local.get $addr) (i32.const 4)) (local.get $left))
    (i32.store16 (i32.add (local.get $addr) (i32.const 6)) (local.get $right))
  )

  ;; Recursive builder for a single quantized boosted decision tree
  ;; risk_bias accumulates positive log-odds along right (high-risk) branches,
  ;; negative log-odds along left (benign) branches, matching real GBDT splits!
  (func $build_tree_rec
    (param $depth i32) (param $max_depth i32) (param $tree_id i32)
    (param $risk_bias i32) (param $allow_early_leaf i32) (result i32)
    (local $idx i32)
    (local $feat i32)
    (local $thresh i32)
    (local $left_idx i32)
    (local $right_idx i32)
    (local $leaf_q12 i32)
    (local $ctrl i32)
    (local $default_left i32)
    (local $step_gain i32)

    (local.set $idx (call $alloc_node))

    ;; Stop at max_depth OR asymmetric early leaf on benign left branches (for deep sparse trees)
    (if
      (i32.or
        (i32.ge_u (local.get $depth) (local.get $max_depth))
        (i32.and
          (local.get $allow_early_leaf)
          (i32.and
            (i32.ge_u (local.get $depth) (i32.const 3))
            (i32.and
              (i32.lt_s (local.get $risk_bias) (i32.const -60))
              (i32.lt_u (call $rng_u32 (i32.const 10)) (i32.const 6))))))
      (then
        ;; Leaf value in Q12 log-odds (shrinkage eta ~ 0.045 -> leaf in [-280..+420])
        (local.set $leaf_q12
          (call $clamp_i32
            (i32.add (local.get $risk_bias) (i32.sub (call $rng_u32 (i32.const 32)) (i32.const 16)))
            (i32.const -320)
            (i32.const 460)))
        ;; ctrl bit 15 = 1 (is_leaf)
        (call $write_node (local.get $idx) (i32.const 0x8000) (local.get $leaf_q12) (i32.const 0) (i32.const 0))
        (return (local.get $idx))
      )
    )

    ;; Choose informative feature (focus on fraud-bearing features + SIMD interaction features 16..22)
    (local.set $feat (call $rng_u32 (i32.const 32)))
    ;; Feature-appropriate split threshold (benign majority lies below threshold -> hot left path!)
    (if (i32.and (i32.ge_u (local.get $feat) (i32.const 19)) (i32.le_u (local.get $feat) (i32.const 22)))
      (then
        ;; Relaxed-SIMD dot interaction features live in ~[80..1800]
        (local.set $thresh (i32.add (i32.const 520) (call $rng_u32 (i32.const 640))))
      )
      (else
        (if (i32.or (i32.eq (local.get $feat) (i32.const 1)) (i32.or (i32.eq (local.get $feat) (i32.const 3)) (i32.eq (local.get $feat) (i32.const 4))))
          (then
            (local.set $thresh (i32.add (i32.const 620) (call $rng_u32 (i32.const 720))))
          )
          (else
            (if (i32.and (i32.ge_u (local.get $feat) (i32.const 16)) (i32.le_u (local.get $feat) (i32.const 18)))
              (then
                ;; Embedding risk features in [5..120]
                (local.set $thresh (i32.add (i32.const 54) (call $rng_u32 (i32.const 48))))
              )
              (else
                ;; Standard Q8 risk features in [0..1024]
                (local.set $thresh (i32.add (i32.const 380) (call $rng_u32 (i32.const 420))))
              )
            )
          )
        )
      )
    )

    ;; Protective features (14: recurring_discount, 15: emv_trust_score) flip risk polarity
    (local.set $step_gain (i32.div_s (i32.const 120) (i32.add (local.get $depth) (i32.const 1))))
    (if (i32.or (i32.eq (local.get $feat) (i32.const 14)) (i32.eq (local.get $feat) (i32.const 15)))
      (then
        (local.set $left_idx
          (call $build_tree_rec
            (i32.add (local.get $depth) (i32.const 1))
            (local.get $max_depth)
            (local.get $tree_id)
            (i32.add (local.get $risk_bias) (local.get $step_gain))
            (local.get $allow_early_leaf)))
        (local.set $right_idx
          (call $build_tree_rec
            (i32.add (local.get $depth) (i32.const 1))
            (local.get $max_depth)
            (local.get $tree_id)
            (i32.sub (local.get $risk_bias) (local.get $step_gain))
            (local.get $allow_early_leaf)))
        (local.set $default_left (i32.const 0))
      )
      (else
        (local.set $left_idx
          (call $build_tree_rec
            (i32.add (local.get $depth) (i32.const 1))
            (local.get $max_depth)
            (local.get $tree_id)
            (i32.sub (local.get $risk_bias) (i32.shr_s (local.get $step_gain) (i32.const 1)))
            (local.get $allow_early_leaf)))
        (local.set $right_idx
          (call $build_tree_rec
            (i32.add (local.get $depth) (i32.const 1))
            (local.get $max_depth)
            (local.get $tree_id)
            (i32.add (local.get $risk_bias) (local.get $step_gain))
            (local.get $allow_early_leaf)))
        (local.set $default_left (i32.const 1))
      )
    )

    ;; ctrl: bit15=0 (internal), bit14=default_left, bit13=1 (hot_left), bits0..4=feat
    (local.set $ctrl
      (i32.or
        (i32.shl (local.get $default_left) (i32.const 14))
        (i32.or (i32.const 0x2000) (local.get $feat))))
    (call $write_node (local.get $idx) (local.get $ctrl) (local.get $thresh) (local.get $left_idx) (local.get $right_idx))
    (local.get $idx)
  )

  (func $build_gbdt_forest
    (local $t i32)
    (local $root i32)
    (local $dir_addr i32)
    (local $weight i32)

    (global.set $node_alloc (i32.const 0))

    ;; Build 64 dense depth-4 trees (31 nodes each = 1,984 nodes) for 4-lane Relaxed-SIMD traversal
    (local.set $t (i32.const 0))
    (block $d4_done
      (loop $d4_lp
        (br_if $d4_done (i32.ge_u (local.get $t) (global.get $NUM_SIMD_TREES)))
        (local.set $root (call $build_tree_rec (i32.const 0) (i32.const 4) (local.get $t) (i32.const -14) (i32.const 0)))
        ;; Boosting shrinkage decays slightly across rounds
        (local.set $weight (i32.sub (i32.const 280) (i32.shl (local.get $t) (i32.const 1))))
        (local.set $dir_addr (i32.add (global.get $TREE_DIR_BASE) (i32.shl (local.get $t) (i32.const 3))))
        (i32.store (local.get $dir_addr) (local.get $root))
        (i32.store16 (i32.add (local.get $dir_addr) (i32.const 4)) (local.get $weight))
        (i32.store16 (i32.add (local.get $dir_addr) (i32.const 6)) (i32.const 0))
        (local.set $t (i32.add (local.get $t) (i32.const 1)))
        (br $d4_lp)
      )
    )

    ;; Build 96 deep asymmetric depth-6 trees (branch-hinted hot split traversal)
    (block $d6_done
      (loop $d6_lp
        (br_if $d6_done (i32.ge_u (local.get $t) (global.get $TOTAL_TREES)))
        (local.set $root (call $build_tree_rec (i32.const 0) (i32.const 6) (local.get $t) (i32.const -18) (i32.const 1)))
        (local.set $weight (i32.sub (i32.const 260) (local.get $t)))
        (local.set $dir_addr (i32.add (global.get $TREE_DIR_BASE) (i32.shl (local.get $t) (i32.const 3))))
        (i32.store (local.get $dir_addr) (local.get $root))
        (i32.store16 (i32.add (local.get $dir_addr) (i32.const 4)) (local.get $weight))
        (i32.store16 (i32.add (local.get $dir_addr) (i32.const 6)) (i32.const 1))
        (local.set $t (i32.add (local.get $t) (i32.const 1)))
        (br $d6_lp)
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Phase 2: Online Payment Stream Feature Synthesis + Relaxed-SIMD Preprocessing
  ;;          Synthesizes 4 card authorizations simultaneously (lanes 0..3)
  ;; --------------------------------------------------------------------------
  (func $synth_tx_lane (param $lane i32) (param $tx_id i32)
    (local $is_fraud i32)
    (local $card_id i32)
    (local $merch_id i32)
    (local $c_addr i32)
    (local $m_addr i32)
    (local $f_base i32)
    (local $u7_base i32)
    (local $amt i32)
    (local $ema_amt i32)
    (local $vel_cnt i32)
    (local $vel_spend i32)
    (local $geo_zone i32)
    (local $last_geo i32)
    (local $geo_jump i32)
    (local $imp_trav i32)
    (local $dev_nov i32)
    (local $cnp_no3ds i32)
    (local $cvv_mis i32)
    (local $bin_mis i32)
    (local $night i32)
    (local $mcc_idx i32)
    (local $geo_idx i32)
    (local $chan_idx i32)
    (local $merch_cb i32)
    (local $merch_hv i32)
    (local $tenure_inv i32)
    (local $recurr i32)
    (local $emv_trust i32)
    (local $dec_streak i32)
    (local $amt_ratio i32)
    (local $spend_ratio i32)
    (local $k i32)
    (local $v i32)

    ;; ~4.5% realistic card-fraud base rate + occasional fraud-ring bursts
    (local.set $is_fraud
      (i32.or
        (i32.lt_u (call $rng_u32 (i32.const 1000)) (i32.const 45))
        (i32.and
          (i32.eq (i32.and (local.get $tx_id) (i32.const 127)) (i32.const 77))
          (i32.lt_u (call $rng_u32 (i32.const 10)) (i32.const 7)))))
    (i32.store (i32.add (global.get $BATCH_LABEL_BASE) (i32.shl (local.get $lane) (i32.const 2))) (local.get $is_fraud))

    (local.set $card_id (call $rng_u32 (i32.const 256)))
    (local.set $merch_id (call $rng_u32 (i32.const 128)))
    (local.set $c_addr (i32.add (global.get $CARD_STATE_BASE) (i32.shl (local.get $card_id) (i32.const 5))))
    (local.set $m_addr (i32.add (global.get $MERCH_STATE_BASE) (i32.shl (local.get $merch_id) (i32.const 5))))
    (local.set $f_base (i32.add (global.get $FEAT_BATCH_BASE) (i32.shl (local.get $lane) (i32.const 6))))
    (local.set $u7_base (i32.add (global.get $PACKED_U7_BASE) (i32.shl (local.get $lane) (i32.const 4))))

    ;; Read online cardholder & merchant velocity state
    (local.set $ema_amt (i32.load (local.get $c_addr)))
    (if (i32.eqz (local.get $ema_amt)) (then (local.set $ema_amt (i32.const 220))))
    (local.set $vel_cnt (i32.load (i32.add (local.get $c_addr) (i32.const 4))))
    (local.set $vel_spend (i32.load (i32.add (local.get $c_addr) (i32.const 8))))
    (local.set $last_geo (i32.load (i32.add (local.get $c_addr) (i32.const 12))))
    (local.set $dec_streak (i32.load (i32.add (local.get $c_addr) (i32.const 16))))

    (local.set $merch_cb (i32.load (local.get $m_addr)))
    (local.set $merch_hv (i32.load (i32.add (local.get $m_addr) (i32.const 4))))

    (local.get $is_fraud)
    (@metadata.code.branch_hint "\00")
    (if
      (then
        ;; Fraud authorization profile: high spend burst, geo jump, CNP no-3DS, high-risk MCC
        (local.set $amt (i32.add (i32.const 560) (call $rng_u32 (i32.const 460))))
        (local.set $vel_cnt (i32.add (local.get $vel_cnt) (i32.add (i32.const 4) (call $rng_u32 (i32.const 7)))))
        (local.set $geo_zone (i32.add (i32.const 9) (call $rng_u32 (i32.const 7))))
        (local.set $imp_trav (i32.add (i32.const 540) (call $rng_u32 (i32.const 440))))
        (local.set $dev_nov (i32.add (i32.const 580) (call $rng_u32 (i32.const 420))))
        (local.set $cnp_no3ds (i32.add (i32.const 600) (call $rng_u32 (i32.const 400))))
        (local.set $cvv_mis (i32.add (i32.const 450) (call $rng_u32 (i32.const 520))))
        (local.set $bin_mis (i32.add (i32.const 500) (call $rng_u32 (i32.const 480))))
        (local.set $night (i32.add (i32.const 420) (call $rng_u32 (i32.const 520))))
        (local.set $mcc_idx (i32.add (i32.const 9) (call $rng_u32 (i32.const 7))))
        (local.set $geo_idx (i32.add (i32.const 9) (call $rng_u32 (i32.const 7))))
        (local.set $chan_idx (i32.add (i32.const 9) (call $rng_u32 (i32.const 7))))
        (local.set $tenure_inv (i32.add (i32.const 500) (call $rng_u32 (i32.const 480))))
        (local.set $recurr (call $rng_u32 (i32.const 160)))
        (local.set $emv_trust (call $rng_u32 (i32.const 220)))
      )
      (else
        ;; Legitimate authorization profile: low velocity, familiar geo/device, EMV/3DS
        (local.set $amt (i32.add (i32.const 60) (call $rng_u32 (i32.const 380))))
        (local.set $vel_cnt (i32.add (i32.shr_u (local.get $vel_cnt) (i32.const 1)) (i32.const 1)))
        (local.set $geo_zone (call $rng_u32 (i32.const 7)))
        (local.set $imp_trav (call $rng_u32 (i32.const 220)))
        (local.set $dev_nov (call $rng_u32 (i32.const 260)))
        (local.set $cnp_no3ds (call $rng_u32 (i32.const 280)))
        (local.set $cvv_mis (call $rng_u32 (i32.const 180)))
        (local.set $bin_mis (call $rng_u32 (i32.const 200)))
        (local.set $night (call $rng_u32 (i32.const 320)))
        (local.set $mcc_idx (call $rng_u32 (i32.const 9)))
        (local.set $geo_idx (call $rng_u32 (i32.const 8)))
        (local.set $chan_idx (call $rng_u32 (i32.const 8)))
        (local.set $tenure_inv (call $rng_u32 (i32.const 340)))
        (local.set $recurr (i32.add (i32.const 380) (call $rng_u32 (i32.const 560))))
        (local.set $emv_trust (i32.add (i32.const 460) (call $rng_u32 (i32.const 520))))
      )
    )

    ;; Derived online velocity & geo jump features
    (local.set $amt_ratio (call $clamp_i32 (i32.div_u (i32.shl (local.get $amt) (i32.const 8)) (i32.add (local.get $ema_amt) (i32.const 16))) (i32.const 0) (i32.const 2000)))
    (local.set $spend_ratio (call $clamp_i32 (i32.add (i32.shr_u (local.get $vel_spend) (i32.const 2)) (local.get $amt)) (i32.const 0) (i32.const 2000)))
    (local.set $geo_jump (i32.shl (i32.sub (select (local.get $geo_zone) (local.get $last_geo) (i32.ge_u (local.get $geo_zone) (local.get $last_geo))) (select (local.get $last_geo) (local.get $geo_zone) (i32.ge_u (local.get $geo_zone) (local.get $last_geo)))) (i32.const 7)))

    ;; Update online entity velocity tables
    (i32.store (local.get $c_addr) (i32.shr_u (i32.add (i32.mul (local.get $ema_amt) (i32.const 7)) (local.get $amt)) (i32.const 3)))
    (i32.store (i32.add (local.get $c_addr) (i32.const 4)) (call $clamp_i32 (local.get $vel_cnt) (i32.const 0) (i32.const 32)))
    (i32.store (i32.add (local.get $c_addr) (i32.const 8)) (i32.add (i32.shr_u (local.get $vel_spend) (i32.const 1)) (local.get $amt)))
    (i32.store (i32.add (local.get $c_addr) (i32.const 12)) (local.get $geo_zone))
    (i32.store (i32.add (local.get $c_addr) (i32.const 16))
      (select (i32.add (local.get $dec_streak) (i32.const 1)) (i32.const 0) (local.get $is_fraud)))

    (i32.store (local.get $m_addr) (call $clamp_i32 (i32.add (i32.shr_u (local.get $merch_cb) (i32.const 1)) (select (i32.const 320) (i32.const 40) (local.get $is_fraud))) (i32.const 0) (i32.const 1000)))
    (i32.store (i32.add (local.get $m_addr) (i32.const 4)) (call $clamp_i32 (i32.add (i32.shr_u (local.get $merch_hv) (i32.const 1)) (select (i32.const 280) (i32.const 60) (i32.gt_u (local.get $amt) (i32.const 500)))) (i32.const 0) (i32.const 1000)))

    ;; Write base quantized features 0..15 & 23..31 into lane's i16 feature vector
    (i32.store16 (i32.add (local.get $f_base) (i32.const 0))  (local.get $amt))
    (i32.store16 (i32.add (local.get $f_base) (i32.const 2))  (local.get $amt_ratio))
    (i32.store16 (i32.add (local.get $f_base) (i32.const 4))  (i32.shl (local.get $vel_cnt) (i32.const 5)))
    (i32.store16 (i32.add (local.get $f_base) (i32.const 6))  (local.get $spend_ratio))
    (i32.store16 (i32.add (local.get $f_base) (i32.const 8))  (local.get $geo_jump))
    (i32.store16 (i32.add (local.get $f_base) (i32.const 10)) (local.get $imp_trav))
    (i32.store16 (i32.add (local.get $f_base) (i32.const 12)) (local.get $dev_nov))
    (i32.store16 (i32.add (local.get $f_base) (i32.const 14)) (local.get $cnp_no3ds))
    (i32.store16 (i32.add (local.get $f_base) (i32.const 16)) (local.get $cvv_mis))
    (i32.store16 (i32.add (local.get $f_base) (i32.const 18)) (local.get $bin_mis))
    (i32.store16 (i32.add (local.get $f_base) (i32.const 20)) (local.get $night))
    (i32.store16 (i32.add (local.get $f_base) (i32.const 22)) (local.get $merch_cb))
    (i32.store16 (i32.add (local.get $f_base) (i32.const 24)) (local.get $merch_hv))
    (i32.store16 (i32.add (local.get $f_base) (i32.const 26)) (local.get $tenure_inv))
    (i32.store16 (i32.add (local.get $f_base) (i32.const 28)) (local.get $recurr))
    (i32.store16 (i32.add (local.get $f_base) (i32.const 30)) (local.get $emv_trust))

    ;; Rare missing feature sentinel (-32768) in ~1.5% of transactions (tests missing-branch hint)
    (i32.lt_u (call $rng_u32 (i32.const 1000)) (i32.const 15))
    (@metadata.code.branch_hint "\00")
    (if
      (then
        (i32.store16 (i32.add (local.get $f_base) (i32.const 18)) (i32.const -32768))
      )
    )

    ;; Derived tail features 23..31
    (i32.store16 (i32.add (local.get $f_base) (i32.const 46)) (i32.shr_u (i32.add (local.get $amt) (local.get $spend_ratio)) (i32.const 1)))
    (i32.store16 (i32.add (local.get $f_base) (i32.const 48)) (i32.shr_u (i32.add (local.get $geo_jump) (local.get $amt)) (i32.const 1)))
    (i32.store16 (i32.add (local.get $f_base) (i32.const 50)) (i32.shr_u (i32.add (local.get $night) (local.get $amt)) (i32.const 1)))
    (i32.store16 (i32.add (local.get $f_base) (i32.const 52)) (i32.shl (local.get $dec_streak) (i32.const 7)))
    (i32.store16 (i32.add (local.get $f_base) (i32.const 54)) (i32.shr_u (i32.add (local.get $merch_cb) (local.get $merch_hv)) (i32.const 1)))
    (i32.store16 (i32.add (local.get $f_base) (i32.const 56)) (i32.shr_u (i32.add (local.get $cnp_no3ds) (local.get $dev_nov)) (i32.const 1)))
    (i32.store16 (i32.add (local.get $f_base) (i32.const 58)) (i32.shr_u (i32.add (local.get $cvv_mis) (local.get $bin_mis)) (i32.const 1)))
    (i32.store16 (i32.add (local.get $f_base) (i32.const 60)) (i32.shr_u (i32.add (local.get $imp_trav) (local.get $vel_cnt)) (i32.const 1)))
    (i32.store16 (i32.add (local.get $f_base) (i32.const 62)) (i32.shr_u (i32.add (local.get $amt_ratio) (local.get $imp_trav)) (i32.const 1)))

    ;; Pack swizzle indices (strictly masked & 15 -> [0..15]) for batch relaxed_swizzle
    (i32.store8 (i32.add (global.get $SWIZ_IDX_BASE) (local.get $lane)) (i32.and (local.get $mcc_idx) (i32.const 15)))
    (i32.store8 (i32.add (i32.add (global.get $SWIZ_IDX_BASE) (i32.const 16)) (local.get $lane)) (i32.and (local.get $geo_idx) (i32.const 15)))
    (i32.store8 (i32.add (i32.add (global.get $SWIZ_IDX_BASE) (i32.const 32)) (local.get $lane)) (i32.and (local.get $chan_idx) (i32.const 15)))

    ;; Pack 16 non-negative [0..127] quantized risk activations for i32x4.relaxed_dot_i8x16_i7x16_add_s
    (local.set $k (i32.const 0))
    (block $pk_done
      (loop $pk_lp
        (br_if $pk_done (i32.ge_u (local.get $k) (i32.const 16)))
        (local.set $v (i32.load16_s (i32.add (local.get $f_base) (i32.shl (local.get $k) (i32.const 1)))))
        (local.set $v (call $clamp_i32 (i32.shr_s (local.get $v) (i32.const 3)) (i32.const 0) (i32.const 127)))
        (i32.store8 (i32.add (local.get $u7_base) (local.get $k)) (local.get $v))
        (local.set $k (i32.add (local.get $k) (i32.const 1)))
        (br $pk_lp)
      )
    )
  )

  ;; Vectorized Relaxed-SIMD Risk Embeddings & Interaction Feature Extraction for 4 transactions
  (func $extract_relaxed_simd_features
    (local $mcc_emb v128)
    (local $geo_emb v128)
    (local $chan_emb v128)
    (local $w0 v128)
    (local $w1 v128)
    (local $w2 v128)
    (local $w3 v128)
    (local $u7 v128)
    (local $d0 v128)
    (local $d1 v128)
    (local $d2 v128)
    (local $d3 v128)
    (local $lane i32)
    (local $f_base i32)
    (local $sum i32)

    ;; 1. i8x16.relaxed_swizzle over 16-entry MCC, Geo, and Channel risk LUTs (indices strictly 0..15)
    (local.set $mcc_emb
      (i8x16.relaxed_swizzle
        (v128.load (global.get $MCC_LUT_BASE))
        (v128.load (global.get $SWIZ_IDX_BASE))))
    (local.set $geo_emb
      (i8x16.relaxed_swizzle
        (v128.load (global.get $GEO_LUT_BASE))
        (v128.load (i32.add (global.get $SWIZ_IDX_BASE) (i32.const 16)))))
    (local.set $chan_emb
      (i8x16.relaxed_swizzle
        (v128.load (global.get $CHAN_LUT_BASE))
        (v128.load (i32.add (global.get $SWIZ_IDX_BASE) (i32.const 32)))))

    ;; Store embeddings into features 16, 17, 18 for all 4 transactions
    (i32.store16 (i32.add (global.get $FEAT_BATCH_BASE) (i32.const 32))  (i8x16.extract_lane_u 0 (local.get $mcc_emb)))
    (i32.store16 (i32.add (global.get $FEAT_BATCH_BASE) (i32.const 34))  (i8x16.extract_lane_u 0 (local.get $geo_emb)))
    (i32.store16 (i32.add (global.get $FEAT_BATCH_BASE) (i32.const 36))  (i8x16.extract_lane_u 0 (local.get $chan_emb)))

    (i32.store16 (i32.add (global.get $FEAT_BATCH_BASE) (i32.const 96))  (i8x16.extract_lane_u 1 (local.get $mcc_emb)))
    (i32.store16 (i32.add (global.get $FEAT_BATCH_BASE) (i32.const 98))  (i8x16.extract_lane_u 1 (local.get $geo_emb)))
    (i32.store16 (i32.add (global.get $FEAT_BATCH_BASE) (i32.const 100)) (i8x16.extract_lane_u 1 (local.get $chan_emb)))

    (i32.store16 (i32.add (global.get $FEAT_BATCH_BASE) (i32.const 160)) (i8x16.extract_lane_u 2 (local.get $mcc_emb)))
    (i32.store16 (i32.add (global.get $FEAT_BATCH_BASE) (i32.const 162)) (i8x16.extract_lane_u 2 (local.get $geo_emb)))
    (i32.store16 (i32.add (global.get $FEAT_BATCH_BASE) (i32.const 164)) (i8x16.extract_lane_u 2 (local.get $chan_emb)))

    (i32.store16 (i32.add (global.get $FEAT_BATCH_BASE) (i32.const 224)) (i8x16.extract_lane_u 3 (local.get $mcc_emb)))
    (i32.store16 (i32.add (global.get $FEAT_BATCH_BASE) (i32.const 226)) (i8x16.extract_lane_u 3 (local.get $geo_emb)))
    (i32.store16 (i32.add (global.get $FEAT_BATCH_BASE) (i32.const 228)) (i8x16.extract_lane_u 3 (local.get $chan_emb)))

    ;; 2. Compute 4 composite interaction features (19..22) per tx via i32x4.relaxed_dot_i8x16_i7x16_add_s
    (local.set $w0 (v128.load (global.get $INTER_W_BASE)))
    (local.set $w1 (v128.load (i32.add (global.get $INTER_W_BASE) (i32.const 16))))
    (local.set $w2 (v128.load (i32.add (global.get $INTER_W_BASE) (i32.const 32))))
    (local.set $w3 (v128.load (i32.add (global.get $INTER_W_BASE) (i32.const 48))))

    (local.set $lane (i32.const 0))
    (block $dot_done
      (loop $dot_lp
        (br_if $dot_done (i32.ge_u (local.get $lane) (i32.const 4)))
        (local.set $u7 (v128.load (i32.add (global.get $PACKED_U7_BASE) (i32.shl (local.get $lane) (i32.const 4)))))
        (local.set $f_base (i32.add (global.get $FEAT_BATCH_BASE) (i32.shl (local.get $lane) (i32.const 6))))

        ;; Dot 0: velocity-amount burst
        (local.set $d0 (i32x4.relaxed_dot_i8x16_i7x16_add_s (local.get $w0) (local.get $u7) (v128.const i32x4 0 0 0 0)))
        (local.set $sum
          (i32.add
            (i32.add (i32x4.extract_lane 0 (local.get $d0)) (i32x4.extract_lane 1 (local.get $d0)))
            (i32.add (i32x4.extract_lane 2 (local.get $d0)) (i32x4.extract_lane 3 (local.get $d0)))))
        (i32.store16 (i32.add (local.get $f_base) (i32.const 38)) (call $clamp_i32 (i32.shr_s (local.get $sum) (i32.const 3)) (i32.const 0) (i32.const 2048)))

        ;; Dot 1: geo-device anomaly
        (local.set $d1 (i32x4.relaxed_dot_i8x16_i7x16_add_s (local.get $w1) (local.get $u7) (v128.const i32x4 0 0 0 0)))
        (local.set $sum
          (i32.add
            (i32.add (i32x4.extract_lane 0 (local.get $d1)) (i32x4.extract_lane 1 (local.get $d1)))
            (i32.add (i32x4.extract_lane 2 (local.get $d1)) (i32x4.extract_lane 3 (local.get $d1)))))
        (i32.store16 (i32.add (local.get $f_base) (i32.const 40)) (call $clamp_i32 (i32.shr_s (local.get $sum) (i32.const 3)) (i32.const 0) (i32.const 2048)))

        ;; Dot 2: CNP + 3DS/CVV risk
        (local.set $d2 (i32x4.relaxed_dot_i8x16_i7x16_add_s (local.get $w2) (local.get $u7) (v128.const i32x4 0 0 0 0)))
        (local.set $sum
          (i32.add
            (i32.add (i32x4.extract_lane 0 (local.get $d2)) (i32x4.extract_lane 1 (local.get $d2)))
            (i32.add (i32x4.extract_lane 2 (local.get $d2)) (i32x4.extract_lane 3 (local.get $d2)))))
        (i32.store16 (i32.add (local.get $f_base) (i32.const 42)) (call $clamp_i32 (i32.shr_s (local.get $sum) (i32.const 3)) (i32.const 0) (i32.const 2048)))

        ;; Dot 3: merchant collusion + night + MCC
        (local.set $d3 (i32x4.relaxed_dot_i8x16_i7x16_add_s (local.get $w3) (local.get $u7) (v128.const i32x4 0 0 0 0)))
        (local.set $sum
          (i32.add
            (i32.add (i32x4.extract_lane 0 (local.get $d3)) (i32x4.extract_lane 1 (local.get $d3)))
            (i32.add (i32x4.extract_lane 2 (local.get $d3)) (i32x4.extract_lane 3 (local.get $d3)))))
        (i32.store16 (i32.add (local.get $f_base) (i32.const 44)) (call $clamp_i32 (i32.shr_s (local.get $sum) (i32.const 3)) (i32.const 0) (i32.const 2048)))

        (local.set $lane (i32.add (local.get $lane) (i32.const 1)))
        (br $dot_lp)
      )
    )
  )

  ;; --------------------------------------------------------------------------
  ;; Phase 3a: 4-Lane Vectorized Relaxed-SIMD Evaluator for Dense Depth-4 Trees
  ;;           Uses i32x4.relaxed_laneselect for branchless 4-tx tree descent!
  ;; --------------------------------------------------------------------------
  (func $eval_simd_trees_batch (result v128)
    (local $acc v128)
    (local $t i32)
    (local $dir_addr i32)
    (local $root i32)
    (local $weight i32)
    (local $nodes_v v128)
    (local $depth i32)
    (local $n0 i32) (local $n1 i32) (local $n2 i32) (local $n3 i32)
    (local $a0 i32) (local $a1 i32) (local $a2 i32) (local $a3 i32)
    (local $f0 i32) (local $f1 i32) (local $f2 i32) (local $f3 i32)
    (local $v_feat v128)
    (local $v_thresh v128)
    (local $v_left v128)
    (local $v_right v128)
    (local $mask v128)
    (local $v_leaf v128)
    (local $nodes_base i32)
    (local $feat_base i32)

    ;; Base prior log-odds = -0.60 in Q12 (-2458) across all 4 lanes
    (local.set $acc (v128.const i32x4 -2458 -2458 -2458 -2458))
    (local.set $nodes_base (global.get $NODES_BASE))
    (local.set $feat_base (global.get $FEAT_BATCH_BASE))

    (local.set $t (i32.const 0))
    (block $t_done
      (loop $t_lp
        (i32.ge_u (local.get $t) (global.get $NUM_SIMD_TREES))
        (@metadata.code.branch_hint "\00")
        (br_if $t_done)

        (local.set $dir_addr (i32.add (global.get $TREE_DIR_BASE) (i32.shl (local.get $t) (i32.const 3))))
        (local.set $root (i32.load (local.get $dir_addr)))
        (local.set $weight (i32.load16_s (i32.add (local.get $dir_addr) (i32.const 4))))
        (local.set $nodes_v (i32x4.splat (local.get $root)))

        ;; Unrolled-style depth 0..3 descent across 4 transactions in parallel
        (local.set $depth (i32.const 0))
        (block $d_done
          (loop $d_lp
            (i32.ge_u (local.get $depth) (i32.const 4))
            (@metadata.code.branch_hint "\00")
            (br_if $d_done)

            (local.set $n0 (i32x4.extract_lane 0 (local.get $nodes_v)))
            (local.set $n1 (i32x4.extract_lane 1 (local.get $nodes_v)))
            (local.set $n2 (i32x4.extract_lane 2 (local.get $nodes_v)))
            (local.set $n3 (i32x4.extract_lane 3 (local.get $nodes_v)))

            (local.set $a0 (i32.add (local.get $nodes_base) (i32.shl (local.get $n0) (i32.const 3))))
            (local.set $a1 (i32.add (local.get $nodes_base) (i32.shl (local.get $n1) (i32.const 3))))
            (local.set $a2 (i32.add (local.get $nodes_base) (i32.shl (local.get $n2) (i32.const 3))))
            (local.set $a3 (i32.add (local.get $nodes_base) (i32.shl (local.get $n3) (i32.const 3))))

            (local.set $f0 (i32.and (i32.load16_u (local.get $a0)) (i32.const 31)))
            (local.set $f1 (i32.and (i32.load16_u (local.get $a1)) (i32.const 31)))
            (local.set $f2 (i32.and (i32.load16_u (local.get $a2)) (i32.const 31)))
            (local.set $f3 (i32.and (i32.load16_u (local.get $a3)) (i32.const 31)))

            ;; Gather feature values, thresholds, left & right child indices into v128 lanes
            (local.set $v_feat
              (i32x4.replace_lane 3
                (i32x4.replace_lane 2
                  (i32x4.replace_lane 1
                    (i32x4.splat (i32.load16_s (i32.add (local.get $feat_base) (i32.shl (local.get $f0) (i32.const 1)))))
                    (i32.load16_s (i32.add (i32.add (local.get $feat_base) (i32.const 64)) (i32.shl (local.get $f1) (i32.const 1)))))
                  (i32.load16_s (i32.add (i32.add (local.get $feat_base) (i32.const 128)) (i32.shl (local.get $f2) (i32.const 1)))))
                (i32.load16_s (i32.add (i32.add (local.get $feat_base) (i32.const 192)) (i32.shl (local.get $f3) (i32.const 1))))))

            (local.set $v_thresh
              (i32x4.replace_lane 3
                (i32x4.replace_lane 2
                  (i32x4.replace_lane 1
                    (i32x4.splat (i32.load16_s (i32.add (local.get $a0) (i32.const 2))))
                    (i32.load16_s (i32.add (local.get $a1) (i32.const 2))))
                  (i32.load16_s (i32.add (local.get $a2) (i32.const 2))))
                (i32.load16_s (i32.add (local.get $a3) (i32.const 2)))))

            (local.set $v_left
              (i32x4.replace_lane 3
                (i32x4.replace_lane 2
                  (i32x4.replace_lane 1
                    (i32x4.splat (i32.load16_u (i32.add (local.get $a0) (i32.const 4))))
                    (i32.load16_u (i32.add (local.get $a1) (i32.const 4))))
                  (i32.load16_u (i32.add (local.get $a2) (i32.const 4))))
                (i32.load16_u (i32.add (local.get $a3) (i32.const 4)))))

            (local.set $v_right
              (i32x4.replace_lane 3
                (i32x4.replace_lane 2
                  (i32x4.replace_lane 1
                    (i32x4.splat (i32.load16_u (i32.add (local.get $a0) (i32.const 6))))
                    (i32.load16_u (i32.add (local.get $a1) (i32.const 6))))
                  (i32.load16_u (i32.add (local.get $a2) (i32.const 6))))
                (i32.load16_u (i32.add (local.get $a3) (i32.const 6)))))

            ;; Branchless Wasm 3.0 Relaxed-SIMD laneselect (mask is strictly 0 or -1)
            (local.set $mask (i32x4.le_s (local.get $v_feat) (local.get $v_thresh)))
            (local.set $nodes_v (i32x4.relaxed_laneselect (local.get $v_left) (local.get $v_right) (local.get $mask)))

            (local.set $depth (i32.add (local.get $depth) (i32.const 1)))
            (@metadata.code.branch_hint "\01")
            (br $d_lp)
          )
        )

        ;; Gather leaf deltas & accumulate weighted Q12 log-odds
        (local.set $v_leaf
          (i32x4.replace_lane 3
            (i32x4.replace_lane 2
              (i32x4.replace_lane 1
                (i32x4.splat (i32.load16_s (i32.add (i32.add (local.get $nodes_base) (i32.shl (i32x4.extract_lane 0 (local.get $nodes_v)) (i32.const 3))) (i32.const 2))))
                (i32.load16_s (i32.add (i32.add (local.get $nodes_base) (i32.shl (i32x4.extract_lane 1 (local.get $nodes_v)) (i32.const 3))) (i32.const 2))))
              (i32.load16_s (i32.add (i32.add (local.get $nodes_base) (i32.shl (i32x4.extract_lane 2 (local.get $nodes_v)) (i32.const 3))) (i32.const 2))))
            (i32.load16_s (i32.add (i32.add (local.get $nodes_base) (i32.shl (i32x4.extract_lane 3 (local.get $nodes_v)) (i32.const 3))) (i32.const 2)))))

        (local.set $acc
          (i32x4.add
            (local.get $acc)
            (i32x4.shr_s (i32x4.mul (local.get $v_leaf) (i32x4.splat (local.get $weight))) (i32.const 8))))

        (local.set $t (i32.add (local.get $t) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $t_lp)
      )
    )

    (local.get $acc)
  )

  ;; --------------------------------------------------------------------------
  ;; Phase 3b: Branch-Hinted Hot Split Evaluator for Deep Asymmetric Trees (64..159)
  ;; --------------------------------------------------------------------------
  (func $eval_deep_trees_tx (param $lane i32) (param $init_margin i32) (result i32)
    (local $margin i32)
    (local $t i32)
    (local $dir_addr i32)
    (local $node i32)
    (local $weight i32)
    (local $n_addr i32)
    (local $ctrl i32)
    (local $feat i32)
    (local $fval i32)
    (local $thresh i32)
    (local $f_base i32)
    (local $nodes_base i32)

    (local.set $margin (local.get $init_margin))
    (local.set $f_base (i32.add (global.get $FEAT_BATCH_BASE) (i32.shl (local.get $lane) (i32.const 6))))
    (local.set $nodes_base (global.get $NODES_BASE))
    (local.set $t (global.get $NUM_SIMD_TREES))

    (block $tree_done
      (loop $tree_lp
        (i32.ge_u (local.get $t) (global.get $TOTAL_TREES))
        (@metadata.code.branch_hint "\00")
        (br_if $tree_done)

        (local.set $dir_addr (i32.add (global.get $TREE_DIR_BASE) (i32.shl (local.get $t) (i32.const 3))))
        (local.set $node (i32.load (local.get $dir_addr)))
        (local.set $weight (i32.load16_s (i32.add (local.get $dir_addr) (i32.const 4))))

        ;; Hot tree-descent loop with Wasm 3.0 branch hints on leaf exit, missing guard, and split bias
        (block $leaf_hit
          (loop $descend
            (local.set $n_addr (i32.add (local.get $nodes_base) (i32.shl (local.get $node) (i32.const 3))))
            (local.set $ctrl (i32.load16_u (local.get $n_addr)))

            ;; Cold leaf check: ~83% of visited nodes are internal splits
            (i32.and (local.get $ctrl) (i32.const 0x8000))
            (@metadata.code.branch_hint "\00")
            (if
              (then
                (local.set $margin
                  (i32.add
                    (local.get $margin)
                    (i32.shr_s
                      (i32.mul (i32.load16_s (i32.add (local.get $n_addr) (i32.const 2))) (local.get $weight))
                      (i32.const 8))))
                (br $leaf_hit)
              )
            )

            (local.set $feat (i32.and (local.get $ctrl) (i32.const 31)))
            (local.set $fval (i32.load16_s (i32.add (local.get $f_base) (i32.shl (local.get $feat) (i32.const 1)))))

            ;; Cold missing-value sentinel guard (-32768 occurs in <1.5% of lookups)
            (i32.eq (local.get $fval) (i32.const -32768))
            (@metadata.code.branch_hint "\00")
            (if
              (then
                (local.set $node
                  (select
                    (i32.load16_u (i32.add (local.get $n_addr) (i32.const 4)))
                    (i32.load16_u (i32.add (local.get $n_addr) (i32.const 6)))
                    (i32.and (local.get $ctrl) (i32.const 0x4000))))
                (br $descend)
              )
            )

            ;; Hot split comparison: benign traffic predominantly takes left child (fval <= threshold)
            (local.set $thresh (i32.load16_s (i32.add (local.get $n_addr) (i32.const 2))))
            (i32.le_s (local.get $fval) (local.get $thresh))
            (@metadata.code.branch_hint "\01")
            (if
              (then
                (local.set $node (i32.load16_u (i32.add (local.get $n_addr) (i32.const 4))))
              )
              (else
                (local.set $node (i32.load16_u (i32.add (local.get $n_addr) (i32.const 6))))
              )
            )
            (@metadata.code.branch_hint "\01")
            (br $descend)
          )
        )

        (local.set $t (i32.add (local.get $t) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $tree_lp)
      )
    )

    (local.get $margin)
  )

  ;; --------------------------------------------------------------------------
  ;; Phase 4: Q12 Log-Odds -> Q16 Calibrated Probability via Linear-Interpolated LUT
  ;; --------------------------------------------------------------------------
  (func $sigmoid_q16 (param $margin_q12 i32) (result i32)
    (local $clamped i32)
    (local $shifted i32)
    (local $idx i32)
    (local $frac i32)
    (local $y0 i32)
    (local $y1 i32)

    ;; Clamp Q12 log-odds to [-8.0, +8.0] = [-32768, +32768]
    (local.set $clamped (call $clamp_i32 (local.get $margin_q12) (i32.const -32768) (i32.const 32767)))
    ;; Shift to [0, 65535]; 32 intervals of width 2048 (0.5 in Q12)
    (local.set $shifted (i32.add (local.get $clamped) (i32.const 32768)))
    (local.set $idx (i32.shr_u (local.get $shifted) (i32.const 11)))
    (local.set $frac (i32.and (local.get $shifted) (i32.const 2047)))

    (local.set $y0 (i32.load16_u (i32.add (global.get $SIGMOID_LUT_BASE) (i32.shl (local.get $idx) (i32.const 1)))))
    (local.set $y1 (i32.load16_u (i32.add (global.get $SIGMOID_LUT_BASE) (i32.shl (i32.add (local.get $idx) (i32.const 1)) (i32.const 1)))))
    (i32.add (local.get $y0) (i32.shr_s (i32.mul (i32.sub (local.get $y1) (local.get $y0)) (local.get $frac)) (i32.const 11)))
  )

  ;; --------------------------------------------------------------------------
  ;; Phase 5: Authorization Decision, Fraud-Ring Archiving & Confusion Accounting
  ;; --------------------------------------------------------------------------
  (func $classify_and_record (param $lane i32) (param $margin i32) (param $acc i64) (result i64)
    (local $prob i32)
    (local $label i32)
    (local $decision i32)
    (local $bucket i32)
    (local $slot i32)

    (local.set $prob (call $sigmoid_q16 (local.get $margin)))
    (local.set $label (i32.load (i32.add (global.get $BATCH_LABEL_BASE) (i32.shl (local.get $lane) (i32.const 2)))))

    ;; 16-bucket probability histogram at STATS_BASE + 32..95 (slots 8..23)
    (local.set $bucket (i32.shr_u (local.get $prob) (i32.const 12)))
    (call $inc_stat (i32.add (i32.const 8) (local.get $bucket)) (i32.const 1))

    ;; Tiered decision thresholds (APPROVE < 0.35, STEP_UP < 0.60, REVIEW < 0.80, DECLINE >= 0.80)
    ;; Cold branch: >90% of card authorizations are approved cleanly
    (i32.ge_u (local.get $prob) (i32.const 22937)) ;; >= 0.35
    (@metadata.code.branch_hint "\00")
    (if
      (then
        (if (i32.ge_u (local.get $prob) (i32.const 52428)) ;; >= 0.80 HARD_DECLINE
          (then
            (local.set $decision (i32.const 3))
            ;; Archive high-risk 64-byte feature frame into review ring buffer via bulk-memory memory.copy
            (local.set $slot (i32.and (global.get $review_cursor) (i32.const 63)))
            (memory.copy
              (i32.add (global.get $REVIEW_RING_BASE) (i32.shl (local.get $slot) (i32.const 6)))
              (i32.add (global.get $FEAT_BATCH_BASE) (i32.shl (local.get $lane) (i32.const 6)))
              (i32.const 64))
            (global.set $review_cursor (i32.add (global.get $review_cursor) (i32.const 1)))
          )
          (else
            (if (i32.ge_u (local.get $prob) (i32.const 39321)) ;; >= 0.60 REVIEW_QUEUE
              (then (local.set $decision (i32.const 2)))
              (else (local.set $decision (i32.const 1)))      ;; STEP_UP_3DS
            )
          )
        )
      )
      (else
        (local.set $decision (i32.const 0)) ;; APPROVE
      )
    )

    ;; Decision counter slots 0..3
    (call $inc_stat (local.get $decision) (i32.const 1))

    ;; Confusion matrix (slots 4=TP, 5=FP, 6=TN, 7=FN) at fraud-flag threshold (decision >= 2)
    (if (i32.ge_u (local.get $decision) (i32.const 2))
      (then
        (if (local.get $label)
          (then (call $inc_stat (i32.const 4) (i32.const 1))) ;; TP
          (else (call $inc_stat (i32.const 5) (i32.const 1))) ;; FP
        )
      )
      (else
        (if (local.get $label)
          (then (call $inc_stat (i32.const 7) (i32.const 1))) ;; FN
          (else (call $inc_stat (i32.const 6) (i32.const 1))) ;; TN
        )
      )
    )

    (call $fnv_mix
      (local.get $acc)
      (i64.extend_i32_u
        (i32.or (i32.shl (local.get $prob) (i32.const 4)) (i32.or (i32.shl (local.get $decision) (i32.const 1)) (local.get $label)))))
  )

  ;; --------------------------------------------------------------------------
  ;; Exported Benchmark Entrypoint (100% Pure & Idempotent)
  ;; --------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $b i32)
    (local $tx_base i32)
    (local $simd_margins v128)
    (local $m0 i32) (local $m1 i32) (local $m2 i32) (local $m3 i32)
    (local $acc i64)
    (local $i i32)

    ;; Reset deterministic state & online velocity tables via bulk-memory
    (global.set $rng_state (i64.const 0x4742445446524155)) ;; "GBDTFRAU"
    (global.set $review_cursor (i32.const 0))
    (memory.fill (global.get $CARD_STATE_BASE) (i32.const 0) (i32.const 0x3000))
    (memory.fill (global.get $STATS_BASE) (i32.const 0) (i32.const 256))
    (memory.fill (global.get $REVIEW_RING_BASE) (i32.const 0) (i32.const 4096))

    ;; 1. Build flat 160-tree quantized GBDT forest (~9,500 flat nodes)
    (call $build_gbdt_forest)

    (local.set $acc (i64.const 0xcbf29ce484222325))
    (local.set $acc (call $fnv_mix (local.get $acc) (i64.extend_i32_u (global.get $node_alloc))))

    ;; 2. Score 4,096 card authorization transactions in 1,024 4-lane batches
    (local.set $b (i32.const 0))
    (block $batch_done
      (loop $batch_lp
        (i32.ge_u (local.get $b) (global.get $NUM_BATCHES))
        (@metadata.code.branch_hint "\00")
        (br_if $batch_done)

        (local.set $tx_base (i32.shl (local.get $b) (i32.const 2)))
        (call $synth_tx_lane (i32.const 0) (local.get $tx_base))
        (call $synth_tx_lane (i32.const 1) (i32.add (local.get $tx_base) (i32.const 1)))
        (call $synth_tx_lane (i32.const 2) (i32.add (local.get $tx_base) (i32.const 2)))
        (call $synth_tx_lane (i32.const 3) (i32.add (local.get $tx_base) (i32.const 3)))

        ;; Relaxed-SIMD risk embedding lookup & 4x16 composite interaction dot products
        (call $extract_relaxed_simd_features)

        ;; 4-lane vectorized depth-4 ensemble (64 trees via i32x4.relaxed_laneselect)
        (local.set $simd_margins (call $eval_simd_trees_batch))

        ;; Deep asymmetric depth-6 ensemble (96 trees via branch-hinted hot split traversal)
        (local.set $m0 (call $eval_deep_trees_tx (i32.const 0) (i32x4.extract_lane 0 (local.get $simd_margins))))
        (local.set $m1 (call $eval_deep_trees_tx (i32.const 1) (i32x4.extract_lane 1 (local.get $simd_margins))))
        (local.set $m2 (call $eval_deep_trees_tx (i32.const 2) (i32x4.extract_lane 2 (local.get $simd_margins))))
        (local.set $m3 (call $eval_deep_trees_tx (i32.const 3) (i32x4.extract_lane 3 (local.get $simd_margins))))

        ;; Calibrate probability, classify, archive high-risk frames, update confusion stats
        (local.set $acc (call $classify_and_record (i32.const 0) (local.get $m0) (local.get $acc)))
        (local.set $acc (call $classify_and_record (i32.const 1) (local.get $m1) (local.get $acc)))
        (local.set $acc (call $classify_and_record (i32.const 2) (local.get $m2) (local.get $acc)))
        (local.set $acc (call $classify_and_record (i32.const 3) (local.get $m3) (local.get $acc)))

        (local.set $b (i32.add (local.get $b) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br $batch_lp)
      )
    )

    ;; Sanity assertions: model must separate legitimate approvals from true fraud catches
    ;; Slot 0 = APPROVE, Slot 4 = TP, Slot 6 = TN
    (if
      (i32.or
        (i32.lt_u (i32.load (global.get $STATS_BASE)) (i32.const 3000))
        (i32.or
          (i32.lt_u (i32.load (i32.add (global.get $STATS_BASE) (i32.const 16))) (i32.const 80))
          (i32.lt_u (i32.load (i32.add (global.get $STATS_BASE) (i32.const 24))) (i32.const 3000))))
      (then (unreachable))
    )

    ;; Fold all 24 stats/histogram counters + archived review ring buffer into final checksum
    (local.set $i (i32.const 0))
    (block $st_done
      (loop $st_lp
        (br_if $st_done (i32.ge_u (local.get $i) (i32.const 24)))
        (local.set $acc
          (call $fnv_mix
            (local.get $acc)
            (i64.extend_i32_u (i32.load (i32.add (global.get $STATS_BASE) (i32.shl (local.get $i) (i32.const 2)))))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $st_lp)
      )
    )

    (local.set $i (i32.const 0))
    (block $rv_done
      (loop $rv_lp
        (br_if $rv_done (i32.ge_u (local.get $i) (i32.const 256)))
        (local.set $acc
          (call $fnv_mix
            (local.get $acc)
            (i64.load (i32.add (global.get $REVIEW_RING_BASE) (i32.shl (local.get $i) (i32.const 3))))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $rv_lp)
      )
    )

    (local.get $acc)
  )
)
