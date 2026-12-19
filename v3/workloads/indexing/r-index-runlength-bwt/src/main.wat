(module
  ;; ==========================================================================
  ;; Gagie–Navarro–Prezza r-index (RLBWT + SA Run-Boundary Samples + Phi-inv)
  ;;
  ;; Full-text compressed index locating ALL occurrences of query patterns in
  ;; space O(r) proportional to the number of BWT runs r:
  ;;   1. Synthesizes an 8192-byte multi-haplotype pangenomic corpus (r << n).
  ;;   2. Builds exact Suffix Array via O(n log n) prefix-doubling radix sort.
  ;;   3. Extracts Run-Length BWT (RLBWT) into WasmGC structs with i31ref tags,
  ;;      64-bit predecessor bitvector blocks, per-symbol run indices, and a
  ;;      sorted Phi-inv table of SA run-boundary samples.
  ;;   4. Executes backward search (tail-recursive `return_call`) with Gagie
  ;;      toe-hold SA[sp] maintenance, O(log r) Phi-inv predecessor lookup
  ;;      (`return_call_ref`), full occurrence enumeration (`return_call_indirect`),
  ;;      relaxed-SIMD 16-byte flanking context scoring, and typed Wasm 3.0
  ;;      exception recovery (`try_table`, `catch`, `catch_ref`, `throw_ref`,
  ;;      `catch_all`) for absent/malformed queries.
  ;; ==========================================================================

  ;; ==========================================================================
  ;; Wasm 3.0 GC Type Hierarchy & Typed Function References
  ;; ==========================================================================
  (rec
    (type $idx_obj (sub (struct (field $id i32))))

    (type $run_base (sub $idx_obj (struct
      (field $id i32)
      (field $sym i32)
      (field $start i32)
      (field $len i32)
    )))

    (type $rlbwt_run (sub final $run_base (struct
      (field $id i32)
      (field $sym i32)
      (field $start i32)
      (field $len i32)
      (field $sa_head i32)
      (field $sa_tail i32)
      (field $c_rank_before i32)
      (field $tag (ref i31))
    )))

    (type $pred_block (sub final $idx_obj (struct
      (field $id i32)
      (field $mask i64)
      (field $rank_base i32)
    )))

    (type $phi_sample (sub final $idx_obj (struct
      (field $id i32)
      (field $key_pos i32)
      (field $next_sa i32)
      (field $prev_sa i32)
    )))

    (type $query_res (sub final $idx_obj (struct
      (field $id i32)
      (field $sp i32)
      (field $ep i32)
      (field $sa_sp i32)
      (field $loc_hash (mut i32))
    )))

    (type $run_arr  (array (mut (ref null $rlbwt_run))))
    (type $pred_arr (array (mut (ref null $pred_block))))
    (type $phi_arr  (array (mut (ref null $phi_sample))))
    (type $i32_arr  (array (mut i32)))
    (type $obj_arr  (array (mut (ref null $idx_obj))))

    (type $rindex (sub final $idx_obj (struct
      (field $id i32)
      (field $n i32)
      (field $num_runs i32)
      (field $c_arr (ref $i32_arr))
      (field $runs (ref $run_arr))
      (field $run_bv (ref $pred_arr))
      (field $phi_inv_tbl (ref $phi_arr))
      (field $sym_run_off (ref $i32_arr))
      (field $sym_run_ids (ref $i32_arr))
    )))

    ;; Typed function references
    (type $pred_fn   (func (param (ref $phi_arr)) (param i32) (param i32) (param i32) (result i32)))
    (type $locate_fn (func (param (ref $rindex)) (param i32) (param i32) (param i32) (param i32) (param i32) (result i32)))
    (type $query_fn  (func (param (ref $rindex)) (param i32) (param i32) (param i32) (result (ref $query_res))))
  )

  ;; ==========================================================================
  ;; Wasm 3.0 Exception Tags
  ;; ==========================================================================
  (tag $pattern_not_found (param i32 i32))  ;; (query_id, failed_step)
  (tag $invalid_symbol    (param i32))      ;; (bad_sym_byte)
  (tag $empty_pattern)                      ;; zero-payload tag for catch_all

  ;; ==========================================================================
  ;; Linear Memory (16 pages = 1 MiB) & Extended-Const Layout Offsets
  ;; ==========================================================================
  (memory $mem 16)

  (global $N             i32 (i32.mul (i32.const 16) (i32.const 512)))             ;; 8192
  (global $HAP_LEN       i32 (i32.mul (i32.const 32) (i32.const 16)))              ;; 512
  (global $NUM_HAPS      i32 (i32.sub (i32.const 20) (i32.const 4)))               ;; 16
  (global $SIGMA         i32 (i32.add (i32.const 5) (i32.const 3)))                ;; 8
  (global $BV_BLOCKS     i32 (i32.mul (i32.const 16) (i32.const 8)))               ;; 128 (= 8192/64)

  (global $TEXT_OFF      i32 (i32.const 0))
  (global $SA_OFF        i32 (i32.mul (i32.const 8192) (i32.const 1)))             ;; 8192
  (global $TMP_SA_OFF    i32 (i32.add (i32.const 8192) (i32.mul (i32.const 8192) (i32.const 4))))   ;; 40960
  (global $RANK_OFF      i32 (i32.add (i32.const 40960) (i32.mul (i32.const 8192) (i32.const 4))))  ;; 73728
  (global $TMP_RANK_OFF  i32 (i32.add (i32.const 73728) (i32.mul (i32.const 8192) (i32.const 4))))  ;; 106496
  (global $CNT_OFF       i32 (i32.add (i32.const 106496) (i32.mul (i32.const 8192) (i32.const 4)))) ;; 139264
  (global $BWT_OFF       i32 (i32.add (i32.const 139264) (i32.mul (i32.const 8196) (i32.const 4)))) ;; 172048
  (global $PAT_OFF       i32 (i32.add (i32.const 172048) (i32.const 8192)))        ;; 180240
  (global $SIMD_LUT_OFF  i32 (i32.mul (i32.const 184) (i32.const 1024)))           ;; 188416
  (global $FNV_OFFSET    i32 (i32.add (i32.mul (i32.const 1083068130) (i32.const 2)) (i32.const 1)))
  (global $FNV_PRIME     i32 (i32.add (i32.mul (i32.const 4096) (i32.const 4096)) (i32.const 403)))

  ;; 16-byte relaxed-SIMD lookup tables at $SIMD_LUT_OFF (188416):
  ;;   +0..+15:  symbol -> nucleotide weight (indices 0..7, padded to 16)
  ;;   +16..+31: positive i7 positional weights (1..61, all in 0..127 -> 100% deterministic dot!)
  (data (i32.const 188416)
    "\01\05\09\0b\07\03\0d\0f\01\05\09\0b\07\03\0d\0f"
    "\03\05\07\0b\0d\11\13\17\1d\1f\25\29\2b\2f\35\3b"
  )

  ;; ==========================================================================
  ;; Typed Function Reference Tables (for call_ref / return_call_ref / return_call_indirect)
  ;; ==========================================================================
  (table $pred_tbl 1 (ref null $pred_fn))
  (elem (table $pred_tbl) (i32.const 0) (ref null $pred_fn) (ref.func $phi_pred_bsearch))

  (table $query_tbl 1 (ref null $query_fn))
  (elem (table $query_tbl) (i32.const 0) (ref null $query_fn) (ref.func $query_pattern_logged))

  (table $locate_tbl 1 (ref null $locate_fn))
  (elem (table $locate_tbl) (i32.const 0) (ref null $locate_fn) (ref.func $locate_walk_tail))

  ;; ==========================================================================
  ;; 1. Pangenomic Repetitive Text Synthesizer (16 haplotypes x 512 bytes = 8192)
  ;;    Alphabet: 0='$' (unique at 8191), 1='A', 2='C', 3='G', 4='T', 5='N', 6='#', 7='|'
  ;; ==========================================================================
  (func $build_pangenome
    (local $rng i32)
    (local $i i32)
    (local $h i32)
    (local $base i32)
    (local $sym i32)
    (local $pos i32)

    ;; Build 512-byte conserved reference haplotype into T[0..511]
    (local.set $rng (i32.const 1357924681))
    (local.set $i (i32.const 0))
    (block $ref_done
      (loop $ref_lp
        (@metadata.code.branch_hint "\00")
        (br_if $ref_done (i32.ge_u (local.get $i) (global.get $HAP_LEN)))
        (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 13))))
        (local.set $rng (i32.xor (local.get $rng) (i32.shr_u (local.get $rng) (i32.const 17))))
        (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 5))))
        ;; Symbols 1..4 (A,C,G,T) with periodic tandem repeat motif & delimiter
        (local.set $sym (i32.add (i32.and (local.get $rng) (i32.const 3)) (i32.const 1)))
        (if (i32.and (i32.ge_u (local.get $i) (i32.const 120)) (i32.lt_u (local.get $i) (i32.const 168)))
          (then
            ;; Conserved 6-mer microsatellite repeat: A C G T G C -> 1 2 3 4 3 2
            (local.set $sym (i32.add (i32.rem_u (local.get $i) (i32.const 4)) (i32.const 1)))
          )
        )
        (if (i32.eq (i32.and (local.get $i) (i32.const 127)) (i32.const 127))
          (then (local.set $sym (i32.const 7))) ;; '|' exon boundary
        )
        (if (i32.eq (local.get $i) (i32.const 511))
          (then (local.set $sym (i32.const 6))) ;; '#' haplotype separator
        )
        (i32.store8 (i32.add (global.get $TEXT_OFF) (local.get $i)) (local.get $sym))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $ref_lp)
      )
    )

    ;; Replicate haplotype 0 into haplotypes 1..15 with ~2.5% deterministic SNPs
    (local.set $h (i32.const 1))
    (block $hap_done
      (loop $hap_lp
        (br_if $hap_done (i32.ge_u (local.get $h) (global.get $NUM_HAPS)))
        (local.set $base (i32.mul (local.get $h) (global.get $HAP_LEN)))
        (memory.copy (i32.add (global.get $TEXT_OFF) (local.get $base)) (global.get $TEXT_OFF) (global.get $HAP_LEN))
        ;; Apply 12 deterministic SNPs per haplotype
        (local.set $i (i32.const 0))
        (block $snp_done
          (loop $snp_lp
            (br_if $snp_done (i32.ge_u (local.get $i) (i32.const 12)))
            (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 13))))
            (local.set $rng (i32.xor (local.get $rng) (i32.shr_u (local.get $rng) (i32.const 17))))
            (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 5))))
            (local.set $pos (i32.rem_u (local.get $rng) (i32.const 508)))
            (local.set $sym (i32.add (i32.and (i32.shr_u (local.get $rng) (i32.const 9)) (i32.const 3)) (i32.const 1)))
            (if (i32.eq (i32.and (local.get $i) (i32.const 7)) (i32.const 7))
              (then (local.set $sym (i32.const 5))) ;; occasional 'N' ambiguous base
            )
            (i32.store8 (i32.add (global.get $TEXT_OFF) (i32.add (local.get $base) (local.get $pos))) (local.get $sym))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $snp_lp)
          )
        )
        (local.set $h (i32.add (local.get $h) (i32.const 1)))
        (br $hap_lp)
      )
    )

    ;; Unique sentinel '$' = 0 at T[N - 1]
    (i32.store8 (i32.add (global.get $TEXT_OFF) (i32.sub (global.get $N) (i32.const 1))) (i32.const 0))
  )

  ;; ==========================================================================
  ;; 2. O(n log n) Prefix-Doubling Suffix Array & BWT Construction
  ;; ==========================================================================
  (func $build_sa_and_bwt
    (local $n i32)
    (local $i i32)
    (local $k i32)
    (local $classes i32)
    (local $s i32)
    (local $key i32)
    (local $c i32)
    (local $cur i32)
    (local $prev i32)
    (local $cur2 i32)
    (local $prev2 i32)
    (local $sa_i i32)

    (local.set $n (global.get $N))

    ;; Initialize SA[i] = i, rank[i] = T[i]
    (local.set $i (i32.const 0))
    (block $init_done
      (loop $init_lp
        (br_if $init_done (i32.ge_u (local.get $i) (local.get $n)))
        (i32.store (i32.add (global.get $SA_OFF) (i32.shl (local.get $i) (i32.const 2))) (local.get $i))
        (i32.store (i32.add (global.get $RANK_OFF) (i32.shl (local.get $i) (i32.const 2)))
          (i32.load8_u (i32.add (global.get $TEXT_OFF) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $init_lp)
      )
    )

    (local.set $classes (global.get $SIGMA))
    (local.set $k (i32.const 1))

    (block $sort_done
      (loop $dbl_lp
        (br_if $sort_done (i32.ge_u (local.get $k) (local.get $n)))

        ;; --- Pass A: Counting sort by second key rank[(SA[i] + k) % n] ---
        (memory.fill (global.get $CNT_OFF) (i32.const 0) (i32.shl (i32.add (local.get $classes) (i32.const 1)) (i32.const 2)))
        (local.set $i (i32.const 0))
        (block $c1_done
          (loop $c1_lp
            (br_if $c1_done (i32.ge_u (local.get $i) (local.get $n)))
            (local.set $s (i32.load (i32.add (global.get $SA_OFF) (i32.shl (local.get $i) (i32.const 2)))))
            (local.set $key (i32.load (i32.add (global.get $RANK_OFF)
              (i32.shl (i32.and (i32.add (local.get $s) (local.get $k)) (i32.sub (local.get $n) (i32.const 1))) (i32.const 2)))))
            (i32.store (i32.add (global.get $CNT_OFF) (i32.shl (local.get $key) (i32.const 2)))
              (i32.add (i32.load (i32.add (global.get $CNT_OFF) (i32.shl (local.get $key) (i32.const 2)))) (i32.const 1)))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $c1_lp)
          )
        )
        ;; Prefix sums on cnt[0..classes-1]
        (local.set $i (i32.const 1))
        (block $p1_done
          (loop $p1_lp
            (br_if $p1_done (i32.ge_u (local.get $i) (local.get $classes)))
            (i32.store (i32.add (global.get $CNT_OFF) (i32.shl (local.get $i) (i32.const 2)))
              (i32.add
                (i32.load (i32.add (global.get $CNT_OFF) (i32.shl (local.get $i) (i32.const 2))))
                (i32.load (i32.add (global.get $CNT_OFF) (i32.shl (i32.sub (local.get $i) (i32.const 1)) (i32.const 2))))))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $p1_lp)
          )
        )
        ;; Scatter backwards for stability into TMP_SA
        (local.set $i (local.get $n))
        (block $s1_done
          (loop $s1_lp
            (br_if $s1_done (i32.eqz (local.get $i)))
            (local.set $i (i32.sub (local.get $i) (i32.const 1)))
            (local.set $s (i32.load (i32.add (global.get $SA_OFF) (i32.shl (local.get $i) (i32.const 2)))))
            (local.set $key (i32.load (i32.add (global.get $RANK_OFF)
              (i32.shl (i32.and (i32.add (local.get $s) (local.get $k)) (i32.sub (local.get $n) (i32.const 1))) (i32.const 2)))))
            (local.set $c (i32.sub (i32.load (i32.add (global.get $CNT_OFF) (i32.shl (local.get $key) (i32.const 2)))) (i32.const 1)))
            (i32.store (i32.add (global.get $CNT_OFF) (i32.shl (local.get $key) (i32.const 2))) (local.get $c))
            (i32.store (i32.add (global.get $TMP_SA_OFF) (i32.shl (local.get $c) (i32.const 2))) (local.get $s))
            (br $s1_lp)
          )
        )

        ;; --- Pass B: Stable counting sort by first key rank[TMP_SA[i]] ---
        (memory.fill (global.get $CNT_OFF) (i32.const 0) (i32.shl (i32.add (local.get $classes) (i32.const 1)) (i32.const 2)))
        (local.set $i (i32.const 0))
        (block $c2_done
          (loop $c2_lp
            (br_if $c2_done (i32.ge_u (local.get $i) (local.get $n)))
            (local.set $s (i32.load (i32.add (global.get $TMP_SA_OFF) (i32.shl (local.get $i) (i32.const 2)))))
            (local.set $key (i32.load (i32.add (global.get $RANK_OFF) (i32.shl (local.get $s) (i32.const 2)))))
            (i32.store (i32.add (global.get $CNT_OFF) (i32.shl (local.get $key) (i32.const 2)))
              (i32.add (i32.load (i32.add (global.get $CNT_OFF) (i32.shl (local.get $key) (i32.const 2)))) (i32.const 1)))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $c2_lp)
          )
        )
        (local.set $i (i32.const 1))
        (block $p2_done
          (loop $p2_lp
            (br_if $p2_done (i32.ge_u (local.get $i) (local.get $classes)))
            (i32.store (i32.add (global.get $CNT_OFF) (i32.shl (local.get $i) (i32.const 2)))
              (i32.add
                (i32.load (i32.add (global.get $CNT_OFF) (i32.shl (local.get $i) (i32.const 2))))
                (i32.load (i32.add (global.get $CNT_OFF) (i32.shl (i32.sub (local.get $i) (i32.const 1)) (i32.const 2))))))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $p2_lp)
          )
        )
        (local.set $i (local.get $n))
        (block $s2_done
          (loop $s2_lp
            (br_if $s2_done (i32.eqz (local.get $i)))
            (local.set $i (i32.sub (local.get $i) (i32.const 1)))
            (local.set $s (i32.load (i32.add (global.get $TMP_SA_OFF) (i32.shl (local.get $i) (i32.const 2)))))
            (local.set $key (i32.load (i32.add (global.get $RANK_OFF) (i32.shl (local.get $s) (i32.const 2)))))
            (local.set $c (i32.sub (i32.load (i32.add (global.get $CNT_OFF) (i32.shl (local.get $key) (i32.const 2)))) (i32.const 1)))
            (i32.store (i32.add (global.get $CNT_OFF) (i32.shl (local.get $key) (i32.const 2))) (local.get $c))
            (i32.store (i32.add (global.get $SA_OFF) (i32.shl (local.get $c) (i32.const 2))) (local.get $s))
            (br $s2_lp)
          )
        )

        ;; --- Recompute dense equivalence classes into TMP_RANK ---
        (local.set $prev (i32.load (global.get $SA_OFF)))
        (i32.store (i32.add (global.get $TMP_RANK_OFF) (i32.shl (local.get $prev) (i32.const 2))) (i32.const 0))
        (local.set $classes (i32.const 1))
        (local.set $i (i32.const 1))
        (block $rk_done
          (loop $rk_lp
            (br_if $rk_done (i32.ge_u (local.get $i) (local.get $n)))
            (local.set $cur (i32.load (i32.add (global.get $SA_OFF) (i32.shl (local.get $i) (i32.const 2)))))
            (local.set $prev2 (i32.and (i32.add (local.get $prev) (local.get $k)) (i32.sub (local.get $n) (i32.const 1))))
            (local.set $cur2  (i32.and (i32.add (local.get $cur)  (local.get $k)) (i32.sub (local.get $n) (i32.const 1))))
            (if (i32.or
                  (i32.ne
                    (i32.load (i32.add (global.get $RANK_OFF) (i32.shl (local.get $cur) (i32.const 2))))
                    (i32.load (i32.add (global.get $RANK_OFF) (i32.shl (local.get $prev) (i32.const 2)))))
                  (i32.ne
                    (i32.load (i32.add (global.get $RANK_OFF) (i32.shl (local.get $cur2) (i32.const 2))))
                    (i32.load (i32.add (global.get $RANK_OFF) (i32.shl (local.get $prev2) (i32.const 2))))))
              (then (local.set $classes (i32.add (local.get $classes) (i32.const 1))))
            )
            (i32.store (i32.add (global.get $TMP_RANK_OFF) (i32.shl (local.get $cur) (i32.const 2)))
              (i32.sub (local.get $classes) (i32.const 1)))
            (local.set $prev (local.get $cur))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $rk_lp)
          )
        )

        (memory.copy (global.get $RANK_OFF) (global.get $TMP_RANK_OFF) (i32.shl (local.get $n) (i32.const 2)))
        (br_if $sort_done (i32.eq (local.get $classes) (local.get $n)))
        (local.set $k (i32.shl (local.get $k) (i32.const 1)))
        (br $dbl_lp)
      )
    )

    ;; Derive BWT[i] = T[(SA[i] + n - 1) & (n - 1)]
    (local.set $i (i32.const 0))
    (block $bwt_done
      (loop $bwt_lp
        (br_if $bwt_done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $sa_i (i32.load (i32.add (global.get $SA_OFF) (i32.shl (local.get $i) (i32.const 2)))))
        (i32.store8 (i32.add (global.get $BWT_OFF) (local.get $i))
          (i32.load8_u (i32.add (global.get $TEXT_OFF)
            (i32.and (i32.sub (local.get $sa_i) (i32.const 1)) (i32.sub (local.get $n) (i32.const 1))))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $bwt_lp)
      )
    )
  )

  ;; ==========================================================================
  ;; 3. In-place Heapsort of WasmGC `$phi_arr` by `key_pos` ascending
  ;; ==========================================================================
  (func $phi_sift_down (param $arr (ref $phi_arr)) (param $root i32) (param $end i32)
    (local $child i32)
    (local $swap i32)
    (local $a (ref $phi_sample))
    (local $b (ref $phi_sample))
    (local $tmp (ref null $phi_sample))

    (block $done
      (loop $lp
        (local.set $child (i32.add (i32.shl (local.get $root) (i32.const 1)) (i32.const 1)))
        (br_if $done (i32.gt_s (local.get $child) (local.get $end)))
        (local.set $swap (local.get $root))

        (local.set $a (ref.as_non_null (array.get $phi_arr (local.get $arr) (local.get $swap))))
        (local.set $b (ref.as_non_null (array.get $phi_arr (local.get $arr) (local.get $child))))
        (if (i32.lt_s (struct.get $phi_sample $key_pos (local.get $a))
                      (struct.get $phi_sample $key_pos (local.get $b)))
          (then (local.set $swap (local.get $child)))
        )

        (if (i32.le_s (i32.add (local.get $child) (i32.const 1)) (local.get $end))
          (then
            (local.set $a (ref.as_non_null (array.get $phi_arr (local.get $arr) (local.get $swap))))
            (local.set $b (ref.as_non_null (array.get $phi_arr (local.get $arr) (i32.add (local.get $child) (i32.const 1)))))
            (if (i32.lt_s (struct.get $phi_sample $key_pos (local.get $a))
                          (struct.get $phi_sample $key_pos (local.get $b)))
              (then (local.set $swap (i32.add (local.get $child) (i32.const 1))))
            )
          )
        )

        (br_if $done (i32.eq (local.get $swap) (local.get $root)))
        (local.set $tmp (array.get $phi_arr (local.get $arr) (local.get $root)))
        (array.set $phi_arr (local.get $arr) (local.get $root) (array.get $phi_arr (local.get $arr) (local.get $swap)))
        (array.set $phi_arr (local.get $arr) (local.get $swap) (local.get $tmp))
        (local.set $root (local.get $swap))
        (br $lp)
      )
    )
  )

  (func $sort_phi_table (param $arr (ref $phi_arr)) (param $len i32)
    (local $start i32)
    (local $end i32)
    (local $tmp (ref null $phi_sample))

    (if (i32.le_s (local.get $len) (i32.const 1)) (then (return)))

    (local.set $start (i32.shr_s (i32.sub (local.get $len) (i32.const 2)) (i32.const 1)))
    (block $heap_done
      (loop $heap_lp
        (br_if $heap_done (i32.lt_s (local.get $start) (i32.const 0)))
        (call $phi_sift_down (local.get $arr) (local.get $start) (i32.sub (local.get $len) (i32.const 1)))
        (local.set $start (i32.sub (local.get $start) (i32.const 1)))
        (br $heap_lp)
      )
    )

    (local.set $end (i32.sub (local.get $len) (i32.const 1)))
    (block $sort_done
      (loop $sort_lp
        (br_if $sort_done (i32.le_s (local.get $end) (i32.const 0)))
        (local.set $tmp (array.get $phi_arr (local.get $arr) (local.get $end)))
        (array.set $phi_arr (local.get $arr) (local.get $end) (array.get $phi_arr (local.get $arr) (i32.const 0)))
        (array.set $phi_arr (local.get $arr) (i32.const 0) (local.get $tmp))
        (local.set $end (i32.sub (local.get $end) (i32.const 1)))
        (call $phi_sift_down (local.get $arr) (i32.const 0) (local.get $end))
        (br $sort_lp)
      )
    )
  )

  ;; ==========================================================================
  ;; 4. Build Complete WasmGC Gagie r-index (RLBWT + Pred BV + Phi-inv Table)
  ;; ==========================================================================
  (func $build_rindex (result (ref $rindex))
    (local $n i32)
    (local $i i32)
    (local $r i32)
    (local $c i32)
    (local $run_start i32)
    (local $run_len i32)
    (local $sa_head i32)
    (local $sa_tail i32)
    (local $c_arr (ref $i32_arr))
    (local $sym_cnt (ref $i32_arr))
    (local $sym_run_cnt (ref $i32_arr))
    (local $sym_run_off (ref $i32_arr))
    (local $sym_run_cur (ref $i32_arr))
    (local $sym_run_ids (ref $i32_arr))
    (local $runs (ref $run_arr))
    (local $bv (ref $pred_arr))
    (local $phi_tbl (ref $phi_arr))
    (local $run_ref (ref $rlbwt_run))
    (local $next_run (ref $rlbwt_run))
    (local $prev_run (ref $rlbwt_run))
    (local $blk i32)
    (local $bit i32)
    (local $old_blk (ref $pred_block))
    (local $cum i32)
    (local $next_sa i32)
    (local $prev_sa i32)
    (local $slot i32)

    (local.set $n (global.get $N))
    (local.set $c_arr (array.new $i32_arr (i32.const 0) (i32.const 9)))
    (local.set $sym_cnt (array.new $i32_arr (i32.const 0) (i32.const 8)))
    (local.set $sym_run_cnt (array.new $i32_arr (i32.const 0) (i32.const 8)))

    ;; First pass over BWT: count runs `r`, alphabet counts, and per-symbol run counts
    (local.set $r (i32.const 0))
    (local.set $i (i32.const 0))
    (block $cnt_done
      (loop $cnt_lp
        (br_if $cnt_done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $c (i32.load8_u (i32.add (global.get $BWT_OFF) (local.get $i))))
        (local.set $run_start (local.get $i))
        (block $r_end
          (loop $r_lp
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br_if $r_end (i32.ge_u (local.get $i) (local.get $n)))
            (br_if $r_end (i32.ne (i32.load8_u (i32.add (global.get $BWT_OFF) (local.get $i))) (local.get $c)))
            (br $r_lp)
          )
        )
        (local.set $run_len (i32.sub (local.get $i) (local.get $run_start)))
        (array.set $i32_arr (local.get $sym_cnt) (local.get $c)
          (i32.add (array.get $i32_arr (local.get $sym_cnt) (local.get $c)) (local.get $run_len)))
        (array.set $i32_arr (local.get $sym_run_cnt) (local.get $c)
          (i32.add (array.get $i32_arr (local.get $sym_run_cnt) (local.get $c)) (i32.const 1)))
        (local.set $r (i32.add (local.get $r) (i32.const 1)))
        (br $cnt_lp)
      )
    )

    ;; Build C[0..8] cumulative alphabet array & per-symbol run offsets
    (local.set $sym_run_off (array.new $i32_arr (i32.const 0) (i32.const 9)))
    (local.set $sym_run_cur (array.new $i32_arr (i32.const 0) (i32.const 9)))
    (local.set $i (i32.const 0))
    (block $c_done
      (loop $c_lp
        (br_if $c_done (i32.ge_u (local.get $i) (i32.const 8)))
        (array.set $i32_arr (local.get $c_arr) (i32.add (local.get $i) (i32.const 1))
          (i32.add (array.get $i32_arr (local.get $c_arr) (local.get $i))
                   (array.get $i32_arr (local.get $sym_cnt) (local.get $i))))
        (array.set $i32_arr (local.get $sym_run_off) (i32.add (local.get $i) (i32.const 1))
          (i32.add (array.get $i32_arr (local.get $sym_run_off) (local.get $i))
                   (array.get $i32_arr (local.get $sym_run_cnt) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $c_lp)
      )
    )
    (array.copy $i32_arr $i32_arr (local.get $sym_run_cur) (i32.const 0) (local.get $sym_run_off) (i32.const 0) (i32.const 9))

    ;; Allocate GC arrays for runs, predecessor bitvector, per-symbol run ids, and Phi-inv table
    (local.set $runs (array.new $run_arr (ref.null $rlbwt_run) (local.get $r)))
    (local.set $sym_run_ids (array.new $i32_arr (i32.const 0) (local.get $r)))
    (local.set $bv (array.new $pred_arr (ref.null $pred_block) (global.get $BV_BLOCKS)))
    (local.set $i (i32.const 0))
    (block $bv_init_done
      (loop $bv_init_lp
        (br_if $bv_init_done (i32.ge_u (local.get $i) (global.get $BV_BLOCKS)))
        (array.set $pred_arr (local.get $bv) (local.get $i)
          (struct.new $pred_block (local.get $i) (i64.const 0) (i32.const 0)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $bv_init_lp)
      )
    )

    ;; Second pass over BWT: populate `$rlbwt_run` GC structs, `$sym_run_ids`, and `$run_bv`
    (array.fill $i32_arr (local.get $sym_cnt) (i32.const 0) (i32.const 0) (i32.const 8))
    (local.set $r (i32.const 0))
    (local.set $i (i32.const 0))
    (block $pop_done
      (loop $pop_lp
        (br_if $pop_done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $c (i32.load8_u (i32.add (global.get $BWT_OFF) (local.get $i))))
        (local.set $run_start (local.get $i))
        (block $r2_end
          (loop $r2_lp
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br_if $r2_end (i32.ge_u (local.get $i) (local.get $n)))
            (br_if $r2_end (i32.ne (i32.load8_u (i32.add (global.get $BWT_OFF) (local.get $i))) (local.get $c)))
            (br $r2_lp)
          )
        )
        (local.set $run_len (i32.sub (local.get $i) (local.get $run_start)))
        (local.set $sa_head (i32.load (i32.add (global.get $SA_OFF) (i32.shl (local.get $run_start) (i32.const 2)))))
        (local.set $sa_tail (i32.load (i32.add (global.get $SA_OFF) (i32.shl (i32.sub (local.get $i) (i32.const 1)) (i32.const 2)))))

        ;; Allocate $rlbwt_run GC struct with compact i31ref tag
        (local.set $run_ref
          (struct.new $rlbwt_run
            (local.get $r)
            (local.get $c)
            (local.get $run_start)
            (local.get $run_len)
            (local.get $sa_head)
            (local.get $sa_tail)
            (array.get $i32_arr (local.get $sym_cnt) (local.get $c))
            (ref.i31 (i32.or (i32.shl (local.get $c) (i32.const 16)) (local.get $r)))
          )
        )
        (array.set $run_arr (local.get $runs) (local.get $r) (local.get $run_ref))
        (array.set $i32_arr (local.get $sym_cnt) (local.get $c)
          (i32.add (array.get $i32_arr (local.get $sym_cnt) (local.get $c)) (local.get $run_len)))

        ;; Append run index to per-symbol list
        (local.set $slot (array.get $i32_arr (local.get $sym_run_cur) (local.get $c)))
        (array.set $i32_arr (local.get $sym_run_ids) (local.get $slot) (local.get $r))
        (array.set $i32_arr (local.get $sym_run_cur) (local.get $c) (i32.add (local.get $slot) (i32.const 1)))

        ;; Set run-start bit in predecessor bitvector
        (local.set $blk (i32.shr_u (local.get $run_start) (i32.const 6)))
        (local.set $bit (i32.and (local.get $run_start) (i32.const 63)))
        (local.set $old_blk (ref.as_non_null (array.get $pred_arr (local.get $bv) (local.get $blk))))
        (array.set $pred_arr (local.get $bv) (local.get $blk)
          (struct.new $pred_block
            (local.get $blk)
            (i64.or (struct.get $pred_block $mask (local.get $old_blk))
                    (i64.shl (i64.const 1) (i64.extend_i32_u (local.get $bit))))
            (i32.const 0)
          )
        )

        (local.set $r (i32.add (local.get $r) (i32.const 1)))
        (br $pop_lp)
      )
    )

    ;; Compute cumulative rank_base across predecessor bitvector blocks via i64.popcnt
    (local.set $cum (i32.const 0))
    (local.set $i (i32.const 0))
    (block $bv_rk_done
      (loop $bv_rk_lp
        (br_if $bv_rk_done (i32.ge_u (local.get $i) (global.get $BV_BLOCKS)))
        (local.set $old_blk (ref.as_non_null (array.get $pred_arr (local.get $bv) (local.get $i))))
        (array.set $pred_arr (local.get $bv) (local.get $i)
          (struct.new $pred_block (local.get $i) (struct.get $pred_block $mask (local.get $old_blk)) (local.get $cum)))
        (local.set $cum (i32.add (local.get $cum) (i32.wrap_i64 (i64.popcnt (struct.get $pred_block $mask (local.get $old_blk))))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $bv_rk_lp)
      )
    )

    ;; Build and sort Phi-inv table (key_pos = SA_tail[k], next_sa = SA_head[k+1])
    (local.set $phi_tbl (array.new $phi_arr (ref.null $phi_sample) (local.get $r)))
    (local.set $i (i32.const 0))
    (block $phi_done
      (loop $phi_lp
        (br_if $phi_done (i32.ge_u (local.get $i) (local.get $r)))
        (local.set $run_ref (ref.as_non_null (array.get $run_arr (local.get $runs) (local.get $i))))
        (if (i32.lt_u (i32.add (local.get $i) (i32.const 1)) (local.get $r))
          (then
            (local.set $next_run (ref.as_non_null (array.get $run_arr (local.get $runs) (i32.add (local.get $i) (i32.const 1)))))
            (local.set $next_sa (struct.get $rlbwt_run $sa_head (local.get $next_run)))
          )
          (else (local.set $next_sa (i32.const -1)))
        )
        (if (i32.gt_u (local.get $i) (i32.const 0))
          (then
            (local.set $prev_run (ref.as_non_null (array.get $run_arr (local.get $runs) (i32.sub (local.get $i) (i32.const 1)))))
            (local.set $prev_sa (struct.get $rlbwt_run $sa_tail (local.get $prev_run)))
          )
          (else (local.set $prev_sa (i32.const -1)))
        )
        (array.set $phi_arr (local.get $phi_tbl) (local.get $i)
          (struct.new $phi_sample
            (local.get $i)
            (struct.get $rlbwt_run $sa_tail (local.get $run_ref))
            (local.get $next_sa)
            (local.get $prev_sa)
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $phi_lp)
      )
    )
    (call $sort_phi_table (local.get $phi_tbl) (local.get $r))

    (struct.new $rindex
      (i32.const 1)
      (local.get $n)
      (local.get $r)
      (local.get $c_arr)
      (local.get $runs)
      (local.get $bv)
      (local.get $phi_tbl)
      (local.get $sym_run_off)
      (local.get $sym_run_ids)
    )
  )

  ;; ==========================================================================
  ;; 5. RLBWT Predecessor Bitvector O(1) Run Lookup & O(log r_c) rank_c / next_c
  ;; ==========================================================================
  (func $bwt_run_at (param $idx (ref $rindex)) (param $pos i32) (result (ref $rlbwt_run))
    (local $blk_id i32)
    (local $bit i32)
    (local $blk (ref $pred_block))
    (local $mask_le i64)
    (local $run_id i32)

    (local.set $blk_id (i32.shr_u (local.get $pos) (i32.const 6)))
    (local.set $bit (i32.and (local.get $pos) (i32.const 63)))
    (local.set $blk (ref.as_non_null (array.get $pred_arr (struct.get $rindex $run_bv (local.get $idx)) (local.get $blk_id))))
    ;; Low (bit + 1) bits all 1 without shift-by-64 overflow
    (local.set $mask_le (i64.shr_u (i64.const -1) (i64.extend_i32_u (i32.sub (i32.const 63) (local.get $bit)))))
    (local.set $run_id
      (i32.sub
        (i32.add
          (struct.get $pred_block $rank_base (local.get $blk))
          (i32.wrap_i64 (i64.popcnt (i64.and (struct.get $pred_block $mask (local.get $blk)) (local.get $mask_le)))))
        (i32.const 1)))
    (ref.as_non_null (array.get $run_arr (struct.get $rindex $runs (local.get $idx)) (local.get $run_id)))
  )

  ;; Exclusive rank_c(pos) = number of `sym` in BWT[0 .. pos - 1]
  (func $rlbwt_rank (param $idx (ref $rindex)) (param $sym i32) (param $pos i32) (result i32)
    (local $lo i32)
    (local $hi i32)
    (local $mid i32)
    (local $ans i32)
    (local $rid i32)
    (local $run (ref $rlbwt_run))
    (local $rstart i32)
    (local $rlen i32)

    (@metadata.code.branch_hint "\00")
    (if (i32.le_s (local.get $pos) (i32.const 0)) (then (return (i32.const 0))))

    (local.set $lo (array.get $i32_arr (struct.get $rindex $sym_run_off (local.get $idx)) (local.get $sym)))
    (local.set $hi (i32.sub (array.get $i32_arr (struct.get $rindex $sym_run_off (local.get $idx)) (i32.add (local.get $sym) (i32.const 1))) (i32.const 1)))
    (local.set $ans (i32.const -1))

    ;; Binary search for last sym-run with run.start < pos
    (block $bs_done
      (loop $bs_lp
        (br_if $bs_done (i32.gt_s (local.get $lo) (local.get $hi)))
        (local.set $mid (i32.shr_s (i32.add (local.get $lo) (local.get $hi)) (i32.const 1)))
        (local.set $rid (array.get $i32_arr (struct.get $rindex $sym_run_ids (local.get $idx)) (local.get $mid)))
        (local.set $run (ref.as_non_null (array.get $run_arr (struct.get $rindex $runs (local.get $idx)) (local.get $rid))))
        (if (i32.lt_s (struct.get $rlbwt_run $start (local.get $run)) (local.get $pos))
          (then
            (local.set $ans (local.get $rid))
            (local.set $lo (i32.add (local.get $mid) (i32.const 1)))
          )
          (else
            (local.set $hi (i32.sub (local.get $mid) (i32.const 1)))
          )
        )
        (br $bs_lp)
      )
    )

    (@metadata.code.branch_hint "\00")
    (if (i32.lt_s (local.get $ans) (i32.const 0)) (then (return (i32.const 0))))

    (local.set $run (ref.as_non_null (array.get $run_arr (struct.get $rindex $runs (local.get $idx)) (local.get $ans))))
    (local.set $rstart (struct.get $rlbwt_run $start (local.get $run)))
    (local.set $rlen (struct.get $rlbwt_run $len (local.get $run)))
    (if (result i32) (i32.ge_s (local.get $pos) (i32.add (local.get $rstart) (local.get $rlen)))
      (then (i32.add (struct.get $rlbwt_run $c_rank_before (local.get $run)) (local.get $rlen)))
      (else (i32.add (struct.get $rlbwt_run $c_rank_before (local.get $run)) (i32.sub (local.get $pos) (local.get $rstart))))
    )
  )

  ;; First sym-run starting strictly after `pos` (for Gagie toe-hold SA[sp] update!)
  (func $first_sym_run_after (param $idx (ref $rindex)) (param $sym i32) (param $pos i32) (result (ref $rlbwt_run))
    (local $lo i32)
    (local $hi i32)
    (local $mid i32)
    (local $ans i32)
    (local $rid i32)
    (local $run (ref $rlbwt_run))

    (local.set $lo (array.get $i32_arr (struct.get $rindex $sym_run_off (local.get $idx)) (local.get $sym)))
    (local.set $hi (i32.sub (array.get $i32_arr (struct.get $rindex $sym_run_off (local.get $idx)) (i32.add (local.get $sym) (i32.const 1))) (i32.const 1)))
    (local.set $ans (local.get $lo))

    (block $bs_done
      (loop $bs_lp
        (br_if $bs_done (i32.gt_s (local.get $lo) (local.get $hi)))
        (local.set $mid (i32.shr_s (i32.add (local.get $lo) (local.get $hi)) (i32.const 1)))
        (local.set $rid (array.get $i32_arr (struct.get $rindex $sym_run_ids (local.get $idx)) (local.get $mid)))
        (local.set $run (ref.as_non_null (array.get $run_arr (struct.get $rindex $runs (local.get $idx)) (local.get $rid))))
        (if (i32.gt_s (struct.get $rlbwt_run $start (local.get $run)) (local.get $pos))
          (then
            (local.set $ans (local.get $rid))
            (local.set $hi (i32.sub (local.get $mid) (i32.const 1)))
          )
          (else
            (local.set $lo (i32.add (local.get $mid) (i32.const 1)))
          )
        )
        (br $bs_lp)
      )
    )
    (ref.as_non_null (array.get $run_arr (struct.get $rindex $runs (local.get $idx)) (local.get $ans)))
  )

  ;; ==========================================================================
  ;; 6. Tail-Recursive Phi-inv Predecessor Binary Search (`return_call_ref`)
  ;; ==========================================================================
  (func $phi_pred_bsearch (type $pred_fn)
    (param $tbl (ref $phi_arr)) (param $key i32) (param $lo i32) (param $hi i32) (result i32)
    (local $mid i32)
    (local $ent (ref $phi_sample))
    (local $fn (ref null $pred_fn))

    (@metadata.code.branch_hint "\00")
    (if (i32.ge_s (local.get $lo) (local.get $hi))
      (then (return (local.get $lo)))
    )

    ;; Upper mid to find largest index with key_pos <= key
    (local.set $mid (i32.shr_s (i32.add (i32.add (local.get $lo) (local.get $hi)) (i32.const 1)) (i32.const 1)))
    (local.set $ent (ref.as_non_null (array.get $phi_arr (local.get $tbl) (local.get $mid))))
    (local.set $fn (table.get $pred_tbl (i32.const 0)))

    (if (i32.le_s (struct.get $phi_sample $key_pos (local.get $ent)) (local.get $key))
      (then
        (return_call_ref $pred_fn
          (local.get $tbl) (local.get $key) (local.get $mid) (local.get $hi)
          (ref.as_non_null (local.get $fn)))
      )
    )
    (return_call_ref $pred_fn
      (local.get $tbl) (local.get $key) (local.get $lo) (i32.sub (local.get $mid) (i32.const 1))
      (ref.as_non_null (local.get $fn)))
  )

  (func $phi_inv (param $idx (ref $rindex)) (param $j i32) (result i32)
    (local $tbl (ref $phi_arr))
    (local $p_idx i32)
    (local $ent (ref $phi_sample))
    (local $fn (ref null $pred_fn))

    (local.set $tbl (struct.get $rindex $phi_inv_tbl (local.get $idx)))
    (local.set $fn (table.get $pred_tbl (i32.const 0)))
    (block $null_fn
      (local.set $p_idx
        (call_ref $pred_fn
          (local.get $tbl)
          (local.get $j)
          (i32.const 0)
          (i32.sub (struct.get $rindex $num_runs (local.get $idx)) (i32.const 1))
          (ref.as_non_null (br_on_null $null_fn (local.get $fn)))))
      (local.set $ent (ref.as_non_null (array.get $phi_arr (local.get $tbl) (local.get $p_idx))))
      (return (i32.add
        (struct.get $phi_sample $next_sa (local.get $ent))
        (i32.sub (local.get $j) (struct.get $phi_sample $key_pos (local.get $ent)))))
    )
    (unreachable)
  )

  ;; ==========================================================================
  ;; 7. Relaxed-SIMD 16-Byte Flanking Context Scorer (100% deterministic)
  ;;    Uses i8x16.relaxed_swizzle (indices & 15), i8x16.relaxed_laneselect,
  ;;    i32x4.relaxed_laneselect, and i32x4.relaxed_dot_i8x16_i7x16_add_s
  ;;    with non-negative i7 weights (1..61) so V8 and Wasmtime are bit-exact!
  ;; ==========================================================================
  (func $score_occ_relaxed_simd (param $occ i32) (param $plen i32) (result i32)
    (local $start i32)
    (local $raw v128)
    (local $lut v128)
    (local $wts v128)
    (local $mapped v128)
    (local $eq_mask v128)
    (local $boosted v128)
    (local $dot v128)
    (local $sel32 v128)
    (local $cmp32 v128)

    (local.set $start (select (i32.sub (global.get $N) (i32.const 16)) (local.get $occ)
      (i32.gt_u (i32.add (local.get $occ) (i32.const 16)) (global.get $N))))
    (local.set $raw (v128.and (v128.load (i32.add (global.get $TEXT_OFF) (local.get $start))) (i8x16.splat (i32.const 15))))
    (local.set $lut (v128.load (global.get $SIMD_LUT_OFF)))
    (local.set $wts (v128.load (i32.add (global.get $SIMD_LUT_OFF) (i32.const 16))))

    ;; Map 16 symbols through 16-byte nucleotide weight LUT (all indices guaranteed 0..15)
    (local.set $mapped (i8x16.relaxed_swizzle (local.get $lut) (local.get $raw)))

    ;; Boost G/C bases (symbol == 2 or 3 -> exact boolean mask all-0s/all-1s)
    (local.set $eq_mask (v128.or (i8x16.eq (local.get $raw) (i8x16.splat (i32.const 2)))
                                 (i8x16.eq (local.get $raw) (i8x16.splat (i32.const 3)))))
    (local.set $boosted (i8x16.relaxed_laneselect
      (i8x16.add (local.get $mapped) (i8x16.splat (i32.const 4)))
      (local.get $mapped)
      (local.get $eq_mask)))

    ;; 4-lane i32 dot product of 16 signed bytes x 16 positive i7 weights + base accumulator
    (local.set $dot (i32x4.relaxed_dot_i8x16_i7x16_add_s
      (local.get $boosted)
      (local.get $wts)
      (i32x4.splat (local.get $plen))))

    ;; Lane-wise select with exact comparison mask
    (local.set $cmp32 (i32x4.gt_s (local.get $dot) (i32x4.splat (i32.const 200))))
    (local.set $sel32 (i32x4.relaxed_laneselect
      (i32x4.add (local.get $dot) (i32x4.splat (i32.const 17)))
      (local.get $dot)
      (local.get $cmp32)))

    (i32.xor
      (i32.add (i32x4.extract_lane 0 (local.get $sel32)) (i32x4.extract_lane 1 (local.get $sel32)))
      (i32.add (i32x4.extract_lane 2 (local.get $sel32)) (i32x4.extract_lane 3 (local.get $sel32))))
  )

  ;; ==========================================================================
  ;; 8. Tail-Recursive Backward Search (`return_call`) with Gagie Toe-Hold
  ;; ==========================================================================
  (func $backward_step_tail
    (param $idx (ref $rindex)) (param $qid i32) (param $pat_off i32) (param $step i32)
    (param $sp i32) (param $ep i32) (param $sa_sp i32)
    (result (ref $query_res))
    (local $c i32)
    (local $base_c i32)
    (local $new_sp i32)
    (local $new_ep i32)
    (local $r_sp (ref $rlbwt_run))
    (local $u_run (ref $rlbwt_run))
    (local $new_sa_sp i32)
    (local $tag_val i32)

    ;; Base case: processed entire pattern right-to-left
    (@metadata.code.branch_hint "\00")
    (if (i32.lt_s (local.get $step) (i32.const 0))
      (then
        (return (struct.new $query_res
          (local.get $qid) (local.get $sp) (local.get $ep) (local.get $sa_sp) (i32.const 0)))
      )
    )

    (local.set $c (i32.load8_u (i32.add (local.get $pat_off) (local.get $step))))
    (@metadata.code.branch_hint "\00")
    (if (i32.or (i32.eqz (local.get $c)) (i32.ge_u (local.get $c) (global.get $SIGMA)))
      (then (throw $invalid_symbol (local.get $c)))
    )

    (local.set $base_c (array.get $i32_arr (struct.get $rindex $c_arr (local.get $idx)) (local.get $c)))
    (local.set $new_sp (i32.add (local.get $base_c) (call $rlbwt_rank (local.get $idx) (local.get $c) (local.get $sp))))
    (local.set $new_ep (i32.sub (i32.add (local.get $base_c) (call $rlbwt_rank (local.get $idx) (local.get $c) (i32.add (local.get $ep) (i32.const 1)))) (i32.const 1)))

    (@metadata.code.branch_hint "\00")
    (if (i32.gt_s (local.get $new_sp) (local.get $new_ep))
      (then (throw $pattern_not_found (local.get $qid) (local.get $step)))
    )

    ;; Gagie Toe-Hold Lemma: maintain exact SA[new_sp] using O(r) run-head samples!
    (local.set $r_sp (call $bwt_run_at (local.get $idx) (local.get $sp)))
    ;; Exercise i31.get_u on the compact run tag
    (local.set $tag_val (i32.shr_u (i31.get_u (struct.get $rlbwt_run $tag (local.get $r_sp))) (i32.const 16)))
    (if (i32.eq (local.get $tag_val) (local.get $c))
      (then
        ;; BWT[sp] == c -> SA[LF(sp)] = SA[sp] - 1
        (local.set $new_sa_sp (i32.sub (local.get $sa_sp) (i32.const 1)))
      )
      (else
        ;; First c in BWT[sp..ep] MUST be head of a c-run -> use sampled SA_head!
        (local.set $u_run (call $first_sym_run_after (local.get $idx) (local.get $c) (local.get $sp)))
        (local.set $new_sa_sp (i32.sub (struct.get $rlbwt_run $sa_head (local.get $u_run)) (i32.const 1)))
      )
    )

    ;; Tail-recurse to next character leftward
    (return_call $backward_step_tail
      (local.get $idx)
      (local.get $qid)
      (local.get $pat_off)
      (i32.sub (local.get $step) (i32.const 1))
      (local.get $new_sp)
      (local.get $new_ep)
      (local.get $new_sa_sp))
  )

  ;; ==========================================================================
  ;; 9. Tail-Recursive Phi-inv Occurrence Locator (`return_call_indirect`)
  ;;    Verifies every located occurrence against T[occ..occ+plen-1] and
  ;;    computes relaxed-SIMD flanking context score.
  ;; ==========================================================================
  (func $locate_walk_tail (type $locate_fn)
    (param $idx (ref $rindex)) (param $occ i32) (param $rem i32)
    (param $pat_off i32) (param $plen i32) (param $acc i32) (result i32)
    (local $k i32)
    (local $score i32)
    (local $next_occ i32)

    (@metadata.code.branch_hint "\00")
    (if (i32.le_s (local.get $rem) (i32.const 0))
      (then (return (local.get $acc)))
    )

    ;; Self-check: verify T[occ .. occ + plen - 1] == P[0 .. plen - 1]!
    (local.set $k (i32.const 0))
    (block $chk_done
      (loop $chk_lp
        (br_if $chk_done (i32.ge_u (local.get $k) (local.get $plen)))
        (@metadata.code.branch_hint "\00")
        (if (i32.ne
              (i32.load8_u (i32.add (global.get $TEXT_OFF) (i32.add (local.get $occ) (local.get $k))))
              (i32.load8_u (i32.add (local.get $pat_off) (local.get $k))))
          (then (unreachable))
        )
        (local.set $k (i32.add (local.get $k) (i32.const 1)))
        (br $chk_lp)
      )
    )

    ;; Score flanking 16-byte genomic window via relaxed-SIMD
    (local.set $score (call $score_occ_relaxed_simd (local.get $occ) (local.get $plen)))
    (local.set $acc (i32.mul (i32.xor (local.get $acc) (i32.xor (i32.shl (local.get $occ) (i32.const 7)) (local.get $score))) (global.get $FNV_PRIME)))

    (if (i32.eq (local.get $rem) (i32.const 1))
      (then (return (local.get $acc)))
    )

    ;; Step to next suffix in SA interval via O(log r) Phi-inv(occ) and tail-call!
    (local.set $next_occ (call $phi_inv (local.get $idx) (local.get $occ)))
    (return_call_indirect $locate_tbl (type $locate_fn)
      (local.get $idx)
      (local.get $next_occ)
      (i32.sub (local.get $rem) (i32.const 1))
      (local.get $pat_off)
      (local.get $plen)
      (local.get $acc)
      (i32.const 0))
  )

  ;; Wrapper demonstrating `try_table` + `catch_ref` + `throw_ref` rethrowing
  (func $query_pattern_logged (type $query_fn)
    (param $idx (ref $rindex)) (param $qid i32) (param $pat_off i32) (param $plen i32) (result (ref $query_res))
    (local $ex exnref)
    (local $eqid i32)
    (local $estep i32)
    (local $res (ref $query_res))
    (local $count i32)
    (local $loc_h i32)

    (@metadata.code.branch_hint "\00")
    (if (i32.le_s (local.get $plen) (i32.const 0))
      (then (throw $empty_pattern))
    )

    (block $on_nf_ref (result i32 i32 exnref)
      (try_table (result (ref $query_res)) (catch_ref $pattern_not_found $on_nf_ref)
        (local.set $res
          (call $backward_step_tail
            (local.get $idx)
            (local.get $qid)
            (local.get $pat_off)
            (i32.sub (local.get $plen) (i32.const 1))
            (i32.const 0)
            (i32.sub (struct.get $rindex $n (local.get $idx)) (i32.const 1))
            (i32.sub (struct.get $rindex $n (local.get $idx)) (i32.const 1))
          )
        )
        (local.set $count (i32.add (i32.sub (struct.get $query_res $ep (local.get $res))
                                            (struct.get $query_res $sp (local.get $res))) (i32.const 1)))
        (local.set $loc_h
          (call $locate_walk_tail
            (local.get $idx)
            (struct.get $query_res $sa_sp (local.get $res))
            (local.get $count)
            (local.get $pat_off)
            (local.get $plen)
            (global.get $FNV_OFFSET)))
        (struct.set $query_res $loc_hash (local.get $res) (local.get $loc_h))
        (local.get $res)
      )
      (return)
    )
    ;; Rethrow captured exception reference via throw_ref
    (local.set $ex)
    (local.set $estep)
    (local.set $eqid)
    (throw_ref (local.get $ex))
  )

  ;; ==========================================================================
  ;; 10. Polymorphic WasmGC Inspector (br_on_cast / br_on_cast_fail / ref.test)
  ;; ==========================================================================
  (func $hash_gc_obj (param $o (ref $idx_obj)) (result i32)
    (local $r (ref $rlbwt_run))
    (local $q (ref $query_res))
    (local $p (ref $phi_sample))

    ;; br_on_cast_fail for $rlbwt_run
    (block $not_run (result (ref $idx_obj))
      (local.set $r (br_on_cast_fail $not_run (ref $idx_obj) (ref $rlbwt_run) (local.get $o)))
      (return (i32.xor
        (i32.mul (struct.get $rlbwt_run $sa_head (local.get $r)) (i32.const 31))
        (i31.get_s (struct.get $rlbwt_run $tag (local.get $r)))))
    )
    (drop)

    ;; br_on_cast for $query_res
    (block $after_q
      (block $is_q (result (ref $query_res))
        (drop (br_on_cast $is_q (ref $idx_obj) (ref $query_res) (local.get $o)))
        (br $after_q)
      )
      (local.set $q)
      (return (i32.xor (struct.get $query_res $loc_hash (local.get $q))
                       (i32.add (struct.get $query_res $sp (local.get $q))
                                (struct.get $query_res $ep (local.get $q)))))
    )

    ;; ref.test + ref.cast for $phi_sample
    (if (ref.test (ref $phi_sample) (local.get $o))
      (then
        (local.set $p (ref.cast (ref $phi_sample) (local.get $o)))
        (return (i32.xor (struct.get $phi_sample $key_pos (local.get $p))
                         (struct.get $phi_sample $next_sa (local.get $p))))
      )
    )
    (struct.get $idx_obj $id (local.get $o))
  )

  ;; ==========================================================================
  ;; Exported Benchmark Entry Point (Pure, Idempotent, returns u32 checksum)
  ;; ==========================================================================
  (func (export "benchmark") (result i32)
    (local $idx (ref $rindex))
    (local $q_fn (ref null $query_fn))
    (local $q i32)
    (local $rng i32)
    (local $src_pos i32)
    (local $plen i32)
    (local $res (ref $query_res))
    (local $acc i32)
    (local $err_a i32)
    (local $err_b i32)
    (local $total_occs i32)
    (local $miss_cnt i32)
    (local $bad_cnt i32)
    (local $empty_cnt i32)
    (local $obj_cache (ref $obj_arr))
    (local $cached (ref null $idx_obj))
    (local $sentinel (ref $idx_obj))
    (local $checked (ref $idx_obj))

    ;; 1. Synthesize 8192-byte 16-haplotype pangenome & construct SA + BWT
    (call $build_pangenome)
    (call $build_sa_and_bwt)

    ;; 2. Build WasmGC Gagie r-index (RLBWT + predecessor bitvector + sorted Phi-inv)
    (local.set $idx (call $build_rindex))
    (local.set $q_fn (table.get $query_tbl (i32.const 0)))
    (local.set $obj_cache (array.new $obj_arr (ref.null $idx_obj) (i32.const 32)))
    (local.set $sentinel (struct.new $idx_obj (i32.const -1)))

    (local.set $acc (i32.mul (i32.xor (global.get $FNV_OFFSET) (struct.get $rindex $num_runs (local.get $idx))) (global.get $FNV_PRIME)))

    ;; Fold sample GC run & phi objects via polymorphic inspector
    (local.set $acc (i32.mul (i32.xor (local.get $acc)
      (call $hash_gc_obj (ref.as_non_null (array.get $run_arr (struct.get $rindex $runs (local.get $idx)) (i32.const 0))))) (global.get $FNV_PRIME)))
    (local.set $acc (i32.mul (i32.xor (local.get $acc)
      (call $hash_gc_obj (ref.as_non_null (array.get $phi_arr (struct.get $rindex $phi_inv_tbl (local.get $idx)) (i32.const 0))))) (global.get $FNV_PRIME)))

    ;; 3. Execute 320 locate queries (real substrings + negative mutations + malformed + empty)
    (local.set $rng (i32.const 987654321))
    (local.set $total_occs (i32.const 0))
    (local.set $miss_cnt (i32.const 0))
    (local.set $bad_cnt (i32.const 0))
    (local.set $empty_cnt (i32.const 0))
    (local.set $q (i32.const 0))

    (block $q_done
      (loop $q_lp
        (br_if $q_done (i32.ge_u (local.get $q) (i32.const 320)))

        (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 13))))
        (local.set $rng (i32.xor (local.get $rng) (i32.shr_u (local.get $rng) (i32.const 17))))
        (local.set $rng (i32.xor (local.get $rng) (i32.shl (local.get $rng) (i32.const 5))))

        ;; Extract a realistic 6..15-byte substring from the pangenome
        (local.set $plen (i32.add (i32.rem_u (local.get $rng) (i32.const 10)) (i32.const 6)))
        (local.set $src_pos (i32.rem_u (i32.shr_u (local.get $rng) (i32.const 5)) (i32.sub (global.get $N) (i32.const 20))))
        (memory.copy (global.get $PAT_OFF) (i32.add (global.get $TEXT_OFF) (local.get $src_pos)) (local.get $plen))

        ;; Periodically inject negative / malformed / empty queries to exercise all exception paths!
        (if (i32.eq (i32.rem_u (local.get $q) (i32.const 19)) (i32.const 5))
          (then
            ;; Negative pattern: insert impossible motif (5, 7, 5, 6)
            (i32.store8 (global.get $PAT_OFF) (i32.const 5))
            (i32.store8 (i32.add (global.get $PAT_OFF) (i32.const 1)) (i32.const 7))
            (i32.store8 (i32.add (global.get $PAT_OFF) (i32.const 2)) (i32.const 5))
            (i32.store8 (i32.add (global.get $PAT_OFF) (i32.const 3)) (i32.const 6))
          )
        )
        (if (i32.eq (i32.rem_u (local.get $q) (i32.const 41)) (i32.const 11))
          (then
            ;; Invalid alphabet byte 9 -> throws $invalid_symbol
            (i32.store8 (i32.add (global.get $PAT_OFF) (i32.const 2)) (i32.const 9))
          )
        )
        (if (i32.eq (i32.rem_u (local.get $q) (i32.const 67)) (i32.const 13))
          (then
            ;; Empty pattern -> throws $empty_pattern (caught by catch_all)
            (local.set $plen (i32.const 0))
          )
        )

        (block $after_q
          (block $on_any
            (block $on_bad_sym (result i32)
              (block $on_not_found (result i32 i32)
                (try_table
                  (catch $pattern_not_found $on_not_found)
                  (catch $invalid_symbol $on_bad_sym)
                  (catch_all $on_any)
                  (block $null_qfn
                    (local.set $res
                      (call_ref $query_fn
                        (local.get $idx)
                        (local.get $q)
                        (global.get $PAT_OFF)
                        (local.get $plen)
                        (ref.as_non_null (br_on_null $null_qfn (local.get $q_fn)))))
                    (array.set $obj_arr (local.get $obj_cache) (i32.and (local.get $q) (i32.const 31)) (local.get $res))
                    (local.set $cached (array.get $obj_arr (local.get $obj_cache) (i32.and (local.get $q) (i32.const 31))))
                    (block $has_cached (result (ref $idx_obj))
                      (br_on_non_null $has_cached (local.get $cached))
                      (local.get $sentinel)
                    )
                    (local.set $checked)
                    (if (ref.eq (local.get $checked) (local.get $sentinel))
                      (then (unreachable))
                    )
                    (local.set $total_occs (i32.add (local.get $total_occs)
                      (i32.add (i32.sub (struct.get $query_res $ep (local.get $res))
                                        (struct.get $query_res $sp (local.get $res))) (i32.const 1))))
                    (local.set $acc (i32.mul (i32.xor (local.get $acc) (call $hash_gc_obj (local.get $checked))) (global.get $FNV_PRIME)))
                    (br $after_q)
                  )
                  (unreachable)
                )
                (unreachable)
              )
              ;; Caught $pattern_not_found (qid, step)
              (local.set $err_b)
              (local.set $err_a)
              (local.set $miss_cnt (i32.add (local.get $miss_cnt) (i32.const 1)))
              (local.set $acc (i32.mul (i32.xor (local.get $acc)
                (i32.xor (i32.mul (local.get $err_a) (i32.const 131)) (local.get $err_b))) (global.get $FNV_PRIME)))
              (br $after_q)
            )
            ;; Caught $invalid_symbol (sym)
            (local.set $err_a)
            (local.set $bad_cnt (i32.add (local.get $bad_cnt) (i32.const 1)))
            (local.set $acc (i32.mul (i32.xor (local.get $acc) (i32.add (local.get $err_a) (i32.const 9001))) (global.get $FNV_PRIME)))
            (br $after_q)
          )
          ;; Caught via catch_all ($empty_pattern)
          (local.set $empty_cnt (i32.add (local.get $empty_cnt) (i32.const 1)))
          (local.set $acc (i32.mul (i32.xor (local.get $acc) (i32.const 77773)) (global.get $FNV_PRIME)))
        )

        (local.set $q (i32.add (local.get $q) (i32.const 1)))
        (br $q_lp)
      )
    )

    (local.set $acc (i32.mul (i32.xor (local.get $acc) (local.get $total_occs)) (global.get $FNV_PRIME)))
    (local.set $acc (i32.mul (i32.xor (local.get $acc) (local.get $miss_cnt)) (global.get $FNV_PRIME)))
    (local.set $acc (i32.mul (i32.xor (local.get $acc) (local.get $bad_cnt)) (global.get $FNV_PRIME)))
    (local.set $acc (i32.mul (i32.xor (local.get $acc) (local.get $empty_cnt)) (global.get $FNV_PRIME)))
    (local.get $acc)
  )
)
