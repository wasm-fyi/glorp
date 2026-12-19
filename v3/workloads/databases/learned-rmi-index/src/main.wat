(module
  ;; ==========================================================================
  ;; Kraska 2-Stage Recursive Model Index (RMI) + Bounded Exponential Search
  ;; Handcrafted Wasm 3.0 (GC, typed funcrefs, tail-call, exceptions/try_table,
  ;; relaxed-simd, branch-hinting, extended-const).
  ;; ==========================================================================

  (rec
    ;; Open base linear CDF model: pos ≈ slope * (key - base_key) + intercept
    (type $linear_model (sub (struct
      (field $slope (mut f64))
      (field $intercept (mut f64))
      (field $min_pos (mut i32))
      (field $max_pos (mut i32))
      (field $max_err (mut i32))
    )))

    ;; Stage-2 leaf linear model extending $linear_model with OLS accumulators
    (type $leaf_model (sub final $linear_model (struct
      (field $slope (mut f64))
      (field $intercept (mut f64))
      (field $min_pos (mut i32))
      (field $max_pos (mut i32))
      (field $max_err (mut i32))
      (field $count (mut i32))
      (field $sum_x (mut f64))
      (field $sum_y (mut f64))
      (field $sum_xx (mut f64))
      (field $sum_xy (mut f64))
    )))

    ;; Stage-2 array of leaf models
    (type $leaf_arr (array (mut (ref null $leaf_model))))

    ;; Full 2-stage RMI index descriptor
    (type $rmi_index (struct
      (field $root (ref $linear_model))
      (field $leaves (ref $leaf_arr))
      (field $num_keys i32)
      (field $num_leaves i32)
      (field $base_key (mut i64))
      (field $max_key (mut i64))
    ))

    ;; Query batch statistics & rolling checksum
    (type $query_stats (struct
      (field $hits (mut i32))
      (field $misses (mut i32))
      (field $range_hits (mut i32))
      (field $checksum (mut i64))
    ))

    ;; Typed function references
    (type $predict_fn (func (param (ref $linear_model) f64) (result f64)))
    (type $bsearch_fn (func (param i64 i32 i32) (result i32)))
    (type $exp_fn (func (param i64 i32 i32 i32) (result i32)))
  )

  ;; Wasm 3.0 exception tag for lookup miss (key, predicted_pos)
  (tag $key_not_found (param i64 i32))

  ;; Linear memory: 2 pages (128 KiB)
  ;;   [0 .. 65536)     : 8192 sorted i64 keys
  ;;   [65536 .. 131072): 8192 corresponding i64 payload values
  (memory $mem 2)

  ;; Extended Constant Expressions (Wasm 3.0)
  (global $NUM_KEYS i32
    (i32.mul (i32.const 64) (i32.const 128)))   ;; 8192
  (global $NUM_LEAVES i32
    (i32.mul (i32.const 8) (i32.const 16)))     ;; 128
  (global $VALS_BASE i32
    (i32.mul (i32.const 8192) (i32.const 8)))   ;; 65536
  (global $FNV_OFFSET i64
    (i64.add (i64.mul (i64.const 7347990519673328018) (i64.const 2)) (i64.const 1)))
  (global $FNV_PRIME i64
    (i64.add (i64.mul (i64.const 1099511628000) (i64.const 1)) (i64.const 211)))

  ;; Typed function reference tables
  (table $predict_tbl 1 (ref null $predict_fn))
  (elem (table $predict_tbl) (i32.const 0) (ref null $predict_fn)
    (ref.func $eval_linear_model)
  )

  (table $bsearch_tbl 1 (ref null $bsearch_fn))
  (elem (table $bsearch_tbl) (i32.const 0) (ref null $bsearch_fn)
    (ref.func $bsearch_tail)
  )

  ;; Declarative segment for ref.func references
  (elem declare func $eval_linear_model $bsearch_tail $exp_search_right $exp_search_left)

  ;; ==========================================================================
  ;; Helper: Memory load/store for key[idx] and val[idx]
  ;; ==========================================================================
  (func $get_key (param $idx i32) (result i64)
    (i64.load (i32.shl (local.get $idx) (i32.const 3)))
  )

  (func $set_key (param $idx i32) (param $k i64)
    (i64.store (i32.shl (local.get $idx) (i32.const 3)) (local.get $k))
  )

  (func $get_val (param $idx i32) (result i64)
    (i64.load (i32.add (global.get $VALS_BASE) (i32.shl (local.get $idx) (i32.const 3))))
  )

  (func $set_val (param $idx i32) (param $v i64)
    (i64.store (i32.add (global.get $VALS_BASE) (i32.shl (local.get $idx) (i32.const 3))) (local.get $v))
  )

  ;; ==========================================================================
  ;; Deterministic SplitMix64 PRNG & FNV-1a Mixer
  ;; ==========================================================================
  (func $splitmix64 (param $x i64) (result i64)
    (local $z i64)
    (local.set $z (i64.add (local.get $x) (i64.const -7046029254386353131))) ;; 0x9e3779b97f4a7c15
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30)))
                           (i64.const -4658895280553007687)))               ;; 0xbf58476d1ce4e5b9
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27)))
                           (i64.const -7723592293110705685)))               ;; 0x94d049bb133111eb
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31)))
  )

  (func $fnv_mix (param $h i64) (param $v i64) (result i64)
    (i64.mul (i64.xor (local.get $h) (local.get $v)) (global.get $FNV_PRIME))
  )

  ;; ==========================================================================
  ;; Dataset Generation: 8192 sorted non-uniform clustered keys + payloads
  ;; Piecewise density regimes (dense bursts, quadratic ramps, sparse gaps)
  ;; so a 2-stage piecewise linear RMI dramatically outperforms a 1-stage model.
  ;; ==========================================================================
  (func $generate_dataset
    (local $i i32)
    (local $n i32)
    (local $rng i64)
    (local $key i64)
    (local $cluster i32)
    (local $regime i32)
    (local $gap i64)
    (local $val i64)

    (local.set $n (global.get $NUM_KEYS))
    (local.set $rng (i64.const 0x243f6a8885a308d3))
    (local.set $key (i64.const 100000))
    (local.set $i (i32.const 0))

    (loop $gen
      (local.set $rng (call $splitmix64 (local.get $rng)))
      (local.set $cluster (i32.shr_u (local.get $i) (i32.const 7))) ;; 64 clusters of 128 keys
      (local.set $regime (i32.and (local.get $cluster) (i32.const 3)))

      ;; Piecewise density regime
      (if (i32.eqz (local.get $regime))
        (then
          ;; Dense cluster: gap in [1..6]
          (local.set $gap (i64.add (i64.const 1) (i64.rem_u (local.get $rng) (i64.const 6))))
        )
        (else
          (if (i32.eq (local.get $regime) (i32.const 1))
            (then
              ;; Medium-linear ramp: gap in [10..60]
              (local.set $gap (i64.add (i64.const 10) (i64.rem_u (local.get $rng) (i64.const 51))))
            )
            (else
              (if (i32.eq (local.get $regime) (i32.const 2))
                (then
                  ;; Sparse cluster: gap in [120..520]
                  (local.set $gap (i64.add (i64.const 120) (i64.rem_u (local.get $rng) (i64.const 401))))
                )
                (else
                  ;; Skewed burst: mostly small gaps with occasional jumps
                  (if (i64.eqz (i64.and (local.get $rng) (i64.const 15)))
                    (then
                      (local.set $gap (i64.add (i64.const 600) (i64.rem_u (local.get $rng) (i64.const 300))))
                    )
                    (else
                      (local.set $gap (i64.add (i64.const 2) (i64.rem_u (local.get $rng) (i64.const 9))))
                    )
                  )
                )
              )
            )
          )
        )
      )

      (local.set $key (i64.add (local.get $key) (local.get $gap)))
      (local.set $val (i64.xor
        (i64.mul (local.get $key) (i64.const 6364136223846793005))
        (i64.extend_i32_u (local.get $i))
      ))
      (call $set_key (local.get $i) (local.get $key))
      (call $set_val (local.get $i) (local.get $val))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $gen (i32.lt_u (local.get $i) (local.get $n)))
    )
  )

  ;; ==========================================================================
  ;; Linear Model Evaluation (invoked via typed call_ref)
  ;; ==========================================================================
  (func $eval_linear_model (type $predict_fn)
    (param $m (ref $linear_model)) (param $x f64) (result f64)
    (f64.add
      (f64.mul (struct.get $linear_model $slope (local.get $m)) (local.get $x))
      (struct.get $linear_model $intercept (local.get $m))
    )
  )

  ;; ==========================================================================
  ;; Relaxed-SIMD Branchless Clamp: clamps 4 i32 lanes into [lo, hi] using
  ;; canonical masks with i32x4.relaxed_laneselect (100% deterministic!)
  ;; ==========================================================================
  (func $clamp_i32_relaxed (param $v i32) (param $lo i32) (param $hi i32) (result i32)
    (local $vv v128)
    (local $vlo v128)
    (local $vhi v128)
    (local $m_lo v128)
    (local $m_hi v128)

    (local.set $vv (i32x4.splat (local.get $v)))
    (local.set $vlo (i32x4.splat (local.get $lo)))
    (local.set $vhi (i32x4.splat (local.get $hi)))

    ;; If vv < vlo pick vlo, else vv
    (local.set $m_lo (i32x4.lt_s (local.get $vv) (local.get $vlo)))
    (local.set $vv (i32x4.relaxed_laneselect (local.get $vlo) (local.get $vv) (local.get $m_lo)))

    ;; If vv > vhi pick vhi, else vv
    (local.set $m_hi (i32x4.gt_s (local.get $vv) (local.get $vhi)))
    (local.set $vv (i32x4.relaxed_laneselect (local.get $vhi) (local.get $vv) (local.get $m_hi)))

    (i32x4.extract_lane 0 (local.get $vv))
  )

  ;; ==========================================================================
  ;; Relaxed-SIMD Dual-Key CDF Predictor:
  ;; Evaluates Stage-1 root + Stage-2 leaf models for 2 keys in parallel using
  ;; f64x2.relaxed_madd and clamps both positions with i32x4.relaxed_laneselect.
  ;; Returns (pos0, pos1) via multi-value!
  ;; ==========================================================================
  (func $rmi_predict_pair
    (param $rmi (ref $rmi_index)) (param $k0 i64) (param $k1 i64)
    (result i32 i32)
    (local $base i64)
    (local $x0 f64)
    (local $x1 f64)
    (local $root (ref $linear_model))
    (local $vx v128)
    (local $vslope v128)
    (local $vint v128)
    (local $vpred v128)
    (local $b0 i32)
    (local $b1 i32)
    (local $max_leaf i32)
    (local $leaves (ref $leaf_arr))
    (local $l0 (ref $leaf_model))
    (local $l1 (ref $leaf_model))
    (local $p0 i32)
    (local $p1 i32)
    (local $vp v128)
    (local $vlo v128)
    (local $vhi v128)

    (local.set $base (struct.get $rmi_index $base_key (local.get $rmi)))
    (local.set $x0 (f64.convert_i64_s (i64.sub (local.get $k0) (local.get $base))))
    (local.set $x1 (f64.convert_i64_s (i64.sub (local.get $k1) (local.get $base))))

    ;; Stage 1: Vectorized root model evaluation with f64x2.relaxed_madd
    (local.set $root (struct.get $rmi_index $root (local.get $rmi)))
    (local.set $vx (f64x2.replace_lane 1 (f64x2.splat (local.get $x0)) (local.get $x1)))
    (local.set $vslope (f64x2.splat (struct.get $linear_model $slope (local.get $root))))
    (local.set $vint (f64x2.splat (struct.get $linear_model $intercept (local.get $root))))
    (local.set $vpred (f64x2.relaxed_madd (local.get $vx) (local.get $vslope) (local.get $vint)))

    (local.set $max_leaf (i32.sub (struct.get $rmi_index $num_leaves (local.get $rmi)) (i32.const 1)))
    (local.set $b0 (call $clamp_i32_relaxed
      (i32.trunc_sat_f64_s (f64x2.extract_lane 0 (local.get $vpred)))
      (i32.const 0)
      (local.get $max_leaf)))
    (local.set $b1 (call $clamp_i32_relaxed
      (i32.trunc_sat_f64_s (f64x2.extract_lane 1 (local.get $vpred)))
      (i32.const 0)
      (local.get $max_leaf)))

    ;; Stage 2: Fetch leaf models from WasmGC array & predict both positions via f64x2.relaxed_madd
    (local.set $leaves (struct.get $rmi_index $leaves (local.get $rmi)))
    (local.set $l0 (ref.as_non_null (array.get $leaf_arr (local.get $leaves) (local.get $b0))))
    (local.set $l1 (ref.as_non_null (array.get $leaf_arr (local.get $leaves) (local.get $b1))))

    (local.set $vslope (f64x2.replace_lane 1
      (f64x2.splat (struct.get $leaf_model $slope (local.get $l0)))
      (struct.get $leaf_model $slope (local.get $l1))))
    (local.set $vint (f64x2.replace_lane 1
      (f64x2.splat (struct.get $leaf_model $intercept (local.get $l0)))
      (struct.get $leaf_model $intercept (local.get $l1))))
    (local.set $vpred (f64x2.relaxed_madd (local.get $vx) (local.get $vslope) (local.get $vint)))

    ;; Clamp both predicted positions into [0, num_keys - 1] in one 4-lane relaxed_laneselect
    (local.set $p0 (i32.trunc_sat_f64_s (f64x2.extract_lane 0 (local.get $vpred))))
    (local.set $p1 (i32.trunc_sat_f64_s (f64x2.extract_lane 1 (local.get $vpred))))
    (local.set $vp (i32x4.replace_lane 1 (i32x4.splat (local.get $p0)) (local.get $p1)))
    (local.set $vlo (i32x4.splat (i32.const 0)))
    (local.set $vhi (i32x4.splat (i32.sub (struct.get $rmi_index $num_keys (local.get $rmi)) (i32.const 1))))

    (local.set $vp (i32x4.relaxed_laneselect (local.get $vlo) (local.get $vp)
      (i32x4.lt_s (local.get $vp) (local.get $vlo))))
    (local.set $vp (i32x4.relaxed_laneselect (local.get $vhi) (local.get $vp)
      (i32x4.gt_s (local.get $vp) (local.get $vhi))))

    (i32x4.extract_lane 0 (local.get $vp))
    (i32x4.extract_lane 1 (local.get $vp))
  )

  ;; Single-key RMI prediction using typed call_ref on Stage 1 & Stage 2 models
  (func $rmi_predict_one (param $rmi (ref $rmi_index)) (param $key i64) (result i32)
    (local $x f64)
    (local $pred_fn (ref $predict_fn))
    (local $b i32)
    (local $leaf (ref $leaf_model))
    (local $p f64)

    (local.set $x (f64.convert_i64_s
      (i64.sub (local.get $key) (struct.get $rmi_index $base_key (local.get $rmi)))))
    (local.set $pred_fn (ref.as_non_null (table.get $predict_tbl (i32.const 0))))

    ;; Stage 1 via typed call_ref
    (local.set $b (call $clamp_i32_relaxed
      (i32.trunc_sat_f64_s
        (call_ref $predict_fn (struct.get $rmi_index $root (local.get $rmi)) (local.get $x) (local.get $pred_fn)))
      (i32.const 0)
      (i32.sub (struct.get $rmi_index $num_leaves (local.get $rmi)) (i32.const 1))))

    ;; Stage 2 via typed call_ref (upcasting $leaf_model -> $linear_model)
    (local.set $leaf (ref.as_non_null
      (array.get $leaf_arr (struct.get $rmi_index $leaves (local.get $rmi)) (local.get $b))))
    (local.set $p (call_ref $predict_fn (local.get $leaf) (local.get $x) (local.get $pred_fn)))

    (call $clamp_i32_relaxed
      (i32.trunc_sat_f64_s (local.get $p))
      (i32.const 0)
      (i32.sub (struct.get $rmi_index $num_keys (local.get $rmi)) (i32.const 1)))
  )

  ;; ==========================================================================
  ;; Build & Train 2-Stage RMI (Root Min-Max + 128 OLS Leaf Linear Regressions)
  ;; ==========================================================================
  (func $train_rmi (result (ref $rmi_index))
    (local $n i32)
    (local $nl i32)
    (local $min_k i64)
    (local $max_k i64)
    (local $span f64)
    (local $root (ref $linear_model))
    (local $leaves (ref $leaf_arr))
    (local $rmi (ref $rmi_index))
    (local $i i32)
    (local $b i32)
    (local $leaf (ref $leaf_model))
    (local $x f64)
    (local $y f64)
    (local $cnt f64)
    (local $sx f64)
    (local $sy f64)
    (local $sxx f64)
    (local $sxy f64)
    (local $denom f64)
    (local $slope f64)
    (local $intercept f64)
    (local $prev_pos i32)
    (local $pred i32)
    (local $err i32)
    (local $pred_fn (ref $predict_fn))

    (local.set $n (global.get $NUM_KEYS))
    (local.set $nl (global.get $NUM_LEAVES))
    (local.set $min_k (call $get_key (i32.const 0)))
    (local.set $max_k (call $get_key (i32.sub (local.get $n) (i32.const 1))))
    (local.set $span (f64.convert_i64_s (i64.sub (local.get $max_k) (local.get $min_k))))
    (if (f64.le (local.get $span) (f64.const 0.0))
      (then (local.set $span (f64.const 1.0)))
    )

    ;; Allocate root model
    (local.set $root (struct.new $linear_model
      (f64.div (f64.convert_i32_s (i32.sub (local.get $nl) (i32.const 1))) (local.get $span))
      (f64.const 0.0)
      (i32.const 0)
      (i32.sub (local.get $nl) (i32.const 1))
      (i32.const 0)
    ))

    ;; Allocate 128 Stage-2 leaf models in GC array
    (local.set $leaves (array.new_default $leaf_arr (local.get $nl)))
    (local.set $b (i32.const 0))
    (loop $init_leaves
      (array.set $leaf_arr (local.get $leaves) (local.get $b)
        (struct.new $leaf_model
          (f64.const 0.0)
          (f64.const 0.0)
          (local.get $n)       ;; min_pos sentinel
          (i32.const 0)        ;; max_pos
          (i32.const 0)        ;; max_err
          (i32.const 0)        ;; count
          (f64.const 0.0)
          (f64.const 0.0)
          (f64.const 0.0)
          (f64.const 0.0)
        )
      )
      (local.set $b (i32.add (local.get $b) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $init_leaves (i32.lt_u (local.get $b) (local.get $nl)))
    )

    (local.set $rmi (struct.new $rmi_index
      (local.get $root)
      (local.get $leaves)
      (local.get $n)
      (local.get $nl)
      (local.get $min_k)
      (local.get $max_k)
    ))

    ;; Pass 1: Partition all keys into leaves and accumulate OLS sufficient statistics
    (local.set $pred_fn (ref.as_non_null (table.get $predict_tbl (i32.const 0))))
    (local.set $i (i32.const 0))
    (loop $accum
      (local.set $x (f64.convert_i64_s (i64.sub (call $get_key (local.get $i)) (local.get $min_k))))
      (local.set $y (f64.convert_i32_s (local.get $i)))

      (local.set $b (call $clamp_i32_relaxed
        (i32.trunc_sat_f64_s (call_ref $predict_fn (local.get $root) (local.get $x) (local.get $pred_fn)))
        (i32.const 0)
        (i32.sub (local.get $nl) (i32.const 1))))

      (local.set $leaf (ref.as_non_null (array.get $leaf_arr (local.get $leaves) (local.get $b))))
      (if (i32.lt_u (local.get $i) (struct.get $leaf_model $min_pos (local.get $leaf)))
        (then (struct.set $leaf_model $min_pos (local.get $leaf) (local.get $i)))
      )
      (if (i32.gt_u (local.get $i) (struct.get $leaf_model $max_pos (local.get $leaf)))
        (then (struct.set $leaf_model $max_pos (local.get $leaf) (local.get $i)))
      )
      (struct.set $leaf_model $count (local.get $leaf)
        (i32.add (struct.get $leaf_model $count (local.get $leaf)) (i32.const 1)))
      (struct.set $leaf_model $sum_x (local.get $leaf)
        (f64.add (struct.get $leaf_model $sum_x (local.get $leaf)) (local.get $x)))
      (struct.set $leaf_model $sum_y (local.get $leaf)
        (f64.add (struct.get $leaf_model $sum_y (local.get $leaf)) (local.get $y)))
      (struct.set $leaf_model $sum_xx (local.get $leaf)
        (f64.add (struct.get $leaf_model $sum_xx (local.get $leaf)) (f64.mul (local.get $x) (local.get $x))))
      (struct.set $leaf_model $sum_xy (local.get $leaf)
        (f64.add (struct.get $leaf_model $sum_xy (local.get $leaf)) (f64.mul (local.get $x) (local.get $y))))

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $accum (i32.lt_u (local.get $i) (local.get $n)))
    )

    ;; Pass 2: Solve OLS linear regression (slope, intercept) for each Stage-2 leaf
    (local.set $prev_pos (i32.const 0))
    (local.set $b (i32.const 0))
    (loop $fit_leaves
      (local.set $leaf (ref.as_non_null (array.get $leaf_arr (local.get $leaves) (local.get $b))))
      (if (i32.eqz (struct.get $leaf_model $count (local.get $leaf)))
        (then
          ;; Empty bucket: point to previous populated boundary
          (@metadata.code.branch_hint "\00")
          (struct.set $leaf_model $slope (local.get $leaf) (f64.const 0.0))
          (struct.set $leaf_model $intercept (local.get $leaf) (f64.convert_i32_s (local.get $prev_pos)))
          (struct.set $leaf_model $min_pos (local.get $leaf) (local.get $prev_pos))
          (struct.set $leaf_model $max_pos (local.get $leaf) (local.get $prev_pos))
        )
        (else
          (local.set $prev_pos (struct.get $leaf_model $max_pos (local.get $leaf)))
          (if (i32.eq (struct.get $leaf_model $count (local.get $leaf)) (i32.const 1))
            (then
              (struct.set $leaf_model $slope (local.get $leaf) (f64.const 0.0))
              (struct.set $leaf_model $intercept (local.get $leaf)
                (f64.convert_i32_s (struct.get $leaf_model $min_pos (local.get $leaf))))
            )
            (else
              (local.set $cnt (f64.convert_i32_s (struct.get $leaf_model $count (local.get $leaf))))
              (local.set $sx (struct.get $leaf_model $sum_x (local.get $leaf)))
              (local.set $sy (struct.get $leaf_model $sum_y (local.get $leaf)))
              (local.set $sxx (struct.get $leaf_model $sum_xx (local.get $leaf)))
              (local.set $sxy (struct.get $leaf_model $sum_xy (local.get $leaf)))
              (local.set $denom (f64.sub (f64.mul (local.get $cnt) (local.get $sxx))
                                         (f64.mul (local.get $sx) (local.get $sx))))
              (if (f64.gt (f64.abs (local.get $denom)) (f64.const 1e-6))
                (then
                  (local.set $slope
                    (f64.div
                      (f64.sub (f64.mul (local.get $cnt) (local.get $sxy))
                               (f64.mul (local.get $sx) (local.get $sy)))
                      (local.get $denom)))
                  (local.set $intercept
                    (f64.div
                      (f64.sub (local.get $sy) (f64.mul (local.get $slope) (local.get $sx)))
                      (local.get $cnt)))
                  (struct.set $leaf_model $slope (local.get $leaf) (local.get $slope))
                  (struct.set $leaf_model $intercept (local.get $leaf) (local.get $intercept))
                )
                (else
                  (struct.set $leaf_model $slope (local.get $leaf) (f64.const 0.0))
                  (struct.set $leaf_model $intercept (local.get $leaf) (f64.div (local.get $sy) (local.get $cnt)))
                )
              )
            )
          )
        )
      )

      (local.set $b (i32.add (local.get $b) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $fit_leaves (i32.lt_u (local.get $b) (local.get $nl)))
    )

    ;; Pass 3: Calibrate per-leaf max prediction error
    (local.set $i (i32.const 0))
    (loop $calibrate
      (local.set $x (f64.convert_i64_s (i64.sub (call $get_key (local.get $i)) (local.get $min_k))))
      (local.set $b (call $clamp_i32_relaxed
        (i32.trunc_sat_f64_s (call_ref $predict_fn (local.get $root) (local.get $x) (local.get $pred_fn)))
        (i32.const 0)
        (i32.sub (local.get $nl) (i32.const 1))))
      (local.set $leaf (ref.as_non_null (array.get $leaf_arr (local.get $leaves) (local.get $b))))
      (local.set $pred (call $clamp_i32_relaxed
        (i32.trunc_sat_f64_s (call_ref $predict_fn (local.get $leaf) (local.get $x) (local.get $pred_fn)))
        (i32.const 0)
        (i32.sub (local.get $n) (i32.const 1))))
      (local.set $err (i32.sub (local.get $pred) (local.get $i)))
      (if (i32.lt_s (local.get $err) (i32.const 0))
        (then (local.set $err (i32.sub (i32.const 0) (local.get $err))))
      )
      (if (i32.gt_s (local.get $err) (struct.get $leaf_model $max_err (local.get $leaf)))
        (then (struct.set $leaf_model $max_err (local.get $leaf) (local.get $err)))
      )

      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $calibrate (i32.lt_u (local.get $i) (local.get $n)))
    )

    (local.get $rmi)
  )

  ;; ==========================================================================
  ;; Tail-Recursive Binary Search (throws $key_not_found on miss)
  ;; ==========================================================================
  (func $bsearch_tail (type $bsearch_fn)
    (param $target i64) (param $lo i32) (param $hi i32) (result i32)
    (local $mid i32)
    (local $mk i64)

    (if (i32.gt_s (local.get $lo) (local.get $hi))
      (then
        (@metadata.code.branch_hint "\00")
        (throw $key_not_found (local.get $target) (local.get $lo))
      )
    )

    (local.set $mid (i32.add (local.get $lo) (i32.shr_u (i32.sub (local.get $hi) (local.get $lo)) (i32.const 1))))
    (local.set $mk (call $get_key (local.get $mid)))

    (if (i64.eq (local.get $mk) (local.get $target))
      (then (return (local.get $mid)))
    )
    (if (i64.lt_s (local.get $mk) (local.get $target))
      (then
        (return_call $bsearch_tail
          (local.get $target)
          (i32.add (local.get $mid) (i32.const 1))
          (local.get $hi))
      )
    )
    (return_call $bsearch_tail
      (local.get $target)
      (local.get $lo)
      (i32.sub (local.get $mid) (i32.const 1)))
  )

  ;; ==========================================================================
  ;; Tail-Recursive Bounded Exponential (Galloping) Search Right & Left
  ;; Transitions into $bsearch_tail via typed return_call_ref!
  ;; ==========================================================================
  (func $exp_search_right (type $exp_fn)
    (param $target i64) (param $pos i32) (param $step i32) (param $max_idx i32) (result i32)
    (local $next i32)
    (local $k i64)

    (local.set $next (i32.add (local.get $pos) (local.get $step)))
    (if (i32.ge_s (local.get $next) (local.get $max_idx))
      (then
        (@metadata.code.branch_hint "\00")
        (return_call_ref $bsearch_fn
          (local.get $target)
          (local.get $pos)
          (local.get $max_idx)
          (ref.as_non_null (table.get $bsearch_tbl (i32.const 0))))
      )
    )

    (local.set $k (call $get_key (local.get $next)))
    (if (i64.eq (local.get $k) (local.get $target))
      (then (return (local.get $next)))
    )
    (if (i64.lt_s (local.get $k) (local.get $target))
      (then
        ;; Continue exponential gallop: step *= 2 via tail call
        (@metadata.code.branch_hint "\01")
        (return_call $exp_search_right
          (local.get $target)
          (local.get $next)
          (i32.shl (local.get $step) (i32.const 1))
          (local.get $max_idx))
      )
    )

    ;; Bracketed in (pos .. next - 1): tail-call binary search via typed funcref
    (return_call_ref $bsearch_fn
      (local.get $target)
      (i32.add (local.get $pos) (i32.const 1))
      (i32.sub (local.get $next) (i32.const 1))
      (ref.as_non_null (table.get $bsearch_tbl (i32.const 0))))
  )

  (func $exp_search_left (type $exp_fn)
    (param $target i64) (param $pos i32) (param $step i32) (param $min_idx i32) (result i32)
    (local $next i32)
    (local $k i64)

    (local.set $next (i32.sub (local.get $pos) (local.get $step)))
    (if (i32.le_s (local.get $next) (local.get $min_idx))
      (then
        (@metadata.code.branch_hint "\00")
        (return_call_ref $bsearch_fn
          (local.get $target)
          (local.get $min_idx)
          (local.get $pos)
          (ref.as_non_null (table.get $bsearch_tbl (i32.const 0))))
      )
    )

    (local.set $k (call $get_key (local.get $next)))
    (if (i64.eq (local.get $k) (local.get $target))
      (then (return (local.get $next)))
    )
    (if (i64.gt_s (local.get $k) (local.get $target))
      (then
        (@metadata.code.branch_hint "\01")
        (return_call $exp_search_left
          (local.get $target)
          (local.get $next)
          (i32.shl (local.get $step) (i32.const 1))
          (local.get $min_idx))
      )
    )

    ;; Bracketed in (next + 1 .. pos - 1)
    (return_call_ref $bsearch_fn
      (local.get $target)
      (i32.add (local.get $next) (i32.const 1))
      (i32.sub (local.get $pos) (i32.const 1))
      (ref.as_non_null (table.get $bsearch_tbl (i32.const 0))))
  )

  ;; ==========================================================================
  ;; Exact Point Lookup Starting From Predicted Position
  ;; Throws $key_not_found if absent.
  ;; ==========================================================================
  (func $rmi_lookup_at (param $rmi (ref $rmi_index)) (param $target i64) (param $pred i32) (result i32)
    (local $k i64)
    (local $max_idx i32)

    ;; Fast out-of-range check
    (if (i32.or
          (i64.lt_s (local.get $target) (struct.get $rmi_index $base_key (local.get $rmi)))
          (i64.gt_s (local.get $target) (struct.get $rmi_index $max_key (local.get $rmi))))
      (then
        (@metadata.code.branch_hint "\00")
        (throw $key_not_found (local.get $target) (local.get $pred))
      )
    )

    (local.set $k (call $get_key (local.get $pred)))
    (if (i64.eq (local.get $k) (local.get $target))
      (then (return (local.get $pred)))
    )

    (local.set $max_idx (i32.sub (struct.get $rmi_index $num_keys (local.get $rmi)) (i32.const 1)))
    (if (i64.lt_s (local.get $k) (local.get $target))
      (then
        (return_call $exp_search_right (local.get $target) (local.get $pred) (i32.const 1) (local.get $max_idx))
      )
    )
    (return_call $exp_search_left (local.get $target) (local.get $pred) (i32.const 1) (i32.const 0))
  )

  ;; ==========================================================================
  ;; Lower-Bound Search (returns smallest index i with key[i] >= target)
  ;; ==========================================================================
  (func $rmi_lower_bound (param $rmi (ref $rmi_index)) (param $target i64) (result i32)
    (local $n i32)
    (local $pred i32)
    (local $lo i32)
    (local $hi i32)
    (local $step i32)
    (local $mid i32)

    (local.set $n (struct.get $rmi_index $num_keys (local.get $rmi)))
    (if (i64.le_s (local.get $target) (struct.get $rmi_index $base_key (local.get $rmi)))
      (then (return (i32.const 0)))
    )
    (if (i64.gt_s (local.get $target) (struct.get $rmi_index $max_key (local.get $rmi)))
      (then (return (local.get $n)))
    )

    (local.set $pred (call $rmi_predict_one (local.get $rmi) (local.get $target)))
    (local.set $step (i32.const 1))

    (if (i64.lt_s (call $get_key (local.get $pred)) (local.get $target))
      (then
        (local.set $lo (local.get $pred))
        (local.set $hi (i32.add (local.get $lo) (local.get $step)))
        (block $done_r
          (loop $grow_r
            (if (i32.ge_s (local.get $hi) (local.get $n))
              (then
                (local.set $hi (local.get $n))
                (br $done_r)
              )
            )
            (br_if $done_r (i64.ge_s (call $get_key (local.get $hi)) (local.get $target)))
            (local.set $lo (local.get $hi))
            (local.set $step (i32.shl (local.get $step) (i32.const 1)))
            (local.set $hi (i32.add (local.get $lo) (local.get $step)))
            (br $grow_r)
          )
        )
      )
      (else
        (local.set $hi (local.get $pred))
        (local.set $lo (i32.sub (local.get $hi) (local.get $step)))
        (block $done_l
          (loop $grow_l
            (if (i32.le_s (local.get $lo) (i32.const 0))
              (then
                (local.set $lo (i32.const 0))
                (br $done_l)
              )
            )
            (br_if $done_l (i64.lt_s (call $get_key (local.get $lo)) (local.get $target)))
            (local.set $hi (local.get $lo))
            (local.set $step (i32.shl (local.get $step) (i32.const 1)))
            (local.set $lo (i32.sub (local.get $hi) (local.get $step)))
            (br $grow_l)
          )
        )
      )
    )

    ;; Final binary search on [lo, hi)
    (loop $bs
      (if (i32.lt_s (local.get $lo) (local.get $hi))
        (then
          (local.set $mid (i32.add (local.get $lo) (i32.shr_u (i32.sub (local.get $hi) (local.get $lo)) (i32.const 1))))
          (if (i64.lt_s (call $get_key (local.get $mid)) (local.get $target))
            (then (local.set $lo (i32.add (local.get $mid) (i32.const 1))))
            (else (local.set $hi (local.get $mid)))
          )
          (br $bs)
        )
      )
    )
    (local.get $lo)
  )

  ;; ==========================================================================
  ;; Execute One Query Under Wasm 3.0 try_table Exception Handler
  ;; ==========================================================================
  (func $run_one_query
    (param $rmi (ref $rmi_index)) (param $key i64) (param $pred i32) (param $stats (ref $query_stats))
    (local $idx i32)
    (local $miss_key i64)
    (local $miss_pos i32)
    (local $h i64)

    (local.set $h (struct.get $query_stats $checksum (local.get $stats)))

    (block $on_miss (result i64 i32)
      (try_table (catch $key_not_found $on_miss)
        (local.set $idx (call $rmi_lookup_at (local.get $rmi) (local.get $key) (local.get $pred)))
        ;; Hit path: record exact index and payload value
        (struct.set $query_stats $hits (local.get $stats)
          (i32.add (struct.get $query_stats $hits (local.get $stats)) (i32.const 1)))
        (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (local.get $idx))))
        (local.set $h (call $fnv_mix (local.get $h) (call $get_val (local.get $idx))))
        (struct.set $query_stats $checksum (local.get $stats) (local.get $h))
        (return)
      )
      (unreachable)
    )
    ;; Miss path caught from $key_not_found(key, pred_pos)
    (local.set $miss_pos)
    (local.set $miss_key)
    (struct.set $query_stats $misses (local.get $stats)
      (i32.add (struct.get $query_stats $misses (local.get $stats)) (i32.const 1)))
    ;; Hash exact miss key (not model-dependent pred_pos) for 100% cross-engine determinism
    (local.set $h (call $fnv_mix (local.get $h) (i64.xor (local.get $miss_key) (i64.const 0x55aa55aa55aa55aa))))
    (struct.set $query_stats $checksum (local.get $stats) (local.get $h))
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entrypoint: Pure & Idempotent -> u64 Checksum
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $rmi (ref $rmi_index))
    (local $stats (ref $query_stats))
    (local $rng i64)
    (local $q i32)
    (local $idx0 i32)
    (local $idx1 i32)
    (local $k0 i64)
    (local $k1 i64)
    (local $p0 i32)
    (local $p1 i32)
    (local $r i32)
    (local $lo_key i64)
    (local $hi_key i64)
    (local $cur i32)
    (local $n i32)
    (local $range_sum i64)
    (local $h i64)

    ;; 1. Generate 8192 sorted skewed keys + payloads
    (call $generate_dataset)

    ;; 2. Train 2-stage RMI (1 root + 128 WasmGC OLS leaf models)
    (local.set $rmi (call $train_rmi))
    (local.set $n (global.get $NUM_KEYS))

    (local.set $stats (struct.new $query_stats
      (i32.const 0)
      (i32.const 0)
      (i32.const 0)
      (global.get $FNV_OFFSET)
    ))

    ;; 3. Execute 4096 paired point lookups (2048 batches of 2 keys predicted via relaxed SIMD)
    ;;    Mix of exact hits (~75%), near-miss gaps (~20%), and out-of-range misses (~5%)
    (local.set $rng (i64.const 0x13198a2e03707344))
    (local.set $q (i32.const 0))
    (loop $point_queries
      (local.set $rng (call $splitmix64 (local.get $rng)))
      (local.set $idx0 (i32.and (i32.wrap_i64 (local.get $rng)) (i32.const 8191)))
      (local.set $k0 (call $get_key (local.get $idx0)))
      ;; Every 4th pair perturb k0 into a miss or out-of-range key
      (if (i32.eqz (i32.and (local.get $q) (i32.const 3)))
        (then
          (if (i32.eqz (i32.and (local.get $q) (i32.const 15)))
            (then (local.set $k0 (i64.const 42))) ;; below min_key
            (else (local.set $k0 (i64.add (local.get $k0) (i64.const 1))))
          )
        )
      )

      (local.set $rng (call $splitmix64 (local.get $rng)))
      (local.set $idx1 (i32.and (i32.wrap_i64 (local.get $rng)) (i32.const 8191)))
      (local.set $k1 (call $get_key (local.get $idx1)))
      (if (i32.eq (i32.and (local.get $q) (i32.const 7)) (i32.const 5))
        (then
          (if (i32.eq (i32.and (local.get $q) (i32.const 31)) (i32.const 29))
            (then (local.set $k1 (i64.add (struct.get $rmi_index $max_key (local.get $rmi)) (i64.const 9999))))
            (else (local.set $k1 (i64.sub (local.get $k1) (i64.const 1))))
          )
        )
      )

      ;; Vectorized 2-stage RMI prediction via f64x2.relaxed_madd + i32x4.relaxed_laneselect
      (call $rmi_predict_pair (local.get $rmi) (local.get $k0) (local.get $k1))
      (local.set $p1)
      (local.set $p0)

      ;; Execute both exact lookups with tail-call exponential search + try_table exception handling
      (call $run_one_query (local.get $rmi) (local.get $k0) (local.get $p0) (local.get $stats))
      (call $run_one_query (local.get $rmi) (local.get $k1) (local.get $p1) (local.get $stats))

      (local.set $q (i32.add (local.get $q) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $point_queries (i32.lt_u (local.get $q) (i32.const 2048)))
    )

    ;; 4. Execute 256 range-sum scans using RMI lower_bound
    (local.set $r (i32.const 0))
    (loop $range_queries
      (local.set $rng (call $splitmix64 (local.get $rng)))
      (local.set $idx0 (i32.and (i32.wrap_i64 (local.get $rng)) (i32.const 8000)))
      (local.set $lo_key (i64.sub (call $get_key (local.get $idx0)) (i64.const 3)))
      (local.set $hi_key (i64.add (call $get_key (i32.add (local.get $idx0) (i32.const 24))) (i64.const 5)))

      (local.set $cur (call $rmi_lower_bound (local.get $rmi) (local.get $lo_key)))
      (local.set $range_sum (i64.const 0))
      (block $scan_done
        (loop $scan
          (br_if $scan_done (i32.ge_u (local.get $cur) (local.get $n)))
          (br_if $scan_done (i64.gt_s (call $get_key (local.get $cur)) (local.get $hi_key)))
          (local.set $range_sum (i64.add (local.get $range_sum) (call $get_val (local.get $cur))))
          (struct.set $query_stats $range_hits (local.get $stats)
            (i32.add (struct.get $query_stats $range_hits (local.get $stats)) (i32.const 1)))
          (local.set $cur (i32.add (local.get $cur) (i32.const 1)))
          (@metadata.code.branch_hint "\01")
          (br $scan)
        )
      )

      (struct.set $query_stats $checksum (local.get $stats)
        (call $fnv_mix (struct.get $query_stats $checksum (local.get $stats)) (local.get $range_sum)))

      (local.set $r (i32.add (local.get $r) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (br_if $range_queries (i32.lt_u (local.get $r) (i32.const 256)))
    )

    ;; Final checksum mixing exact hits, misses, and range-scan counts
    (local.set $h (struct.get $query_stats $checksum (local.get $stats)))
    (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (struct.get $query_stats $hits (local.get $stats)))))
    (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (struct.get $query_stats $misses (local.get $stats)))))
    (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (struct.get $query_stats $range_hits (local.get $stats)))))
    (local.get $h)
  )
)
