;; ============================================================================
;; Handcrafted Wasm 3.0 Succinct BOSS De Bruijn Graph Navigator + Bloom Filter
;; ============================================================================
;; Implements the Bowe-Ono-Sadakane-Shibuya (BOSS, WABI 2012) succinct
;; representation of a DNA De Bruijn graph (k = 10, alphabet {$, A, C, G, T})
;; directly in Wasm 3.0 memory64 with:
;;   - memory64       : 64-bit linear memory addressing for all tables & bitvectors
;;   - extended-const : computed table base constants in global initializers
;;   - bulk-memory    : memory.fill / memory.copy for arena reset & contig/edge moves
;;   - branch-hinting : @metadata.code.branch_hint on hot/cold search & traversal paths
;;
;; Pipeline executed on each idempotent benchmark() invocation:
;;   1. Synthesize multi-contig genomic sequence (repeats, SNP bubbles, junctions)
;;   2. Populate a 65,536-bit memory64 blocked Bloom filter with solid k-mers
;;   3. Extract (k+1)-mer edges with BOSS $-padded dummy chains
;;   4. Co-lexicographically sort & deduplicate edges via 5-pass 8-bit radix sort
;;   5. Construct succinct BOSS tables (W edge array with c- minus flags,
;;      L last-edge bitvector, per-character W_c bitvectors, F cumulative array,
;;      and 64-bit word popcount rank/select acceleration tables)
;;   6. Exhaustively verify forward(backward(v), last_char(v)) == v for ALL nodes
;;   7. Perform graph-wide forward/backward k-mer walks, Bloom membership probes,
;;      out/in-degree profiling, and maximal non-branching unitig extraction.
;; ============================================================================

(module
  ;; 64-bit linear memory: 32 pages (2 MiB) initial, 64 pages (4 MiB) max
  (memory $m i64 32 64)

  ;; Memory64 layout constants computed with Wasm 3.0 extended-const expressions
  (global $GENOME_BASE i64 (i64.const 0x00000))
  (global $BLOOM_BASE  i64 (i64.add (i64.const 0x04000) (i64.mul (i64.const 0) (i64.const 64))))
  (global $EDGES_A     i64 (i64.add (i64.const 0x04000) (i64.mul (i64.const 128) (i64.const 64))))
  (global $EDGES_B     i64 (i64.add (i64.const 0x06000) (i64.mul (i64.const 16384) (i64.const 8))))
  (global $RADIX_CNT   i64 (i64.add (i64.const 0x26000) (i64.mul (i64.const 16384) (i64.const 8))))
  (global $BOSS_W      i64 (i64.add (i64.const 0x46000) (i64.mul (i64.const 64) (i64.const 64))))
  (global $BV_L_WORDS  i64 (i64.add (i64.const 0x47000) (i64.mul (i64.const 256) (i64.const 64))))
  (global $BV_L_RANK   i64 (i64.add (i64.const 0x4B000) (i64.mul (i64.const 32) (i64.const 64))))
  (global $BV_W_WORDS  i64 (i64.add (i64.const 0x4B800) (i64.mul (i64.const 32) (i64.const 64))))
  (global $BV_W_RANK   i64 (i64.add (i64.const 0x4C000) (i64.mul (i64.const 5) (i64.const 2048))))
  (global $BOSS_F      i64 (i64.add (i64.const 0x4E800) (i64.mul (i64.const 5) (i64.const 2048))))
  (global $VISITED     i64 (i64.add (i64.const 0x51000) (i64.const 64)))
  (global $UNITIG_BUF  i64 (i64.add (i64.const 0x51040) (i64.mul (i64.const 256) (i64.const 64))))
  (global $CONTIG_SCR  i64 (i64.add (i64.const 0x55040) (i64.mul (i64.const 256) (i64.const 64))))
  (global $ARENA_END   i64 (i64.add (i64.const 0x59040) (i64.mul (i64.const 256) (i64.const 64))))

  ;; Graph metadata globals (reset every benchmark invocation)
  (global $g_rng       (mut i64) (i64.const 0))
  (global $g_num_edges (mut i32) (i32.const 0))
  (global $g_num_nodes (mut i32) (i32.const 0))
  (global $g_bv_words  (mut i32) (i32.const 0))

  ;; Constants
  (global $K_ORDER     i32 (i32.const 10))
  (global $BV_STRIDE   i64 (i64.const 2048)) ;; 256 u64 words = 16,384 bits per bitvector
  (global $BLOOM_MASK  i64 (i64.const 65535)) ;; 65,536-bit Bloom filter

  ;; --------------------------------------------------------------------------
  ;; SplitMix64 PRNG
  ;; --------------------------------------------------------------------------
  (func $rng_next (result i64)
    (local $z i64)
    (local.set $z (i64.add (global.get $g_rng) (i64.const 0x9e3779b97f4a7c15)))
    (global.set $g_rng (local.get $z))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30))) (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z (i64.mul (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27))) (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31)))
  )

  ;; --------------------------------------------------------------------------
  ;; Memory64 Blocked Bloom Filter (3-hash Kirsh-Mitzenmacher double hashing)
  ;; --------------------------------------------------------------------------
  (func $bloom_hash (param $kmer i64) (result i64)
    (local $h i64)
    (local.set $h (i64.xor (local.get $kmer) (i64.const 0xcbf29ce484222325)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.shr_u (local.get $h) (i64.const 33))) (i64.const 0xff51afd7ed558ccd)))
    (local.set $h (i64.mul (i64.xor (local.get $h) (i64.shr_u (local.get $h) (i64.const 33))) (i64.const 0xc4ceb9fe1a85ec53)))
    (i64.xor (local.get $h) (i64.shr_u (local.get $h) (i64.const 33)))
  )

  (func $bloom_set_bit (param $bit_idx i64)
    (local $byte_off i64)
    (local $mask i32)
    (local.set $byte_off (i64.add (global.get $BLOOM_BASE) (i64.shr_u (local.get $bit_idx) (i64.const 3))))
    (local.set $mask (i32.shl (i32.const 1) (i32.and (i32.wrap_i64 (local.get $bit_idx)) (i32.const 7))))
    (i32.store8 $m (local.get $byte_off) (i32.or (i32.load8_u $m (local.get $byte_off)) (local.get $mask)))
  )

  (func $bloom_test_bit (param $bit_idx i64) (result i32)
    (local $byte_off i64)
    (local $mask i32)
    (local.set $byte_off (i64.add (global.get $BLOOM_BASE) (i64.shr_u (local.get $bit_idx) (i64.const 3))))
    (local.set $mask (i32.shl (i32.const 1) (i32.and (i32.wrap_i64 (local.get $bit_idx)) (i32.const 7))))
    (i32.ne (i32.and (i32.load8_u $m (local.get $byte_off)) (local.get $mask)) (i32.const 0))
  )

  (func $bloom_insert (param $kmer i64)
    (local $h i64)
    (local $h1 i64)
    (local $h2 i64)
    (local.set $h (call $bloom_hash (local.get $kmer)))
    (local.set $h1 (i64.and (local.get $h) (global.get $BLOOM_MASK)))
    (local.set $h2 (i64.or (i64.and (i64.shr_u (local.get $h) (i64.const 17)) (global.get $BLOOM_MASK)) (i64.const 1)))
    (call $bloom_set_bit (local.get $h1))
    (call $bloom_set_bit (i64.and (i64.add (local.get $h1) (local.get $h2)) (global.get $BLOOM_MASK)))
    (call $bloom_set_bit (i64.and (i64.add (local.get $h1) (i64.shl (local.get $h2) (i64.const 1))) (global.get $BLOOM_MASK)))
  )

  (func $bloom_contains (param $kmer i64) (result i32)
    (local $h i64)
    (local $h1 i64)
    (local $h2 i64)
    (local.set $h (call $bloom_hash (local.get $kmer)))
    (local.set $h1 (i64.and (local.get $h) (global.get $BLOOM_MASK)))
    (local.set $h2 (i64.or (i64.and (i64.shr_u (local.get $h) (i64.const 17)) (global.get $BLOOM_MASK)) (i64.const 1)))
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (call $bloom_test_bit (local.get $h1)))
      (then (return (i32.const 0))))
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (call $bloom_test_bit (i64.and (i64.add (local.get $h1) (local.get $h2)) (global.get $BLOOM_MASK))))
      (then (return (i32.const 0))))
    (call $bloom_test_bit (i64.and (i64.add (local.get $h1) (i64.shl (local.get $h2) (i64.const 1))) (global.get $BLOOM_MASK)))
  )

  ;; --------------------------------------------------------------------------
  ;; Succinct Bitvector Primitives (64-bit word popcount + rank1 / select1)
  ;; --------------------------------------------------------------------------
  (func $bv_set_bit (param $words_base i64) (param $pos i32)
    (local $w_addr i64)
    (local $bit i64)
    (local.set $w_addr
      (i64.add
        (local.get $words_base)
        (i64.shl (i64.extend_i32_u (i32.shr_u (local.get $pos) (i32.const 6))) (i64.const 3))))
    (local.set $bit (i64.shl (i64.const 1) (i64.extend_i32_u (i32.and (local.get $pos) (i32.const 63)))))
    (i64.store $m (local.get $w_addr) (i64.or (i64.load $m (local.get $w_addr)) (local.get $bit)))
  )

  ;; Build word-level prefix popcount rank table: rank[w] = popcnt(words[0..w))
  (func $bv_build_rank (param $words_base i64) (param $rank_base i64) (param $num_words i32) (result i32)
    (local $w i32)
    (local $acc i32)
    (local $word i64)
    (local.set $w (i32.const 0))
    (local.set $acc (i32.const 0))
    (block $done
      (loop $lp
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_u (local.get $w) (local.get $num_words)))
        (i32.store $m
          (i64.add (local.get $rank_base) (i64.shl (i64.extend_i32_u (local.get $w)) (i64.const 2)))
          (local.get $acc))
        (local.set $word
          (i64.load $m
            (i64.add (local.get $words_base) (i64.shl (i64.extend_i32_u (local.get $w)) (i64.const 3)))))
        (local.set $acc (i32.add (local.get $acc) (i32.wrap_i64 (i64.popcnt (local.get $word)))))
        (local.set $w (i32.add (local.get $w) (i32.const 1)))
        (br $lp)
      )
    )
    (i32.store $m
      (i64.add (local.get $rank_base) (i64.shl (i64.extend_i32_u (local.get $num_words)) (i64.const 2)))
      (local.get $acc))
    (local.get $acc)
  )

  ;; rank1_excl(pos): number of 1-bits strictly before `pos` (in [0..pos))
  (func $bv_rank1_excl (param $words_base i64) (param $rank_base i64) (param $pos i32) (result i32)
    (local $w i32)
    (local $bit i32)
    (local $base i32)
    (local $word i64)
    (local $mask i64)
    (local.set $w (i32.shr_u (local.get $pos) (i32.const 6)))
    (local.set $bit (i32.and (local.get $pos) (i32.const 63)))
    (local.set $base
      (i32.load $m
        (i64.add (local.get $rank_base) (i64.shl (i64.extend_i32_u (local.get $w)) (i64.const 2)))))
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (local.get $bit))
      (then (return (local.get $base))))
    (local.set $word
      (i64.load $m
        (i64.add (local.get $words_base) (i64.shl (i64.extend_i32_u (local.get $w)) (i64.const 3)))))
    (local.set $mask (i64.sub (i64.shl (i64.const 1) (i64.extend_i32_u (local.get $bit))) (i64.const 1)))
    (i32.add (local.get $base) (i32.wrap_i64 (i64.popcnt (i64.and (local.get $word) (local.get $mask)))))
  )

  ;; select1(k): position of the 0-based k-th 1-bit in the bitvector
  (func $bv_select1 (param $words_base i64) (param $rank_base i64) (param $num_words i32) (param $k i32) (result i32)
    (local $lo i32)
    (local $hi i32)
    (local $mid i32)
    (local $rv i32)
    (local $rem i32)
    (local $word i64)

    ;; Binary search word index w such that rank[w] <= k < rank[w+1]
    (local.set $lo (i32.const 0))
    (local.set $hi (local.get $num_words))
    (block $bs_done
      (loop $bs_lp
        (@metadata.code.branch_hint "\00")
        (br_if $bs_done (i32.ge_u (i32.add (local.get $lo) (i32.const 1)) (local.get $hi)))
        (local.set $mid (i32.add (local.get $lo) (i32.shr_u (i32.sub (local.get $hi) (local.get $lo)) (i32.const 1))))
        (local.set $rv
          (i32.load $m
            (i64.add (local.get $rank_base) (i64.shl (i64.extend_i32_u (local.get $mid)) (i64.const 2)))))
        (if (i32.le_u (local.get $rv) (local.get $k))
          (then (local.set $lo (local.get $mid)))
          (else (local.set $hi (local.get $mid))))
        (br $bs_lp)
      )
    )

    ;; Locate rem-th set bit within 64-bit word $lo via Kernighan clear + ctz
    (local.set $rem
      (i32.sub
        (local.get $k)
        (i32.load $m
          (i64.add (local.get $rank_base) (i64.shl (i64.extend_i32_u (local.get $lo)) (i64.const 2))))))
    (local.set $word
      (i64.load $m
        (i64.add (local.get $words_base) (i64.shl (i64.extend_i32_u (local.get $lo)) (i64.const 3)))))
    (block $bit_done
      (loop $bit_lp
        (@metadata.code.branch_hint "\00")
        (br_if $bit_done (i32.eqz (local.get $rem)))
        (local.set $word (i64.and (local.get $word) (i64.sub (local.get $word) (i64.const 1))))
        (local.set $rem (i32.sub (local.get $rem) (i32.const 1)))
        (br $bit_lp)
      )
    )
    (i32.or (i32.shl (local.get $lo) (i32.const 6)) (i32.wrap_i64 (i64.ctz (local.get $word))))
  )

  ;; --------------------------------------------------------------------------
  ;; Genomic Contig Synthesizer & (k+1)-mer Edge Emitter
  ;; --------------------------------------------------------------------------
  ;; Emits all (src_colex << 3 | out_char) edges from a $-padded contig in $CONTIG_SCR
  ;; of length `contig_len` (excluding k leading $ and 1 trailing $).
  ;; Appends to $EDGES_A starting at $edge_count and inserts k-mers into Bloom filter.
  (func $emit_contig_edges (param $contig_len i32) (param $edge_count i32) (result i32)
    (local $i i32)
    (local $colex i64)
    (local $ch i64)
    (local $key i64)
    (local $total_steps i32)

    ;; Leading $K_ORDER zeroes already precede $CONTIG_SCR+10; start with colex = 0 ($^10)
    (local.set $colex (i64.const 0))
    (local.set $i (i32.const 0))
    (local.set $total_steps (i32.add (local.get $contig_len) (i32.const 1)))

    (block $done
      (loop $lp
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_u (local.get $i) (local.get $total_steps)))
        ;; Next symbol is contig[i] for i < contig_len, or $=0 at i == contig_len
        (@metadata.code.branch_hint "\01")
        (if (i32.lt_u (local.get $i) (local.get $contig_len))
          (then
            (local.set $ch
              (i64.extend_i32_u
                (i32.load8_u $m (i64.add (global.get $CONTIG_SCR) (i64.extend_i32_u (local.get $i)))))))
          (else
            (local.set $ch (i64.const 0))))

        ;; Pack edge key = (colex << 3) | ch (33-bit exact co-lex BOSS row key)
        (local.set $key (i64.or (i64.shl (local.get $colex) (i64.const 3)) (local.get $ch)))
        (i64.store $m
          (i64.add (global.get $EDGES_A) (i64.shl (i64.extend_i32_u (local.get $edge_count)) (i64.const 3)))
          (local.get $key))
        (local.set $edge_count (i32.add (local.get $edge_count) (i32.const 1)))

        ;; Insert every solid k-mer (once window filled, i >= K_ORDER) into Bloom filter
        (@metadata.code.branch_hint "\01")
        (if (i32.ge_u (local.get $i) (global.get $K_ORDER))
          (then (call $bloom_insert (local.get $colex))))

        ;; Advance co-lex k-mer: drop oldest base (low 3 bits), push ch into bits 27..29
        (local.set $colex
          (i64.or
            (i64.shr_u (local.get $colex) (i64.const 3))
            (i64.shl (local.get $ch) (i64.const 27))))

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $edge_count)
  )

  ;; Generate structured genome with 8 contigs sharing repeat blocks, SNP bubbles,
  ;; and branching junctions, then emit all BOSS (k+1)-mer edges into $EDGES_A.
  (func $generate_and_extract_edges (result i32)
    (local $i i32)
    (local $c i32)
    (local $edge_count i32)
    (local $base i32)
    (local $mut_pos i32)
    (local $old_b i32)
    (local $new_b i32)

    ;; 1. Synthesize 3,600 bp backbone genome in $GENOME_BASE with bases in {1..4}
    (local.set $i (i32.const 0))
    (block $g_done
      (loop $g_lp
        (@metadata.code.branch_hint "\00")
        (br_if $g_done (i32.ge_u (local.get $i) (i32.const 3600)))
        (local.set $base (i32.add (i32.and (i32.wrap_i64 (call $rng_next)) (i32.const 3)) (i32.const 1)))
        (i32.store8 $m (i64.add (global.get $GENOME_BASE) (i64.extend_i32_u (local.get $i))) (local.get $base))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $g_lp)
      )
    )

    ;; Plant 3 genuine 64-bp segmental repeat blocks using bulk-memory memory.copy
    ;; (creates authentic in-degree >= 2 and out-degree >= 2 repeat junctions in De Bruijn graph!)
    (memory.copy $m $m
      (i64.add (global.get $GENOME_BASE) (i64.const 1400))
      (i64.add (global.get $GENOME_BASE) (i64.const 420))
      (i64.const 64))
    (memory.copy $m $m
      (i64.add (global.get $GENOME_BASE) (i64.const 2480))
      (i64.add (global.get $GENOME_BASE) (i64.const 860))
      (i64.const 64))
    (memory.copy $m $m
      (i64.add (global.get $GENOME_BASE) (i64.const 3120))
      (i64.add (global.get $GENOME_BASE) (i64.const 420))
      (i64.const 48))

    (local.set $edge_count (i32.const 0))

    ;; 2. Emit primary backbone contig (3,600 bp)
    (memory.copy $m $m (global.get $CONTIG_SCR) (global.get $GENOME_BASE) (i64.const 3600))
    (local.set $edge_count (call $emit_contig_edges (i32.const 3600) (local.get $edge_count)))

    ;; 3. Emit 8 diploid/variant haplotype sub-contigs (480 bp each) with heterozygous SNPs
    ;;    (creates classic De Bruijn SNP bubbles with parallel 10-mer paths!)
    (local.set $c (i32.const 0))
    (block $c_done
      (loop $c_lp
        (@metadata.code.branch_hint "\00")
        (br_if $c_done (i32.ge_u (local.get $c) (i32.const 8)))
        (memory.copy $m $m
          (global.get $CONTIG_SCR)
          (i64.add (global.get $GENOME_BASE) (i64.extend_i32_u (i32.mul (local.get $c) (i32.const 380))))
          (i64.const 480))
        ;; Introduce 3 spaced SNPs inside this variant contig to open clean bubbles
        (local.set $i (i32.const 0))
        (block $m_done
          (loop $m_lp
            (@metadata.code.branch_hint "\00")
            (br_if $m_done (i32.ge_u (local.get $i) (i32.const 3)))
            (local.set $mut_pos (i32.add (i32.const 85) (i32.mul (local.get $i) (i32.const 140))))
            (local.set $old_b
              (i32.load8_u $m (i64.add (global.get $CONTIG_SCR) (i64.extend_i32_u (local.get $mut_pos)))))
            (local.set $new_b (i32.add (i32.and (local.get $old_b) (i32.const 3)) (i32.const 1)))
            (i32.store8 $m (i64.add (global.get $CONTIG_SCR) (i64.extend_i32_u (local.get $mut_pos))) (local.get $new_b))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $m_lp)
          )
        )
        (local.set $edge_count (call $emit_contig_edges (i32.const 480) (local.get $edge_count)))
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (br $c_lp)
      )
    )

    (local.get $edge_count)
  )

  ;; --------------------------------------------------------------------------
  ;; 5-Pass 8-Bit LSD Radix Sort + Deduplication of 33-bit Co-Lex Edge Keys
  ;; --------------------------------------------------------------------------
  (func $radix_sort_and_dedup (param $raw_count i32) (result i32)
    (local $pass i32)
    (local $shift i64)
    (local $src i64)
    (local $dst i64)
    (local $i i32)
    (local $bkt i32)
    (local $cnt_addr i64)
    (local $sum i32)
    (local $cur i32)
    (local $key i64)
    (local $pos i32)
    (local $prev_key i64)
    (local $out_n i32)

    ;; 5 passes covering bits 0..39 (all 33 bits of edge_key)
    (local.set $pass (i32.const 0))
    (block $p_done
      (loop $p_lp
        (@metadata.code.branch_hint "\00")
        (br_if $p_done (i32.ge_u (local.get $pass) (i32.const 5)))
        (local.set $shift (i64.extend_i32_u (i32.shl (local.get $pass) (i32.const 3))))
        (if (i32.eqz (i32.and (local.get $pass) (i32.const 1)))
          (then
            (local.set $src (global.get $EDGES_A))
            (local.set $dst (global.get $EDGES_B)))
          (else
            (local.set $src (global.get $EDGES_B))
            (local.set $dst (global.get $EDGES_A))))

        ;; Zero 256-entry count histogram using bulk-memory memory.fill
        (memory.fill $m (global.get $RADIX_CNT) (i32.const 0) (i64.const 1024))

        ;; Histogram pass
        (local.set $i (i32.const 0))
        (block $h_done
          (loop $h_lp
            (@metadata.code.branch_hint "\00")
            (br_if $h_done (i32.ge_u (local.get $i) (local.get $raw_count)))
            (local.set $key
              (i64.load $m (i64.add (local.get $src) (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 3)))))
            (local.set $bkt (i32.and (i32.wrap_i64 (i64.shr_u (local.get $key) (local.get $shift))) (i32.const 255)))
            (local.set $cnt_addr (i64.add (global.get $RADIX_CNT) (i64.shl (i64.extend_i32_u (local.get $bkt)) (i64.const 2))))
            (i32.store $m (local.get $cnt_addr) (i32.add (i32.load $m (local.get $cnt_addr)) (i32.const 1)))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $h_lp)
          )
        )

        ;; Exclusive prefix sum over 256 buckets
        (local.set $sum (i32.const 0))
        (local.set $bkt (i32.const 0))
        (block $ps_done
          (loop $ps_lp
            (@metadata.code.branch_hint "\00")
            (br_if $ps_done (i32.ge_u (local.get $bkt) (i32.const 256)))
            (local.set $cnt_addr (i64.add (global.get $RADIX_CNT) (i64.shl (i64.extend_i32_u (local.get $bkt)) (i64.const 2))))
            (local.set $cur (i32.load $m (local.get $cnt_addr)))
            (i32.store $m (local.get $cnt_addr) (local.get $sum))
            (local.set $sum (i32.add (local.get $sum) (local.get $cur)))
            (local.set $bkt (i32.add (local.get $bkt) (i32.const 1)))
            (br $ps_lp)
          )
        )

        ;; Scatter pass
        (local.set $i (i32.const 0))
        (block $sc_done
          (loop $sc_lp
            (@metadata.code.branch_hint "\00")
            (br_if $sc_done (i32.ge_u (local.get $i) (local.get $raw_count)))
            (local.set $key
              (i64.load $m (i64.add (local.get $src) (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 3)))))
            (local.set $bkt (i32.and (i32.wrap_i64 (i64.shr_u (local.get $key) (local.get $shift))) (i32.const 255)))
            (local.set $cnt_addr (i64.add (global.get $RADIX_CNT) (i64.shl (i64.extend_i32_u (local.get $bkt)) (i64.const 2))))
            (local.set $pos (i32.load $m (local.get $cnt_addr)))
            (i32.store $m (local.get $cnt_addr) (i32.add (local.get $pos) (i32.const 1)))
            (i64.store $m
              (i64.add (local.get $dst) (i64.shl (i64.extend_i32_u (local.get $pos)) (i64.const 3)))
              (local.get $key))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $sc_lp)
          )
        )

        (local.set $pass (i32.add (local.get $pass) (i32.const 1)))
        (br $p_lp)
      )
    )

    ;; After 5 passes, sorted edges reside in $EDGES_B; deduplicate into $EDGES_A
    (local.set $out_n (i32.const 0))
    (local.set $prev_key (i64.const -1))
    (local.set $i (i32.const 0))
    (block $dd_done
      (loop $dd_lp
        (@metadata.code.branch_hint "\00")
        (br_if $dd_done (i32.ge_u (local.get $i) (local.get $raw_count)))
        (local.set $key
          (i64.load $m (i64.add (global.get $EDGES_B) (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 3)))))
        (@metadata.code.branch_hint "\01")
        (if (i64.ne (local.get $key) (local.get $prev_key))
          (then
            (i64.store $m
              (i64.add (global.get $EDGES_A) (i64.shl (i64.extend_i32_u (local.get $out_n)) (i64.const 3)))
              (local.get $key))
            (local.set $out_n (i32.add (local.get $out_n) (i32.const 1)))
            (local.set $prev_key (local.get $key))
          )
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $dd_lp)
      )
    )

    (local.get $out_n)
  )

  ;; --------------------------------------------------------------------------
  ;; Build Succinct BOSS Tables (W, L, W_1..W_4 bitvectors, rank tables, F[0..5])
  ;; --------------------------------------------------------------------------
  (func $build_boss_tables (param $num_edges i32)
    (local $i i32)
    (local $key i64)
    (local $next_key i64)
    (local $src_node i64)
    (local $next_node i64)
    (local $ch i32)
    (local $dst_node i64)
    (local $last_dst_a i64)
    (local $last_dst_c i64)
    (local $last_dst_g i64)
    (local $last_dst_t i64)
    (local $is_dup_dst i32)
    (local $w_val i32)
    (local $num_words i32)
    (local $c i32)
    (local $f_acc i32)
    (local $cnt_c i32)
    (local $nodes_from_l i32)

    (global.set $g_num_edges (local.get $num_edges))
    (local.set $num_words (i32.shr_u (i32.add (local.get $num_edges) (i32.const 63)) (i32.const 6)))
    (global.set $g_bv_words (local.get $num_words))

    (local.set $last_dst_a (i64.const -1))
    (local.set $last_dst_c (i64.const -1))
    (local.set $last_dst_g (i64.const -1))
    (local.set $last_dst_t (i64.const -1))

    (local.set $i (i32.const 0))
    (block $b_done
      (loop $b_lp
        (@metadata.code.branch_hint "\00")
        (br_if $b_done (i32.ge_u (local.get $i) (local.get $num_edges)))
        (local.set $key
          (i64.load $m (i64.add (global.get $EDGES_A) (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 3)))))
        (local.set $src_node (i64.shr_u (local.get $key) (i64.const 3)))
        (local.set $ch (i32.and (i32.wrap_i64 (local.get $key)) (i32.const 7)))

        ;; Check whether edge i is the LAST outgoing edge of its source node -> bitvector L[i] = 1
        (if (i32.eq (i32.add (local.get $i) (i32.const 1)) (local.get $num_edges))
          (then
            (call $bv_set_bit (global.get $BV_L_WORDS) (local.get $i)))
          (else
            (local.set $next_key
              (i64.load $m (i64.add (global.get $EDGES_A) (i64.shl (i64.extend_i32_u (i32.add (local.get $i) (i32.const 1))) (i64.const 3)))))
            (local.set $next_node (i64.shr_u (local.get $next_key) (i64.const 3)))
            (@metadata.code.branch_hint "\01")
            (if (i64.ne (local.get $src_node) (local.get $next_node))
              (then (call $bv_set_bit (global.get $BV_L_WORDS) (local.get $i))))
          )
        )

        ;; Assign W[i] with BOSS minus-flag (bit 3) when target node repeats an earlier c-edge
        (local.set $is_dup_dst (i32.const 0))
        (@metadata.code.branch_hint "\01")
        (if (i32.ne (local.get $ch) (i32.const 0))
          (then
            (local.set $dst_node
              (i64.or
                (i64.shr_u (local.get $src_node) (i64.const 3))
                (i64.shl (i64.extend_i32_u (local.get $ch)) (i64.const 27))))
            (if (i32.eq (local.get $ch) (i32.const 1))
              (then
                (if (i64.eq (local.get $dst_node) (local.get $last_dst_a))
                  (then (local.set $is_dup_dst (i32.const 1)))
                  (else (local.set $last_dst_a (local.get $dst_node))))))
            (if (i32.eq (local.get $ch) (i32.const 2))
              (then
                (if (i64.eq (local.get $dst_node) (local.get $last_dst_c))
                  (then (local.set $is_dup_dst (i32.const 1)))
                  (else (local.set $last_dst_c (local.get $dst_node))))))
            (if (i32.eq (local.get $ch) (i32.const 3))
              (then
                (if (i64.eq (local.get $dst_node) (local.get $last_dst_g))
                  (then (local.set $is_dup_dst (i32.const 1)))
                  (else (local.set $last_dst_g (local.get $dst_node))))))
            (if (i32.eq (local.get $ch) (i32.const 4))
              (then
                (if (i64.eq (local.get $dst_node) (local.get $last_dst_t))
                  (then (local.set $is_dup_dst (i32.const 1)))
                  (else (local.set $last_dst_t (local.get $dst_node))))))
          )
        )

        (local.set $w_val (i32.or (local.get $ch) (i32.shl (local.get $is_dup_dst) (i32.const 3))))
        (i32.store8 $m (i64.add (global.get $BOSS_W) (i64.extend_i32_u (local.get $i))) (local.get $w_val))

        ;; Set unflagged W_c indicator bitvector for exact O(1) rank & O(log m) select
        (@metadata.code.branch_hint "\01")
        (if (i32.and (i32.ne (local.get $ch) (i32.const 0)) (i32.eqz (local.get $is_dup_dst)))
          (then
            (call $bv_set_bit
              (i64.add (global.get $BV_W_WORDS) (i64.mul (i64.extend_i32_u (local.get $ch)) (global.get $BV_STRIDE)))
              (local.get $i))
          )
        )

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $b_lp)
      )
    )

    ;; Build rank/select prefix popcount tables for L and W_1..W_4, and populate F[0..5]
    (local.set $nodes_from_l (call $bv_build_rank (global.get $BV_L_WORDS) (global.get $BV_L_RANK) (local.get $num_words)))
    (global.set $g_num_nodes (local.get $nodes_from_l))

    ;; F[0] = 0, F[1] = 1 (node 0 is $^k)
    (i32.store $m (global.get $BOSS_F) (i32.const 0))
    (local.set $f_acc (i32.const 1))
    (local.set $c (i32.const 1))
    (block $f_done
      (loop $f_lp
        (@metadata.code.branch_hint "\00")
        (br_if $f_done (i32.gt_u (local.get $c) (i32.const 4)))
        (i32.store $m
          (i64.add (global.get $BOSS_F) (i64.shl (i64.extend_i32_u (local.get $c)) (i64.const 2)))
          (local.get $f_acc))
        (local.set $cnt_c
          (call $bv_build_rank
            (i64.add (global.get $BV_W_WORDS) (i64.mul (i64.extend_i32_u (local.get $c)) (global.get $BV_STRIDE)))
            (i64.add (global.get $BV_W_RANK) (i64.mul (i64.extend_i32_u (local.get $c)) (global.get $BV_STRIDE)))
            (local.get $num_words)))
        (local.set $f_acc (i32.add (local.get $f_acc) (local.get $cnt_c)))
        (local.set $c (i32.add (local.get $c) (i32.const 1)))
        (br $f_lp)
      )
    )
    (i32.store $m (i64.add (global.get $BOSS_F) (i64.const 20)) (local.get $f_acc))

    ;; Strict BOSS invariant check: F[5] MUST equal total node count from L!
    (@metadata.code.branch_hint "\00")
    (if (i32.ne (local.get $f_acc) (local.get $nodes_from_l))
      (then (unreachable)))
  )

  ;; --------------------------------------------------------------------------
  ;; Succinct BOSS Navigation Primitives: last_char, outdegree, indegree,
  ;; forward(node, c), backward(node)
  ;; --------------------------------------------------------------------------

  ;; Last character (0..4) of node_idx using F[0..5]
  (func $boss_last_char (param $node i32) (result i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (local.get $node))
      (then (return (i32.const 0))))
    (if (i32.lt_u (local.get $node) (i32.load $m (i64.add (global.get $BOSS_F) (i64.const 8))))
      (then (return (i32.const 1))))
    (if (i32.lt_u (local.get $node) (i32.load $m (i64.add (global.get $BOSS_F) (i64.const 12))))
      (then (return (i32.const 2))))
    (if (i32.lt_u (local.get $node) (i32.load $m (i64.add (global.get $BOSS_F) (i64.const 16))))
      (then (return (i32.const 3))))
    (i32.const 4)
  )

  ;; Outgoing edge range [start, end] (inclusive) of node_idx via select1(L)
  (func $boss_edge_range (param $node i32) (result i32 i32)
    (local $start i32)
    (local $end i32)
    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (local.get $node))
      (then (local.set $start (i32.const 0)))
      (else
        (local.set $start
          (i32.add
            (call $bv_select1
              (global.get $BV_L_WORDS)
              (global.get $BV_L_RANK)
              (global.get $g_bv_words)
              (i32.sub (local.get $node) (i32.const 1)))
            (i32.const 1)))))
    (local.set $end
      (call $bv_select1
        (global.get $BV_L_WORDS)
        (global.get $BV_L_RANK)
        (global.get $g_bv_words)
        (local.get $node)))
    (local.get $start)
    (local.get $end)
  )

  ;; Count real (non-$) outgoing edges of node_idx, and return the sole real char if outdeg == 1
  (func $boss_real_outdeg (param $node i32) (result i32 i32)
    (local $e i32)
    (local $end i32)
    (local $deg i32)
    (local $sole_ch i32)
    (local $ch i32)
    (call $boss_edge_range (local.get $node))
    (local.set $end)
    (local.set $e)
    (local.set $deg (i32.const 0))
    (local.set $sole_ch (i32.const 0))
    (block $done
      (loop $lp
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.gt_u (local.get $e) (local.get $end)))
        (local.set $ch
          (i32.and
            (i32.load8_u $m (i64.add (global.get $BOSS_W) (i64.extend_i32_u (local.get $e))))
            (i32.const 7)))
        (@metadata.code.branch_hint "\01")
        (if (i32.ne (local.get $ch) (i32.const 0))
          (then
            (local.set $deg (i32.add (local.get $deg) (i32.const 1)))
            (local.set $sole_ch (local.get $ch))))
        (local.set $e (i32.add (local.get $e) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $deg)
    (local.get $sole_ch)
  )

  ;; BOSS forward(node, ch) -> target_node (or -1 if no outgoing ch-edge exists)
  (func $boss_forward (param $node i32) (param $ch i32) (result i32)
    (local $e i32)
    (local $end i32)
    (local $w_byte i32)
    (local $r i32)
    (local $f_c i32)
    (call $boss_edge_range (local.get $node))
    (local.set $end)
    (local.set $e)
    (block $not_found
      (loop $lp
        (@metadata.code.branch_hint "\00")
        (br_if $not_found (i32.gt_u (local.get $e) (local.get $end)))
        (local.set $w_byte (i32.load8_u $m (i64.add (global.get $BOSS_W) (i64.extend_i32_u (local.get $e)))))
        (if (i32.eq (i32.and (local.get $w_byte) (i32.const 7)) (local.get $ch))
          (then
            ;; target = F[ch] + rank_{W==ch}(e + 1) - 1 (exact for both c and c- edges!)
            (local.set $r
              (call $bv_rank1_excl
                (i64.add (global.get $BV_W_WORDS) (i64.mul (i64.extend_i32_u (local.get $ch)) (global.get $BV_STRIDE)))
                (i64.add (global.get $BV_W_RANK) (i64.mul (i64.extend_i32_u (local.get $ch)) (global.get $BV_STRIDE)))
                (i32.add (local.get $e) (i32.const 1))))
            (local.set $f_c
              (i32.load $m (i64.add (global.get $BOSS_F) (i64.shl (i64.extend_i32_u (local.get $ch)) (i64.const 2)))))
            (return (i32.sub (i32.add (local.get $f_c) (local.get $r)) (i32.const 1)))
          )
        )
        (local.set $e (i32.add (local.get $e) (i32.const 1)))
        (br $lp)
      )
    )
    (i32.const -1)
  )

  ;; BOSS backward(node) -> (primary_pred_node, in_degree)
  (func $boss_backward (param $node i32) (result i32 i32)
    (local $ch i32)
    (local $f_c i32)
    (local $r i32)
    (local $e i32)
    (local $pred i32)
    (local $indeg i32)
    (local $scan i32)
    (local $w_byte i32)
    (local $flagged_ch i32)

    (@metadata.code.branch_hint "\00")
    (if (i32.eqz (local.get $node))
      (then
        (i32.const -1)
        (i32.const 0)
        (return)))

    (local.set $ch (call $boss_last_char (local.get $node)))
    (local.set $f_c (i32.load $m (i64.add (global.get $BOSS_F) (i64.shl (i64.extend_i32_u (local.get $ch)) (i64.const 2)))))
    (local.set $r (i32.sub (local.get $node) (local.get $f_c)))

    ;; Primary incoming edge position e = select_{W==ch}(r)
    (local.set $e
      (call $bv_select1
        (i64.add (global.get $BV_W_WORDS) (i64.mul (i64.extend_i32_u (local.get $ch)) (global.get $BV_STRIDE)))
        (i64.add (global.get $BV_W_RANK) (i64.mul (i64.extend_i32_u (local.get $ch)) (global.get $BV_STRIDE)))
        (global.get $g_bv_words)
        (local.get $r)))

    ;; Predecessor node index = rank1_excl(L, e)
    (local.set $pred (call $bv_rank1_excl (global.get $BV_L_WORDS) (global.get $BV_L_RANK) (local.get $e)))
    (local.set $indeg (i32.const 1))

    ;; Count any consecutive c- (flagged) incoming edges sharing destination `node`
    (local.set $flagged_ch (i32.or (local.get $ch) (i32.const 8)))
    (local.set $scan (i32.add (local.get $e) (i32.const 1)))
    (block $scan_done
      (loop $scan_lp
        (@metadata.code.branch_hint "\00")
        (br_if $scan_done (i32.ge_u (local.get $scan) (global.get $g_num_edges)))
        (local.set $w_byte (i32.load8_u $m (i64.add (global.get $BOSS_W) (i64.extend_i32_u (local.get $scan)))))
        (if (i32.eq (local.get $w_byte) (local.get $ch))
          (then (br $scan_done)))
        (@metadata.code.branch_hint "\00")
        (if (i32.eq (local.get $w_byte) (local.get $flagged_ch))
          (then (local.set $indeg (i32.add (local.get $indeg) (i32.const 1)))))
        (local.set $scan (i32.add (local.get $scan) (i32.const 1)))
        (br $scan_lp)
      )
    )

    (local.get $pred)
    (local.get $indeg)
  )

  ;; Reconstruct the k-mer (co-lex packed u64) of `node` by walking backward k steps!
  (func $boss_reconstruct_kmer (param $node i32) (result i64)
    (local $cur i32)
    (local $step i32)
    (local $ch i32)
    (local $colex i64)
    (local $pred i32)
    (local $indeg i32)

    (local.set $cur (local.get $node))
    (local.set $colex (i64.const 0))
    (local.set $step (i32.const 0))
    (block $done
      (loop $lp
        (@metadata.code.branch_hint "\00")
        (br_if $done (i32.ge_u (local.get $step) (global.get $K_ORDER)))
        (local.set $ch (call $boss_last_char (local.get $cur)))
        ;; Place ch at position (K - 1 - step) * 3
        (local.set $colex
          (i64.or
            (local.get $colex)
            (i64.shl
              (i64.extend_i32_u (local.get $ch))
              (i64.extend_i32_u (i32.mul (i32.sub (i32.const 9) (local.get $step)) (i32.const 3))))))
        (@metadata.code.branch_hint "\01")
        (if (i32.ne (local.get $cur) (i32.const 0))
          (then
            (call $boss_backward (local.get $cur))
            (local.set $indeg)
            (local.set $pred)
            (local.set $cur (local.get $pred))))
        (local.set $step (i32.add (local.get $step) (i32.const 1)))
        (br $lp)
      )
    )
    (local.get $colex)
  )

  ;; --------------------------------------------------------------------------
  ;; Graph-Wide Verification, Bloom Probing & Unitig Compaction Engine
  ;; --------------------------------------------------------------------------
  (func $navigate_and_compact (result i64)
    (local $v i32)
    (local $n i32)
    (local $pred i32)
    (local $indeg i32)
    (local $outdeg i32)
    (local $sole_ch i32)
    (local $last_c i32)
    (local $fwd_back i32)
    (local $branch_nodes i64)
    (local $merge_nodes i64)
    (local $bloom_hits i64)
    (local $bloom_fps i64)
    (local $kmer i64)
    (local $acc i64)
    (local $c i32)
    (local $nxt i32)
    (local $cur i32)
    (local $utg_len i32)
    (local $utg_count i64)
    (local $utg_total_len i64)
    (local $nxt_indeg i32)
    (local $nxt_outdeg i32)
    (local $nxt_sole i32)
    (local $tmp_pred i32)

    (local.set $n (global.get $g_num_nodes))
    (local.set $acc (i64.const 0xcbf29ce484222325))
    (local.set $branch_nodes (i64.const 0))
    (local.set $merge_nodes (i64.const 0))
    (local.set $bloom_hits (i64.const 0))
    (local.set $bloom_fps (i64.const 0))

    ;; Phase 1: Exhaustive forward/backward roundtrip verification across ALL nodes 1..n-1
    (local.set $v (i32.const 1))
    (block $v_done
      (loop $v_lp
        (@metadata.code.branch_hint "\00")
        (br_if $v_done (i32.ge_u (local.get $v) (local.get $n)))

        (local.set $last_c (call $boss_last_char (local.get $v)))
        (call $boss_backward (local.get $v))
        (local.set $indeg)
        (local.set $pred)

        ;; Mathematical proof check: forward(backward(v), last_char(v)) MUST equal v!
        (local.set $fwd_back (call $boss_forward (local.get $pred) (local.get $last_c)))
        (@metadata.code.branch_hint "\00")
        (if (i32.ne (local.get $fwd_back) (local.get $v))
          (then (unreachable)))

        (call $boss_real_outdeg (local.get $v))
        (local.set $sole_ch)
        (local.set $outdeg)

        (@metadata.code.branch_hint "\00")
        (if (i32.gt_u (local.get $outdeg) (i32.const 1))
          (then (local.set $branch_nodes (i64.add (local.get $branch_nodes) (i64.const 1)))))
        (@metadata.code.branch_hint "\00")
        (if (i32.gt_u (local.get $indeg) (i32.const 1))
          (then (local.set $merge_nodes (i64.add (local.get $merge_nodes) (i64.const 1)))))

        ;; Every 8th node: reconstruct its k-mer via 10 backward steps and probe the Bloom filter!
        (@metadata.code.branch_hint "\00")
        (if (i32.eqz (i32.and (local.get $v) (i32.const 7)))
          (then
            (local.set $kmer (call $boss_reconstruct_kmer (local.get $v)))
            ;; Only solid k-mers (without leading $ = 0 in low 3 bits) are guaranteed in Bloom filter
            (@metadata.code.branch_hint "\01")
            (if (i64.ne (i64.and (local.get $kmer) (i64.const 7)) (i64.const 0))
              (then
                (if (call $bloom_contains (local.get $kmer))
                  (then (local.set $bloom_hits (i64.add (local.get $bloom_hits) (i64.const 1))))
                  (else (unreachable))) ;; Zero false negatives allowed in Bloom filter!
                ;; Also probe a mutated non-existent k-mer to measure Bloom selectivity
                (if (call $bloom_contains (i64.xor (local.get $kmer) (i64.const 0x15555555)))
                  (then (local.set $bloom_fps (i64.add (local.get $bloom_fps) (i64.const 1)))))
              )
            )
            (local.set $acc
              (i64.xor
                (i64.mul (local.get $acc) (i64.const 0x100000001b3))
                (local.get $kmer)))
          )
        )

        (local.set $acc
          (i64.xor
            (i64.rotl (local.get $acc) (i64.const 7))
            (i64.or
              (i64.shl (i64.extend_i32_u (local.get $pred)) (i64.const 16))
              (i64.extend_i32_u (i32.or (i32.shl (local.get $indeg) (i32.const 8)) (local.get $outdeg))))))

        (local.set $v (i32.add (local.get $v) (i32.const 1)))
        (br $v_lp)
      )
    )

    ;; Phase 2: Maximal Non-Branching Unitig Compaction across the BOSS De Bruijn Graph
    (memory.fill $m (global.get $VISITED) (i32.const 0) (i64.extend_i32_u (local.get $n)))
    (local.set $utg_count (i64.const 0))
    (local.set $utg_total_len (i64.const 0))

    (local.set $v (i32.const 1))
    (block $u_done
      (loop $u_lp
        (@metadata.code.branch_hint "\00")
        (br_if $u_done (i32.ge_u (local.get $v) (local.get $n)))

        (call $boss_backward (local.get $v))
        (local.set $indeg)
        (local.set $pred)
        (call $boss_real_outdeg (local.get $v))
        (local.set $sole_ch)
        (local.set $outdeg)

        ;; Start unitigs from non-1-in-1-out nodes that have at least 1 real outgoing edge
        (@metadata.code.branch_hint "\00")
        (if (i32.and
              (i32.gt_u (local.get $outdeg) (i32.const 0))
              (i32.or (i32.ne (local.get $indeg) (i32.const 1)) (i32.ne (local.get $outdeg) (i32.const 1))))
          (then
            ;; Walk each outgoing character c in 1..4
            (local.set $c (i32.const 1))
            (block $c_done
              (loop $c_lp
                (@metadata.code.branch_hint "\00")
                (br_if $c_done (i32.gt_u (local.get $c) (i32.const 4)))
                (local.set $nxt (call $boss_forward (local.get $v) (local.get $c)))
                (@metadata.code.branch_hint "\00")
                (if (i32.ge_s (local.get $nxt) (i32.const 0))
                  (then
                    (local.set $utg_len (i32.const 1))
                    (i32.store8 $m (global.get $UNITIG_BUF) (local.get $c))
                    (local.set $cur (local.get $nxt))
                    (block $walk_done
                      (loop $walk_lp
                        (i32.store8 $m (i64.add (global.get $VISITED) (i64.extend_i32_u (local.get $cur))) (i32.const 1))
                        (call $boss_backward (local.get $cur))
                        (local.set $nxt_indeg)
                        (local.set $tmp_pred)
                        (call $boss_real_outdeg (local.get $cur))
                        (local.set $nxt_sole)
                        (local.set $nxt_outdeg)
                        ;; Stop unitig walk at branching/merging/terminal node or safety bound
                        (@metadata.code.branch_hint "\00")
                        (br_if $walk_done
                          (i32.or
                            (i32.or (i32.ne (local.get $nxt_indeg) (i32.const 1)) (i32.ne (local.get $nxt_outdeg) (i32.const 1)))
                            (i32.ge_u (local.get $utg_len) (i32.const 4096))))
                        (local.set $nxt (call $boss_forward (local.get $cur) (local.get $nxt_sole)))
                        (@metadata.code.branch_hint "\00")
                        (br_if $walk_done (i32.lt_s (local.get $nxt) (i32.const 0)))
                        (i32.store8 $m
                          (i64.add (global.get $UNITIG_BUF) (i64.extend_i32_u (local.get $utg_len)))
                          (local.get $nxt_sole))
                        (local.set $utg_len (i32.add (local.get $utg_len) (i32.const 1)))
                        (local.set $cur (local.get $nxt))
                        (br $walk_lp)
                      )
                    )
                    (local.set $utg_count (i64.add (local.get $utg_count) (i64.const 1)))
                    (local.set $utg_total_len (i64.add (local.get $utg_total_len) (i64.extend_i32_u (local.get $utg_len))))
                    ;; Mix unitig endpoint & length into accumulator
                    (local.set $acc
                      (i64.xor
                        (i64.mul (local.get $acc) (i64.const 0x9e3779b97f4a7c15))
                        (i64.or
                          (i64.shl (i64.extend_i32_u (local.get $utg_len)) (i64.const 20))
                          (i64.extend_i32_u (local.get $cur)))))
                  )
                )
                (local.set $c (i32.add (local.get $c) (i32.const 1)))
                (br $c_lp)
              )
            )
          )
        )

        (local.set $v (i32.add (local.get $v) (i32.const 1)))
        (br $u_lp)
      )
    )

    ;; Mix graph structural telemetry into final checksum
    (local.set $acc (i64.xor (local.get $acc) (i64.shl (local.get $branch_nodes) (i64.const 44))))
    (local.set $acc (i64.xor (local.get $acc) (i64.shl (local.get $merge_nodes) (i64.const 32))))
    (local.set $acc (i64.xor (local.get $acc) (i64.shl (local.get $utg_count) (i64.const 18))))
    (local.set $acc (i64.xor (local.get $acc) (local.get $utg_total_len)))
    (local.set $acc (i64.xor (i64.rotl (local.get $acc) (i64.const 13)) (i64.shl (local.get $bloom_hits) (i64.const 9))))
    (i64.xor (local.get $acc) (local.get $bloom_fps))
  )

  ;; --------------------------------------------------------------------------
  ;; Pure, Idempotent Benchmark Entry Point
  ;; --------------------------------------------------------------------------
  (func (export "benchmark") (result i64)
    (local $raw_edges i32)
    (local $uniq_edges i32)
    (local $checksum i64)

    ;; Bulk-memory zero-reset of the entire memory64 working arena for 100% idempotency
    (memory.fill $m (i64.const 0) (i32.const 0) (global.get $ARENA_END))
    (global.set $g_rng (i64.const 0xB055_5DB9_2026_1218))
    (global.set $g_num_edges (i32.const 0))
    (global.set $g_num_nodes (i32.const 0))
    (global.set $g_bv_words (i32.const 0))

    ;; 1. Synthesize multi-contig genome + populate Bloom filter + extract (k+1)-mer edges
    (local.set $raw_edges (call $generate_and_extract_edges))

    ;; 2. Co-lexicographically sort & deduplicate all edges via 5-pass radix sort
    (local.set $uniq_edges (call $radix_sort_and_dedup (local.get $raw_edges)))

    ;; 3. Build succinct BOSS W, L, W_1..W_4 bitvectors, rank tables, and F array
    (call $build_boss_tables (local.get $uniq_edges))

    ;; 4. Execute exhaustive forward/backward roundtrip verification, Bloom probing & unitig compaction
    (local.set $checksum (call $navigate_and_compact))

    (i64.xor
      (local.get $checksum)
      (i64.or
        (i64.shl (i64.extend_i32_u (global.get $g_num_nodes)) (i64.const 32))
        (i64.extend_i32_u (global.get $g_num_edges))))
  )
)
