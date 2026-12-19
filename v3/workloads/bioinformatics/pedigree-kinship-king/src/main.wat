(module
  ;; ==========================================================================
  ;; pedigree-kinship-king: Wasm 3.0 KING-robust Biobank Kinship & IBS0 Kernel
  ;;
  ;; Algorithm:
  ;;   Manichaikul et al. (2010) KING-robust kinship estimator & IBS0/IBS2
  ;;   pedigree verifier operating on bit-sliced 2-bit PLINK/KING genotype
  ;;   planes across a 96-individual multi-family admixed biobank cohort
  ;;   (2048 SNPs per sample, 4560 pairwise comparisons + Mendelian trio QC).
  ;;
  ;; Wasm 3.0 features actively exercised:
  ;;   - relaxed-simd     (i8x16.relaxed_laneselect, i32x4.relaxed_laneselect)
  ;;   - simd128          (i8x16.popcnt, i16x8.extadd_pairwise_i8x16_u,
  ;;                       i32x4.extadd_pairwise_i16x8_u, v128 bit-plane ops)
  ;;   - sign-ext         (i32.extend8_s, i32.extend16_s on pedigree metadata)
  ;;   - branch-hinting   (@metadata.code.branch_hint "\01" / "\00" on hot/cold)
  ;;
  ;; Memory layout (2 pages = 131,072 bytes):
  ;;   0x0000..0xBFFF : 96 individuals x 512 bytes
  ;;                    per individual i at base = i * 512:
  ;;                      [base + 0..255]   : lo bit-plane (2048 SNPs)
  ;;                      [base + 256..511] : hi bit-plane (2048 SNPs)
  ;;                    2-bit genotype encoding (hi, lo):
  ;;                      (0,0) = Missing
  ;;                      (0,1) = AA (HomRef)
  ;;                      (1,0) = Aa (Het)
  ;;                      (1,1) = aa (HomAlt)
  ;;   0xC000..0xC0FF : 256-byte SNP QC pass mask (0xFF per byte passing QC,
  ;;                    0x00 per byte failing call-rate / monomorphic filter)
  ;;   0xC100..0xC8FF : 2048-byte ancestral MAF class table (signed i8 deltas)
  ;;   0xD000..0xD2FF : 96 x 8-byte declared pedigree records:
  ;;                      +0: i8 family_id
  ;;                      +1: i8 pop_id (0 or 1, admixed stratification)
  ;;                      +2: i8 father_idx (-1 = founder)
  ;;                      +3: i8 mother_idx (-1 = founder)
  ;;                      +4: i8 role (0=founder,1=F1,2=F2_sib,3=MZ_twin,4=swap)
  ;;                      +5: i8 twin_of (-1 if none)
  ;;                      +6: i16 expected_het_q8 (signed metadata)
  ;;   0xD400..0xD43F : Relationship class histogram (8 x i32)
  ;;   0xD440..0xD47F : Discrepancy & Mendelian QC counters (8 x i32)
  ;;   0xE000..0xE1FF : Scratch crossover mask / per-individual het totals
  ;; ==========================================================================

  (memory (export "memory") 2)

  ;; Constants
  (global $NUM_SAMPLES i32 (i32.const 96))
  (global $STRIDE      i32 (i32.const 512))
  (global $PLANE_BYTES i32 (i32.const 256))
  (global $QC_MASK     i32 (i32.const 49152))  ;; 0xC000
  (global $MAF_TABLE   i32 (i32.const 49408))  ;; 0xC100
  (global $PED_BASE    i32 (i32.const 53248))  ;; 0xD000
  (global $HIST_BASE   i32 (i32.const 54272))  ;; 0xD400
  (global $STAT_BASE   i32 (i32.const 54336))  ;; 0xD440
  (global $HET_TOTALS  i32 (i32.const 57344))  ;; 0xE000

  ;; Deterministic SplitMix64 PRNG state (reset on every benchmark() call)
  (global $rng_state (mut i64) (i64.const 0))

  ;; ==========================================================================
  ;; SplitMix64 PRNG & FNV-1a 64-bit checksum
  ;; ==========================================================================
  (func $next_u64 (result i64)
    (local $z i64)
    (global.set $rng_state
      (i64.add (global.get $rng_state) (i64.const 0x9e3779b97f4a7c15)))
    (local.set $z (global.get $rng_state))
    (local.set $z
      (i64.mul
        (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 30)))
        (i64.const 0xbf58476d1ce4e5b9)))
    (local.set $z
      (i64.mul
        (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 27)))
        (i64.const 0x94d049bb133111eb)))
    (i64.xor (local.get $z) (i64.shr_u (local.get $z) (i64.const 31)))
  )

  (func $fnv_mix (param $h i64) (param $v i64) (result i64)
    (i64.mul
      (i64.xor (local.get $h) (local.get $v))
      (i64.const 1099511628211))
  )

  ;; ==========================================================================
  ;; Horizontal sum of 16 unsigned byte popcounts in a v128 -> i32
  ;; ==========================================================================
  (func $v128_popcnt_sum (param $v v128) (result i32)
    (local $p8 v128)
    (local $p16 v128)
    (local $p32 v128)
    (local.set $p8 (i8x16.popcnt (local.get $v)))
    (local.set $p16 (i16x8.extadd_pairwise_i8x16_u (local.get $p8)))
    (local.set $p32 (i32x4.extadd_pairwise_i16x8_u (local.get $p16)))
    (i32.add
      (i32.add
        (i32x4.extract_lane 0 (local.get $p32))
        (i32x4.extract_lane 1 (local.get $p32)))
      (i32.add
        (i32x4.extract_lane 2 (local.get $p32))
        (i32x4.extract_lane 3 (local.get $p32))))
  )

  ;; ==========================================================================
  ;; Build realistic 12-family biobank pedigree (96 samples = 12 families x 8)
  ;; Family layout (base f*8):
  ;;   +0: Grandparent A (founder, pop = f&1)
  ;;   +1: Grandparent B (founder, pop = f&1)
  ;;   +2: Unrelated spouse C (founder, pop = f&1)
  ;;   +3: Parent 1 (child of +0, +1)
  ;;   +4: Child 1 (child of +3, +2) -> full sib of +5, grandchild of +0/+1
  ;;   +5: Child 2 (child of +3, +2) -> full sib of +4
  ;;   +6: MZ Twin of Child 1 (role=3, twin_of=+4) OR half-sib / sample swap
  ;;   +7: Unrelated founder (pop = (f+1)&1) -> creates population structure
  ;; ==========================================================================
  (func $init_pedigree
    (local $f i32)
    (local $base i32)
    (local $pop i32)
    (local $ptr i32)
    (local.set $f (i32.const 0))
    (loop $fam_loop
      (local.set $base (i32.mul (local.get $f) (i32.const 8)))
      (local.set $pop (i32.and (local.get $f) (i32.const 1)))

      ;; +0: founder GP-A
      (local.set $ptr (i32.add (global.get $PED_BASE) (i32.mul (local.get $base) (i32.const 8))))
      (i32.store8 offset=0 (local.get $ptr) (local.get $f))
      (i32.store8 offset=1 (local.get $ptr) (local.get $pop))
      (i32.store8 offset=2 (local.get $ptr) (i32.const -1))
      (i32.store8 offset=3 (local.get $ptr) (i32.const -1))
      (i32.store8 offset=4 (local.get $ptr) (i32.const 0))
      (i32.store8 offset=5 (local.get $ptr) (i32.const -1))
      (i32.store16 offset=6 (local.get $ptr) (i32.add (i32.const 720) (i32.mul (local.get $pop) (i32.const -32))))

      ;; +1: founder GP-B
      (local.set $ptr (i32.add (local.get $ptr) (i32.const 8)))
      (i32.store8 offset=0 (local.get $ptr) (local.get $f))
      (i32.store8 offset=1 (local.get $ptr) (local.get $pop))
      (i32.store8 offset=2 (local.get $ptr) (i32.const -1))
      (i32.store8 offset=3 (local.get $ptr) (i32.const -1))
      (i32.store8 offset=4 (local.get $ptr) (i32.const 0))
      (i32.store8 offset=5 (local.get $ptr) (i32.const -1))
      (i32.store16 offset=6 (local.get $ptr) (i32.add (i32.const 716) (i32.mul (local.get $pop) (i32.const -28))))

      ;; +2: founder spouse C
      (local.set $ptr (i32.add (local.get $ptr) (i32.const 8)))
      (i32.store8 offset=0 (local.get $ptr) (local.get $f))
      (i32.store8 offset=1 (local.get $ptr) (local.get $pop))
      (i32.store8 offset=2 (local.get $ptr) (i32.const -1))
      (i32.store8 offset=3 (local.get $ptr) (i32.const -1))
      (i32.store8 offset=4 (local.get $ptr) (i32.const 0))
      (i32.store8 offset=5 (local.get $ptr) (i32.const -1))
      (i32.store16 offset=6 (local.get $ptr) (i32.const 710))

      ;; +3: F1 parent (child of +0, +1)
      (local.set $ptr (i32.add (local.get $ptr) (i32.const 8)))
      (i32.store8 offset=0 (local.get $ptr) (local.get $f))
      (i32.store8 offset=1 (local.get $ptr) (local.get $pop))
      (i32.store8 offset=2 (local.get $ptr) (local.get $base))
      (i32.store8 offset=3 (local.get $ptr) (i32.add (local.get $base) (i32.const 1)))
      (i32.store8 offset=4 (local.get $ptr) (i32.const 1))
      (i32.store8 offset=5 (local.get $ptr) (i32.const -1))
      (i32.store16 offset=6 (local.get $ptr) (i32.const 724))

      ;; +4: F2 Child 1 (child of +3, +2)
      (local.set $ptr (i32.add (local.get $ptr) (i32.const 8)))
      (i32.store8 offset=0 (local.get $ptr) (local.get $f))
      (i32.store8 offset=1 (local.get $ptr) (local.get $pop))
      (i32.store8 offset=2 (local.get $ptr) (i32.add (local.get $base) (i32.const 3)))
      (i32.store8 offset=3 (local.get $ptr) (i32.add (local.get $base) (i32.const 2)))
      (i32.store8 offset=4 (local.get $ptr) (i32.const 2))
      (i32.store8 offset=5 (local.get $ptr) (i32.const -1))
      (i32.store16 offset=6 (local.get $ptr) (i32.const 722))

      ;; +5: F2 Child 2 (child of +3, +2)
      (local.set $ptr (i32.add (local.get $ptr) (i32.const 8)))
      (i32.store8 offset=0 (local.get $ptr) (local.get $f))
      (i32.store8 offset=1 (local.get $ptr) (local.get $pop))
      (i32.store8 offset=2 (local.get $ptr) (i32.add (local.get $base) (i32.const 3)))
      (i32.store8 offset=3 (local.get $ptr) (i32.add (local.get $base) (i32.const 2)))
      (i32.store8 offset=4 (local.get $ptr) (i32.const 2))
      (i32.store8 offset=5 (local.get $ptr) (i32.const -1))
      (i32.store16 offset=6 (local.get $ptr) (i32.const 720))

      ;; +6: For even families, MZ twin of +4; for odd families, half-sib (child of +3 and +7)
      (local.set $ptr (i32.add (local.get $ptr) (i32.const 8)))
      (i32.store8 offset=0 (local.get $ptr) (local.get $f))
      (i32.store8 offset=1 (local.get $ptr) (local.get $pop))
      (i32.eqz (i32.and (local.get $f) (i32.const 1)))
      (@metadata.code.branch_hint "\01")
      (if
        (then
          ;; MZ twin of +4
          (i32.store8 offset=2 (local.get $ptr) (i32.add (local.get $base) (i32.const 3)))
          (i32.store8 offset=3 (local.get $ptr) (i32.add (local.get $base) (i32.const 2)))
          (i32.store8 offset=4 (local.get $ptr) (i32.const 3))
          (i32.store8 offset=5 (local.get $ptr) (i32.add (local.get $base) (i32.const 4)))
        )
        (else
          ;; Half-sib of +4 and +5 (shares parent +3, other parent +7)
          (i32.store8 offset=2 (local.get $ptr) (i32.add (local.get $base) (i32.const 3)))
          (i32.store8 offset=3 (local.get $ptr) (i32.add (local.get $base) (i32.const 7)))
          (i32.store8 offset=4 (local.get $ptr) (i32.const 4))
          (i32.store8 offset=5 (local.get $ptr) (i32.const -1))
        )
      )
      (i32.store16 offset=6 (local.get $ptr) (i32.const 718))

      ;; +7: Unrelated founder in opposite subpopulation
      (local.set $ptr (i32.add (local.get $ptr) (i32.const 8)))
      (i32.store8 offset=0 (local.get $ptr) (local.get $f))
      (i32.store8 offset=1 (local.get $ptr) (i32.xor (local.get $pop) (i32.const 1)))
      (i32.store8 offset=2 (local.get $ptr) (i32.const -1))
      (i32.store8 offset=3 (local.get $ptr) (i32.const -1))
      (i32.store8 offset=4 (local.get $ptr) (i32.const 0))
      (i32.store8 offset=5 (local.get $ptr) (i32.const -1))
      (i32.store16 offset=6 (local.get $ptr) (i32.const 690))

      (local.set $f (i32.add (local.get $f) (i32.const 1)))
      (i32.lt_u (local.get $f) (i32.const 12))
      (@metadata.code.branch_hint "\01")
      (br_if $fam_loop)
    )
  )

  ;; ==========================================================================
  ;; Initialize SNP MAF table (2048 SNPs with subpopulation drift delta in i8)
  ;; ==========================================================================
  (func $init_maf_table
    (local $m i32)
    (local $r i64)
    (local $delta i32)
    (local.set $m (i32.const 0))
    (loop $maf_loop
      (local.set $r (call $next_u64))
      ;; Store signed Fst allele-frequency drift in [-24..+24] as i8
      (local.set $delta
        (i32.sub
          (i32.rem_u (i32.wrap_i64 (local.get $r)) (i32.const 49))
          (i32.const 24)))
      (i32.store8 (i32.add (global.get $MAF_TABLE) (local.get $m)) (local.get $delta))
      (local.set $m (i32.add (local.get $m) (i32.const 1)))
      (i32.lt_u (local.get $m) (i32.const 2048))
      (@metadata.code.branch_hint "\01")
      (br_if $maf_loop)
    )
  )

  ;; ==========================================================================
  ;; Synthesize founder genotype bit-planes (2048 SNPs) with population drift
  ;; ==========================================================================
  (func $gen_founder (param $idx i32) (param $pop i32)
    (local $base i32)
    (local $byte_i i32)
    (local $bit i32)
    (local $snp i32)
    (local $lo_byte i32)
    (local $hi_byte i32)
    (local $r i64)
    (local $p_thresh i32)
    (local $delta i32)
    (local $a1 i32)
    (local $a2 i32)
    (local $miss i32)

    (local.set $base (i32.mul (local.get $idx) (global.get $STRIDE)))
    (local.set $byte_i (i32.const 0))
    (loop $byte_loop
      (local.set $lo_byte (i32.const 0))
      (local.set $hi_byte (i32.const 0))
      (local.set $bit (i32.const 0))
      (loop $bit_loop
        (local.set $snp (i32.add (i32.shl (local.get $byte_i) (i32.const 3)) (local.get $bit)))
        ;; Sign-extend i8 population drift delta (exercises sign-ext!)
        (local.set $delta
          (i32.extend8_s (i32.load8_u (i32.add (global.get $MAF_TABLE) (local.get $snp)))))
        ;; Base MAF threshold in [60..195] shifted by +/- delta depending on pop
        (local.set $p_thresh
          (i32.add
            (i32.add (i32.const 76) (i32.and (i32.mul (local.get $snp) (i32.const 37)) (i32.const 127)))
            (select (local.get $delta) (i32.sub (i32.const 0) (local.get $delta)) (local.get $pop))))

        (local.set $r (call $next_u64))
        ;; ~1.5% missing genotype rate
        (local.set $miss (i32.lt_u (i32.and (i32.wrap_i64 (local.get $r)) (i32.const 255)) (i32.const 4)))
        (local.get $miss)
        (@metadata.code.branch_hint "\00")
        (if
          (then
            ;; Missing: hi=0, lo=0 (leave bits 0)
          )
          (else
            ;; Draw two independent alleles under HWE with minor allele freq p_thresh/256
            (local.set $a1
              (i32.lt_u
                (i32.and (i32.wrap_i64 (i64.shr_u (local.get $r) (i64.const 8))) (i32.const 255))
                (local.get $p_thresh)))
            (local.set $a2
              (i32.lt_u
                (i32.and (i32.wrap_i64 (i64.shr_u (local.get $r) (i64.const 16))) (i32.const 255))
                (local.get $p_thresh)))
            ;; Dosage = a1 + a2:
            ;;   0 -> AA -> (hi=0, lo=1)
            ;;   1 -> Aa -> (hi=1, lo=0)
            ;;   2 -> aa -> (hi=1, lo=1)
            (if (i32.eqz (i32.add (local.get $a1) (local.get $a2)))
              (then
                (local.set $lo_byte (i32.or (local.get $lo_byte) (i32.shl (i32.const 1) (local.get $bit))))
              )
              (else
                (local.set $hi_byte (i32.or (local.get $hi_byte) (i32.shl (i32.const 1) (local.get $bit))))
                (if (i32.eq (i32.add (local.get $a1) (local.get $a2)) (i32.const 2))
                  (then
                    (local.set $lo_byte (i32.or (local.get $lo_byte) (i32.shl (i32.const 1) (local.get $bit))))
                  )
                )
              )
            )
          )
        )

        (local.set $bit (i32.add (local.get $bit) (i32.const 1)))
        (i32.lt_u (local.get $bit) (i32.const 8))
        (@metadata.code.branch_hint "\01")
        (br_if $bit_loop)
      )
      (i32.store8 (i32.add (local.get $base) (local.get $byte_i)) (local.get $lo_byte))
      (i32.store8 (i32.add (i32.add (local.get $base) (i32.const 256)) (local.get $byte_i)) (local.get $hi_byte))
      (local.set $byte_i (i32.add (local.get $byte_i) (i32.const 1)))
      (i32.lt_u (local.get $byte_i) (i32.const 256))
      (@metadata.code.branch_hint "\01")
      (br_if $byte_loop)
    )
  )

  ;; ==========================================================================
  ;; Mendelian transmission from (father, mother) -> child using SIMD
  ;; bit-plane operations + i8x16.relaxed_laneselect for crossover blocks!
  ;;
  ;; For each parent, transmitted allele bit at SNP m:
  ;;   - if AA (hi=0, lo=1) -> transmits 0
  ;;   - if aa (hi=1, lo=1) -> transmits 1
  ;;   - if Aa (hi=1, lo=0) -> transmits random meiosis bit (crossover block)
  ;;   - if missing (0,0)   -> transmits 0 and marks child missing if masked
  ;; Child dosage = t_f + t_m:
  ;;   - 0 (AA): hi = 0,          lo = 1
  ;;   - 1 (Aa): hi = 1,          lo = 0
  ;;   - 2 (aa): hi = 1,          lo = 1
  ;;   So for valid sites:
  ;;     c_hi = t_f | t_m
  ;;     c_lo = ~(t_f ^ t_m)
  ;; ==========================================================================
  (func $gen_child (param $child i32) (param $father i32) (param $mother i32)
    (local $c_base i32)
    (local $f_base i32)
    (local $m_base i32)
    (local $off i32)
    (local $f_lo v128) (local $f_hi v128)
    (local $m_lo v128) (local $m_hi v128)
    (local $f_het v128) (local $f_aa v128) (local $f_valid v128)
    (local $m_het v128) (local $m_aa v128) (local $m_valid v128)
    (local $meiosis_f v128) (local $meiosis_m v128)
    (local $xover_mask v128)
    (local $alt_f v128) (local $alt_m v128)
    (local $tf v128) (local $tm v128)
    (local $valid v128)
    (local $c_hi v128) (local $c_lo v128)
    (local $err_mask v128)
    (local $r0 i64) (local $r1 i64)

    (local.set $c_base (i32.mul (local.get $child) (global.get $STRIDE)))
    (local.set $f_base (i32.mul (local.get $father) (global.get $STRIDE)))
    (local.set $m_base (i32.mul (local.get $mother) (global.get $STRIDE)))

    ;; Initial haplotype phase vectors for father & mother
    (local.set $meiosis_f
      (i64x2.replace_lane 1
        (i64x2.splat (call $next_u64))
        (call $next_u64)))
    (local.set $meiosis_m
      (i64x2.replace_lane 1
        (i64x2.splat (call $next_u64))
        (call $next_u64)))

    (local.set $off (i32.const 0))
    (loop $chunk_loop
      (local.set $f_lo (v128.load (i32.add (local.get $f_base) (local.get $off))))
      (local.set $f_hi (v128.load (i32.add (i32.add (local.get $f_base) (i32.const 256)) (local.get $off))))
      (local.set $m_lo (v128.load (i32.add (local.get $m_base) (local.get $off))))
      (local.set $m_hi (v128.load (i32.add (i32.add (local.get $m_base) (i32.const 256)) (local.get $off))))

      ;; Build lane-aligned crossover recombination mask (each lane strictly 0x00 or 0xFF)
      (local.set $r0 (call $next_u64))
      (local.set $xover_mask
        (i8x16.gt_u
          (i64x2.replace_lane 1 (i64x2.splat (local.get $r0)) (call $next_u64))
          (i8x16.splat (i32.const 192))))
      (local.set $alt_f
        (i64x2.replace_lane 1 (i64x2.splat (call $next_u64)) (call $next_u64)))
      (local.set $alt_m
        (i64x2.replace_lane 1 (i64x2.splat (call $next_u64)) (call $next_u64)))

      ;; Wasm 3.0 relaxed_laneselect: switch parental chromosome segments at crossovers
      (local.set $meiosis_f
        (i8x16.relaxed_laneselect (local.get $alt_f) (local.get $meiosis_f) (local.get $xover_mask)))
      (local.set $meiosis_m
        (i8x16.relaxed_laneselect (local.get $alt_m) (local.get $meiosis_m) (local.get $xover_mask)))

      ;; Father transmitted allele: aa | (het & meiosis_f)
      (local.set $f_het (v128.andnot (local.get $f_hi) (local.get $f_lo)))
      (local.set $f_aa (v128.and (local.get $f_hi) (local.get $f_lo)))
      (local.set $f_valid (v128.or (local.get $f_hi) (local.get $f_lo)))
      (local.set $tf (v128.or (local.get $f_aa) (v128.and (local.get $f_het) (local.get $meiosis_f))))

      ;; Mother transmitted allele: aa | (het & meiosis_m)
      (local.set $m_het (v128.andnot (local.get $m_hi) (local.get $m_lo)))
      (local.set $m_aa (v128.and (local.get $m_hi) (local.get $m_lo)))
      (local.set $m_valid (v128.or (local.get $m_hi) (local.get $m_lo)))
      (local.set $tm (v128.or (local.get $m_aa) (v128.and (local.get $m_het) (local.get $meiosis_m))))

      ;; Valid sites where both parents have non-missing genotype
      (local.set $valid (v128.and (local.get $f_valid) (local.get $m_valid)))

      ;; Child planes: c_hi = (tf | tm) & valid, c_lo = (~(tf ^ tm)) & valid
      (local.set $c_hi (v128.and (v128.or (local.get $tf) (local.get $tm)) (local.get $valid)))
      (local.set $c_lo (v128.andnot (local.get $valid) (v128.xor (local.get $tf) (local.get $tm))))

      ;; Inject sparse ~0.4% genotyping error (1 random bit flipped occasionally)
      (local.set $r1 (call $next_u64))
      (i32.eqz (i32.and (i32.wrap_i64 (local.get $r1)) (i32.const 3)))
      (@metadata.code.branch_hint "\00")
      (if
        (then
          (local.set $err_mask
            (v128.and
              (i64x2.replace_lane 1 (i64x2.splat (local.get $r1)) (call $next_u64))
              (v128.and
                (i64x2.replace_lane 1 (i64x2.splat (call $next_u64)) (call $next_u64))
                (v128.and
                  (i64x2.replace_lane 1 (i64x2.splat (call $next_u64)) (call $next_u64))
                  (i64x2.replace_lane 1 (i64x2.splat (call $next_u64)) (call $next_u64))))))
          (local.set $c_lo (v128.xor (local.get $c_lo) (v128.and (local.get $err_mask) (local.get $valid))))
        )
      )

      (v128.store (i32.add (local.get $c_base) (local.get $off)) (local.get $c_lo))
      (v128.store (i32.add (i32.add (local.get $c_base) (i32.const 256)) (local.get $off)) (local.get $c_hi))

      (local.set $off (i32.add (local.get $off) (i32.const 16)))
      (i32.lt_u (local.get $off) (i32.const 256))
      (@metadata.code.branch_hint "\01")
      (br_if $chunk_loop)
    )
  )

  ;; ==========================================================================
  ;; Clone MZ twin with tiny (~0.2%) technical genotyping discordance
  ;; ==========================================================================
  (func $gen_mz_twin (param $dst i32) (param $src i32)
    (local $d_base i32)
    (local $s_base i32)
    (local $off i32)
    (local $lo v128) (local $hi v128) (local $noise v128)
    (local.set $d_base (i32.mul (local.get $dst) (global.get $STRIDE)))
    (local.set $s_base (i32.mul (local.get $src) (global.get $STRIDE)))
    (local.set $off (i32.const 0))
    (loop $twin_loop
      (local.set $lo (v128.load (i32.add (local.get $s_base) (local.get $off))))
      (local.set $hi (v128.load (i32.add (i32.add (local.get $s_base) (i32.const 256)) (local.get $off))))
      ;; Very sparse bit noise (~1 in 512 bits)
      (local.set $noise
        (v128.and
          (v128.and
            (i64x2.replace_lane 1 (i64x2.splat (call $next_u64)) (call $next_u64))
            (i64x2.replace_lane 1 (i64x2.splat (call $next_u64)) (call $next_u64)))
          (v128.and
            (i64x2.replace_lane 1 (i64x2.splat (call $next_u64)) (call $next_u64))
            (i64x2.replace_lane 1 (i64x2.splat (call $next_u64)) (call $next_u64)))))
      (v128.store (i32.add (local.get $d_base) (local.get $off)) (v128.xor (local.get $lo) (local.get $noise)))
      (v128.store (i32.add (i32.add (local.get $d_base) (i32.const 256)) (local.get $off)) (local.get $hi))
      (local.set $off (i32.add (local.get $off) (i32.const 16)))
      (i32.lt_u (local.get $off) (i32.const 256))
      (@metadata.code.branch_hint "\01")
      (br_if $twin_loop)
    )
  )

  ;; ==========================================================================
  ;; Synthesize all 96 cohort genotypes + inject 1 realistic sample swap
  ;; ==========================================================================
  (func $build_cohort
    (local $i i32)
    (local $ptr i32)
    (local $role i32)
    (local $pop i32)
    (local $fa i32)
    (local $mo i32)
    (local $tw i32)
    (local $off i32)
    (local $tmp v128)

    ;; Pass 1: generate founders (role == 0)
    (local.set $i (i32.const 0))
    (loop $p1
      (local.set $ptr (i32.add (global.get $PED_BASE) (i32.mul (local.get $i) (i32.const 8))))
      (local.set $role (i32.load8_u offset=4 (local.get $ptr)))
      (if (i32.eqz (local.get $role))
        (then
          (local.set $pop (i32.load8_u offset=1 (local.get $ptr)))
          (call $gen_founder (local.get $i) (local.get $pop))
        )
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (global.get $NUM_SAMPLES))
      (@metadata.code.branch_hint "\01")
      (br_if $p1)
    )

    ;; Pass 2: generate F1 parents (role == 1)
    (local.set $i (i32.const 0))
    (loop $p2
      (local.set $ptr (i32.add (global.get $PED_BASE) (i32.mul (local.get $i) (i32.const 8))))
      (if (i32.eq (i32.load8_u offset=4 (local.get $ptr)) (i32.const 1))
        (then
          (local.set $fa (i32.extend8_s (i32.load8_u offset=2 (local.get $ptr))))
          (local.set $mo (i32.extend8_s (i32.load8_u offset=3 (local.get $ptr))))
          (call $gen_child (local.get $i) (local.get $fa) (local.get $mo))
        )
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (global.get $NUM_SAMPLES))
      (@metadata.code.branch_hint "\01")
      (br_if $p2)
    )

    ;; Pass 3: generate F2 children & half-sibs (role == 2 or 4)
    (local.set $i (i32.const 0))
    (loop $p3
      (local.set $ptr (i32.add (global.get $PED_BASE) (i32.mul (local.get $i) (i32.const 8))))
      (local.set $role (i32.load8_u offset=4 (local.get $ptr)))
      (if (i32.or (i32.eq (local.get $role) (i32.const 2)) (i32.eq (local.get $role) (i32.const 4)))
        (then
          (local.set $fa (i32.extend8_s (i32.load8_u offset=2 (local.get $ptr))))
          (local.set $mo (i32.extend8_s (i32.load8_u offset=3 (local.get $ptr))))
          (call $gen_child (local.get $i) (local.get $fa) (local.get $mo))
        )
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (global.get $NUM_SAMPLES))
      (@metadata.code.branch_hint "\01")
      (br_if $p3)
    )

    ;; Pass 4: generate MZ twins (role == 3)
    (local.set $i (i32.const 0))
    (loop $p4
      (local.set $ptr (i32.add (global.get $PED_BASE) (i32.mul (local.get $i) (i32.const 8))))
      (if (i32.eq (i32.load8_u offset=4 (local.get $ptr)) (i32.const 3))
        (then
          (local.set $tw (i32.extend8_s (i32.load8_u offset=5 (local.get $ptr))))
          (call $gen_mz_twin (local.get $i) (local.get $tw))
        )
      )
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (i32.lt_u (local.get $i) (global.get $NUM_SAMPLES))
      (@metadata.code.branch_hint "\01")
      (br_if $p4)
    )

    ;; Inject one biobank sample-swap anomaly: swap sample 20 (F2 child) and sample 79 (unrelated)
    (local.set $off (i32.const 0))
    (loop $swap_loop
      (local.set $tmp (v128.load (i32.add (i32.mul (i32.const 20) (i32.const 512)) (local.get $off))))
      (v128.store
        (i32.add (i32.mul (i32.const 20) (i32.const 512)) (local.get $off))
        (v128.load (i32.add (i32.mul (i32.const 79) (i32.const 512)) (local.get $off))))
      (v128.store
        (i32.add (i32.mul (i32.const 79) (i32.const 512)) (local.get $off))
        (local.get $tmp))
      (local.set $off (i32.add (local.get $off) (i32.const 16)))
      (i32.lt_u (local.get $off) (i32.const 512))
      (@metadata.code.branch_hint "\01")
      (br_if $swap_loop)
    )
  )

  ;; ==========================================================================
  ;; SNP-block QC pass: build 256-byte QC mask (0xFF = pass, 0x00 = masked)
  ;; Checks missingness rate & heterozygosity variance per 8-SNP byte block.
  ;; ==========================================================================
  (func $compute_qc_mask (result i32)
    (local $b i32)
    (local $i i32)
    (local $base i32)
    (local $lo i32) (local $hi i32)
    (local $valid_bits i32)
    (local $het_bits i32)
    (local $passed_blocks i32)

    (local.set $passed_blocks (i32.const 0))
    (local.set $b (i32.const 0))
    (loop $blk_loop
      (local.set $valid_bits (i32.const 0))
      (local.set $het_bits (i32.const 0))
      (local.set $i (i32.const 0))
      (loop $ind_loop
        (local.set $base (i32.mul (local.get $i) (global.get $STRIDE)))
        (local.set $lo (i32.load8_u (i32.add (local.get $base) (local.get $b))))
        (local.set $hi (i32.load8_u (i32.add (i32.add (local.get $base) (i32.const 256)) (local.get $b))))
        (local.set $valid_bits (i32.add (local.get $valid_bits) (i32.popcnt (i32.or (local.get $lo) (local.get $hi)))))
        (local.set $het_bits
          (i32.add (local.get $het_bits)
            (i32.popcnt (i32.and (local.get $hi) (i32.xor (local.get $lo) (i32.const 255))))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (i32.lt_u (local.get $i) (global.get $NUM_SAMPLES))
        (@metadata.code.branch_hint "\01")
        (br_if $ind_loop)
      )
      ;; Require >= 92% call rate (>= 706 / 768 valid calls) and non-monomorphic het >= 120
      (if (i32.and
            (i32.ge_u (local.get $valid_bits) (i32.const 706))
            (i32.ge_u (local.get $het_bits) (i32.const 120)))
        (then
          (i32.store8 (i32.add (global.get $QC_MASK) (local.get $b)) (i32.const 255))
          (local.set $passed_blocks (i32.add (local.get $passed_blocks) (i32.const 1)))
        )
        (else
          (i32.store8 (i32.add (global.get $QC_MASK) (local.get $b)) (i32.const 0))
        )
      )
      (local.set $b (i32.add (local.get $b) (i32.const 1)))
      (i32.lt_u (local.get $b) (i32.const 256))
      (@metadata.code.branch_hint "\01")
      (br_if $blk_loop)
    )
    (local.get $passed_blocks)
  )

  ;; ==========================================================================
  ;; Core Wasm 3.0 KING-robust pairwise kinship & IBS0/IBS2 SIMD kernel
  ;;
  ;; Returns packed 64-bit pair summary:
  ;;   bits [0..31]  : phi_q16 (signed Q16.16 KING-robust kinship coefficient)
  ;;   bits [32..47] : ibs0_q16 (unsigned Q16 IBS0 rate)
  ;;   bits [48..63] : ibs2_q16 (unsigned Q16 IBS2 rate)
  ;; ==========================================================================
  (func $king_pair_kernel (param $i i32) (param $j i32) (result i64)
    (local $bi i32) (local $bj i32) (local $off i32)
    (local $ilo v128) (local $ihi v128)
    (local $jlo v128) (local $jhi v128)
    (local $qmask v128) (local $zero v128)
    (local $i_het v128) (local $j_het v128)
    (local $i_hom0 v128) (local $i_hom2 v128)
    (local $j_hom0 v128) (local $j_hom2 v128)
    (local $i_val v128) (local $j_val v128) (local $both_val v128)
    (local $het_both v128) (local $ibs0_v v128) (local $ibs2_v v128)
    (local $hi_val v128) (local $hj_val v128)

    (local $n_het_both i32)
    (local $n_ibs0 i32)
    (local $n_ibs2 i32)
    (local $n_het_i i32)
    (local $n_het_j i32)
    (local $n_valid i32)
    (local $denom i32)
    (local $numer i32)
    (local $phi_q16 i32)
    (local $ibs0_q16 i32)
    (local $ibs2_q16 i32)
    (local $denom_vec v128)
    (local $min_het i32)

    (local.set $bi (i32.mul (local.get $i) (global.get $STRIDE)))
    (local.set $bj (i32.mul (local.get $j) (global.get $STRIDE)))
    (local.set $zero (v128.const i32x4 0 0 0 0))

    (local.set $n_het_both (i32.const 0))
    (local.set $n_ibs0 (i32.const 0))
    (local.set $n_ibs2 (i32.const 0))
    (local.set $n_het_i (i32.const 0))
    (local.set $n_het_j (i32.const 0))
    (local.set $n_valid (i32.const 0))

    (local.set $off (i32.const 0))
    (loop $simd_loop
      ;; Load 128-SNP bit-plane slices for samples i and j
      (local.set $ilo (v128.load (i32.add (local.get $bi) (local.get $off))))
      (local.set $ihi (v128.load (i32.add (i32.add (local.get $bi) (i32.const 256)) (local.get $off))))
      (local.set $jlo (v128.load (i32.add (local.get $bj) (local.get $off))))
      (local.set $jhi (v128.load (i32.add (i32.add (local.get $bj) (i32.const 256)) (local.get $off))))
      ;; Load 16-byte QC lane mask (each byte is 0xFF or 0x00)
      (local.set $qmask (v128.load (i32.add (global.get $QC_MASK) (local.get $off))))

      ;; Apply QC mask via Wasm 3.0 i8x16.relaxed_laneselect (masked lanes -> 0)
      (local.set $ilo (i8x16.relaxed_laneselect (local.get $ilo) (local.get $zero) (local.get $qmask)))
      (local.set $ihi (i8x16.relaxed_laneselect (local.get $ihi) (local.get $zero) (local.get $qmask)))
      (local.set $jlo (i8x16.relaxed_laneselect (local.get $jlo) (local.get $zero) (local.get $qmask)))
      (local.set $jhi (i8x16.relaxed_laneselect (local.get $jhi) (local.get $zero) (local.get $qmask)))

      ;; Decode bit-planes:
      ;;   het  = hi & ~lo
      ;;   hom0 = ~hi & lo  (AA)
      ;;   hom2 = hi & lo   (aa)
      ;;   val  = hi | lo
      (local.set $i_het  (v128.andnot (local.get $ihi) (local.get $ilo)))
      (local.set $j_het  (v128.andnot (local.get $jhi) (local.get $jlo)))
      (local.set $i_hom0 (v128.andnot (local.get $ilo) (local.get $ihi)))
      (local.set $j_hom0 (v128.andnot (local.get $jlo) (local.get $jhi)))
      (local.set $i_hom2 (v128.and (local.get $ihi) (local.get $ilo)))
      (local.set $j_hom2 (v128.and (local.get $jhi) (local.get $jlo)))
      (local.set $i_val  (v128.or (local.get $ihi) (local.get $ilo)))
      (local.set $j_val  (v128.or (local.get $jhi) (local.get $jlo)))
      (local.set $both_val (v128.and (local.get $i_val) (local.get $j_val)))

      ;; Shared het (Aa, Aa)
      (local.set $het_both (v128.and (local.get $i_het) (local.get $j_het)))

      ;; Opposite homozygotes IBS0: (AA_i & aa_j) | (aa_i & AA_j)
      (local.set $ibs0_v
        (v128.or
          (v128.and (local.get $i_hom0) (local.get $j_hom2))
          (v128.and (local.get $i_hom2) (local.get $j_hom0))))

      ;; Identical genotypes IBS2: (AA_i & AA_j) | (aa_i & aa_j) | (Aa_i & Aa_j)
      (local.set $ibs2_v
        (v128.or
          (local.get $het_both)
          (v128.or
            (v128.and (local.get $i_hom0) (local.get $j_hom0))
            (v128.and (local.get $i_hom2) (local.get $j_hom2)))))

      ;; Valid heterozygotes for each sample
      (local.set $hi_val (v128.and (local.get $i_het) (local.get $j_val)))
      (local.set $hj_val (v128.and (local.get $j_het) (local.get $i_val)))

      ;; Accumulate bit popcounts via i8x16.popcnt
      (local.set $n_het_both (i32.add (local.get $n_het_both) (call $v128_popcnt_sum (local.get $het_both))))
      (local.set $n_ibs0     (i32.add (local.get $n_ibs0)     (call $v128_popcnt_sum (local.get $ibs0_v))))
      (local.set $n_ibs2     (i32.add (local.get $n_ibs2)     (call $v128_popcnt_sum (local.get $ibs2_v))))
      (local.set $n_het_i    (i32.add (local.get $n_het_i)    (call $v128_popcnt_sum (local.get $hi_val))))
      (local.set $n_het_j    (i32.add (local.get $n_het_j)    (call $v128_popcnt_sum (local.get $hj_val))))
      (local.set $n_valid    (i32.add (local.get $n_valid)    (call $v128_popcnt_sum (local.get $both_val))))

      (local.set $off (i32.add (local.get $off) (i32.const 16)))
      (i32.lt_u (local.get $off) (i32.const 256))
      (@metadata.code.branch_hint "\01")
      (br_if $simd_loop)
    )

    ;; Guard against degenerate zero-overlap pairs (cold branch)
    (i32.lt_u (local.get $n_valid) (i32.const 64))
    (@metadata.code.branch_hint "\00")
    (if
      (then
        (return (i64.const 0))
      )
    )

    ;; Branchless min(n_het_i, n_het_j) & safe denominator via i32x4.relaxed_laneselect
    (local.set $denom (i32.add (local.get $n_het_i) (local.get $n_het_j)))
    (local.set $denom_vec
      (i32x4.relaxed_laneselect
        (i32x4.splat (local.get $n_het_i))
        (i32x4.splat (local.get $n_het_j))
        (i32x4.lt_s (i32x4.splat (local.get $n_het_i)) (i32x4.splat (local.get $n_het_j)))))
    (local.set $min_het (i32x4.extract_lane 0 (local.get $denom_vec)))

    (i32.le_s (local.get $denom) (i32.const 0))
    (@metadata.code.branch_hint "\00")
    (if
      (then
        (local.set $denom (i32.const 1))
      )
    )

    ;; KING-robust kinship (Q16.16 signed):
    ;;   phi = (N_Aa,Aa - 2 * N_AA,aa) / (N_Aa_i + N_Aa_j)
    ;; Blend with heterogenous-het adjustment when min_het is well-supported
    (local.set $numer (i32.sub (local.get $n_het_both) (i32.shl (local.get $n_ibs0) (i32.const 1))))
    (local.set $phi_q16
      (i32.div_s
        (i32.shl (local.get $numer) (i32.const 16))
        (local.get $denom)))

    ;; Adjust slightly for extreme heterozygosity imbalance (KING-robust between-family correction)
    (i32.gt_s (local.get $min_het) (i32.const 32))
    (@metadata.code.branch_hint "\01")
    (if
      (then
        ;; Add half the difference between symmetric and asymmetric KING-robust formula
        ;; when heterozygosity differs by > 20%
        (if (i32.gt_s (i32.sub (local.get $denom) (i32.shl (local.get $min_het) (i32.const 1)))
                      (i32.shr_s (local.get $min_het) (i32.const 2)))
          (then
            (local.set $phi_q16
              (i32.add
                (i32.shr_s (local.get $phi_q16) (i32.const 1))
                (i32.shr_s
                  (i32.add
                    (i32.div_s (i32.shl (local.get $numer) (i32.const 15)) (local.get $min_het))
                    (i32.sub
                      (i32.const 32768)
                      (i32.div_s (i32.shl (local.get $denom) (i32.const 14)) (local.get $min_het))))
                  (i32.const 1))))
          )
        )
      )
    )

    ;; IBS0 and IBS2 rates in Q16 unsigned [0..65536]
    (local.set $ibs0_q16
      (i32.div_u (i32.shl (local.get $n_ibs0) (i32.const 16)) (local.get $n_valid)))
    (local.set $ibs2_q16
      (i32.div_u (i32.shl (local.get $n_ibs2) (i32.const 16)) (local.get $n_valid)))

    ;; Pack into i64: [ibs2:16][ibs0:16][phi:32]
    (i64.or
      (i64.extend_i32_u (local.get $phi_q16))
      (i64.or
        (i64.shl (i64.extend_i32_u (i32.and (local.get $ibs0_q16) (i32.const 65535))) (i64.const 32))
        (i64.shl (i64.extend_i32_u (i32.and (local.get $ibs2_q16) (i32.const 65535))) (i64.const 48))))
  )

  ;; ==========================================================================
  ;; Classify relationship from KING-robust phi (Q16) and IBS0 (Q16)
  ;;   0 = Unrelated      (phi <= 0.0442  -> 2897)
  ;;   1 = 3rd-degree     (0.0442 < phi <= 0.0884 -> 5793)
  ;;   2 = 2nd-degree     (0.0884 < phi <= 0.177  -> 11600)
  ;;   3 = Full Sibling   (0.177  < phi <= 0.354  -> 23200, IBS0 >= 0.008 -> 524)
  ;;   4 = Parent-Offspr  (0.177  < phi <= 0.354  -> 23200, IBS0 <  0.008 -> 524)
  ;;   5 = MZ Twin / Dup  (phi > 0.354 -> 23200)
  ;; ==========================================================================
  (func $classify_pair (param $phi_q16 i32) (param $ibs0_q16 i32) (result i32)
    ;; Fast path: >90% of biobank pairs are unrelated
    (i32.le_s (local.get $phi_q16) (i32.const 2897))
    (@metadata.code.branch_hint "\01")
    (if
      (then
        (return (i32.const 0))
      )
    )
    ;; Rare path: MZ twin or duplicate sample
    (i32.gt_s (local.get $phi_q16) (i32.const 23200))
    (@metadata.code.branch_hint "\00")
    (if
      (then
        (return (i32.const 5))
      )
    )
    ;; 1st-degree: distinguish PO vs Full Sibling via IBS0
    (i32.gt_s (local.get $phi_q16) (i32.const 11600))
    (@metadata.code.branch_hint "\00")
    (if
      (then
        (i32.lt_u (local.get $ibs0_q16) (i32.const 524))
        (@metadata.code.branch_hint "\00")
        (if
          (then (return (i32.const 4)))
          (else (return (i32.const 3)))
        )
      )
    )
    ;; 2nd-degree
    (if (i32.gt_s (local.get $phi_q16) (i32.const 5793))
      (then (return (i32.const 2)))
    )
    ;; 3rd-degree
    (i32.const 1)
  )

  ;; ==========================================================================
  ;; Check declared pedigree relationship between (i, j):
  ;;   returns 4=PO, 3=FS, 5=MZ, 2=2nd-deg (GP/HS), 0=unrelated
  ;; Uses sign-ext (i32.extend8_s) on parent/twin pointers.
  ;; ==========================================================================
  (func $declared_rel (param $i i32) (param $j i32) (result i32)
    (local $pi i32) (local $pj i32)
    (local $fi i32) (local $mi i32) (local $ti i32)
    (local $fj i32) (local $mj i32) (local $tj i32)
    (local $fam_i i32) (local $fam_j i32)

    (local.set $pi (i32.add (global.get $PED_BASE) (i32.mul (local.get $i) (i32.const 8))))
    (local.set $pj (i32.add (global.get $PED_BASE) (i32.mul (local.get $j) (i32.const 8))))
    (local.set $fam_i (i32.load8_u offset=0 (local.get $pi)))
    (local.set $fam_j (i32.load8_u offset=0 (local.get $pj)))

    ;; Fast reject: different families are declared unrelated
    (i32.ne (local.get $fam_i) (local.get $fam_j))
    (@metadata.code.branch_hint "\01")
    (if (then (return (i32.const 0))))

    (local.set $fi (i32.extend8_s (i32.load8_u offset=2 (local.get $pi))))
    (local.set $mi (i32.extend8_s (i32.load8_u offset=3 (local.get $pi))))
    (local.set $ti (i32.extend8_s (i32.load8_u offset=5 (local.get $pi))))
    (local.set $fj (i32.extend8_s (i32.load8_u offset=2 (local.get $pj))))
    (local.set $mj (i32.extend8_s (i32.load8_u offset=3 (local.get $pj))))
    (local.set $tj (i32.extend8_s (i32.load8_u offset=5 (local.get $pj))))

    ;; MZ twin?
    (if (i32.or (i32.eq (local.get $ti) (local.get $j)) (i32.eq (local.get $tj) (local.get $i)))
      (then (return (i32.const 5))))

    ;; Parent-offspring?
    (if (i32.or
          (i32.or (i32.eq (local.get $fi) (local.get $j)) (i32.eq (local.get $mi) (local.get $j)))
          (i32.or (i32.eq (local.get $fj) (local.get $i)) (i32.eq (local.get $mj) (local.get $i))))
      (then (return (i32.const 4))))

    ;; Full siblings or half siblings?
    (if (i32.and (i32.ge_s (local.get $fi) (i32.const 0)) (i32.ge_s (local.get $fj) (i32.const 0)))
      (then
        (if (i32.and (i32.eq (local.get $fi) (local.get $fj)) (i32.eq (local.get $mi) (local.get $mj)))
          (then (return (i32.const 3))))
        (if (i32.or (i32.eq (local.get $fi) (local.get $fj)) (i32.eq (local.get $mi) (local.get $mj)))
          (then (return (i32.const 2))))
      )
    )

    ;; Grandparent-grandchild check: check parents of father/mother
    (if (i32.ge_s (local.get $fj) (i32.const 0))
      (then
        (local.set $pi (i32.add (global.get $PED_BASE) (i32.mul (local.get $fj) (i32.const 8))))
        (if (i32.or
              (i32.eq (i32.extend8_s (i32.load8_u offset=2 (local.get $pi))) (local.get $i))
              (i32.eq (i32.extend8_s (i32.load8_u offset=3 (local.get $pi))) (local.get $i)))
          (then (return (i32.const 2))))
      )
    )
    (i32.const 0)
  )

  ;; ==========================================================================
  ;; Mendelian Trio Consistency Audit using SIMD bit-planes
  ;; Counts SNPs where child is incompatible with (father, mother):
  ;;   - both parents AA, child has 'a' allele (hi=1)
  ;;   - both parents aa, child has 'A' allele (hom0 or het = ~(hi&lo) & valid)
  ;;   - one parent AA and other aa, child is homozygous (AA or aa)
  ;; ==========================================================================
  (func $audit_mendelian_trios (result i32)
    (local $c i32) (local $ptr i32)
    (local $fa i32) (local $mo i32)
    (local $cb i32) (local $fb i32) (local $mb i32)
    (local $off i32)
    (local $clo v128) (local $chi v128)
    (local $flo v128) (local $fhi v128)
    (local $mlo v128) (local $mhi v128)
    (local $qmask v128) (local $zero v128)
    (local $f_aa0 v128) (local $f_aa2 v128)
    (local $m_aa0 v128) (local $m_aa2 v128)
    (local $c_het v128) (local $c_hom0 v128) (local $c_hom2 v128)
    (local $err1 v128) (local $err2 v128) (local $err3 v128)
    (local $total_err i32)

    (local.set $zero (v128.const i32x4 0 0 0 0))
    (local.set $total_err (i32.const 0))
    (local.set $c (i32.const 0))

    (loop $trio_loop
      (local.set $ptr (i32.add (global.get $PED_BASE) (i32.mul (local.get $c) (i32.const 8))))
      (local.set $fa (i32.extend8_s (i32.load8_u offset=2 (local.get $ptr))))
      (local.set $mo (i32.extend8_s (i32.load8_u offset=3 (local.get $ptr))))

      ;; Only check individuals with both parents declared
      (i32.and (i32.ge_s (local.get $fa) (i32.const 0)) (i32.ge_s (local.get $mo) (i32.const 0)))
      (@metadata.code.branch_hint "\00")
      (if
        (then
          (local.set $cb (i32.mul (local.get $c) (global.get $STRIDE)))
          (local.set $fb (i32.mul (local.get $fa) (global.get $STRIDE)))
          (local.set $mb (i32.mul (local.get $mo) (global.get $STRIDE)))
          (local.set $off (i32.const 0))
          (loop $trio_simd
            (local.set $qmask (v128.load (i32.add (global.get $QC_MASK) (local.get $off))))
            (local.set $clo (i8x16.relaxed_laneselect (v128.load (i32.add (local.get $cb) (local.get $off))) (local.get $zero) (local.get $qmask)))
            (local.set $chi (i8x16.relaxed_laneselect (v128.load (i32.add (i32.add (local.get $cb) (i32.const 256)) (local.get $off))) (local.get $zero) (local.get $qmask)))
            (local.set $flo (i8x16.relaxed_laneselect (v128.load (i32.add (local.get $fb) (local.get $off))) (local.get $zero) (local.get $qmask)))
            (local.set $fhi (i8x16.relaxed_laneselect (v128.load (i32.add (i32.add (local.get $fb) (i32.const 256)) (local.get $off))) (local.get $zero) (local.get $qmask)))
            (local.set $mlo (i8x16.relaxed_laneselect (v128.load (i32.add (local.get $mb) (local.get $off))) (local.get $zero) (local.get $qmask)))
            (local.set $mhi (i8x16.relaxed_laneselect (v128.load (i32.add (i32.add (local.get $mb) (i32.const 256)) (local.get $off))) (local.get $zero) (local.get $qmask)))

            (local.set $f_aa0  (v128.andnot (local.get $flo) (local.get $fhi)))
            (local.set $f_aa2  (v128.and (local.get $fhi) (local.get $flo)))
            (local.set $m_aa0  (v128.andnot (local.get $mlo) (local.get $mhi)))
            (local.set $m_aa2  (v128.and (local.get $mhi) (local.get $mlo)))
            (local.set $c_het  (v128.andnot (local.get $chi) (local.get $clo)))
            (local.set $c_hom0 (v128.andnot (local.get $clo) (local.get $chi)))
            (local.set $c_hom2 (v128.and (local.get $chi) (local.get $clo)))

            ;; Err1: AA x AA -> child is Aa or aa
            (local.set $err1
              (v128.and
                (v128.and (local.get $f_aa0) (local.get $m_aa0))
                (v128.or (local.get $c_het) (local.get $c_hom2))))
            ;; Err2: aa x aa -> child is AA or Aa
            (local.set $err2
              (v128.and
                (v128.and (local.get $f_aa2) (local.get $m_aa2))
                (v128.or (local.get $c_het) (local.get $c_hom0))))
            ;; Err3: AA x aa or aa x AA -> child is AA or aa
            (local.set $err3
              (v128.and
                (v128.or
                  (v128.and (local.get $f_aa0) (local.get $m_aa2))
                  (v128.and (local.get $f_aa2) (local.get $m_aa0)))
                (v128.or (local.get $c_hom0) (local.get $c_hom2))))

            (local.set $total_err
              (i32.add (local.get $total_err)
                (call $v128_popcnt_sum
                  (v128.or (local.get $err1) (v128.or (local.get $err2) (local.get $err3))))))

            (local.set $off (i32.add (local.get $off) (i32.const 16)))
            (i32.lt_u (local.get $off) (i32.const 256))
            (@metadata.code.branch_hint "\01")
            (br_if $trio_simd)
          )
        )
      )
      (local.set $c (i32.add (local.get $c) (i32.const 1)))
      (i32.lt_u (local.get $c) (global.get $NUM_SAMPLES))
      (@metadata.code.branch_hint "\01")
      (br_if $trio_loop)
    )
    (local.get $total_err)
  )

  ;; ==========================================================================
  ;; Exported benchmark(): pure, idempotent, zero imports, returns u64 checksum
  ;; Runs 2 full biobank cohorts (distinct deterministic seeds) -> 9,120 pairs
  ;; ==========================================================================
  (func (export "benchmark") (result i64)
    (local $round i32)
    (local $i i32) (local $j i32)
    (local $packed i64)
    (local $phi i32) (local $ibs0 i32) (local $ibs2 i32)
    (local $inferred i32) (local $declared i32)
    (local $qc_blocks i32)
    (local $mendel_errs i32)
    (local $mismatch_cnt i32)
    (local $cryptic_cnt i32)
    (local $swap_cnt i32)
    (local $phi_sum i64)
    (local $ibs0_sum i64)
    (local $h i64)
    (local $k i32)
    (local $het_meta i32)

    ;; Initialize checksum
    (local.set $h (i64.const 14695981039346656037))

    (local.set $round (i32.const 0))
    (loop $round_loop
      ;; Reset deterministic PRNG state per cohort round
      (global.set $rng_state
        (i64.xor (i64.const 0x6b696e6732303236) (i64.mul (i64.extend_i32_u (local.get $round)) (i64.const 0x9e3779b97f4a7c15))))

      ;; Zero histogram and stats memory
      (local.set $k (i32.const 0))
      (loop $zero_loop
        (i32.store (i32.add (global.get $HIST_BASE) (local.get $k)) (i32.const 0))
        (local.set $k (i32.add (local.get $k) (i32.const 4)))
        (i32.lt_u (local.get $k) (i32.const 128))
        (@metadata.code.branch_hint "\01")
        (br_if $zero_loop)
      )

      ;; Build pedigree, allele frequency drift, 96-sample bit-sliced genotypes, and SNP QC mask
      (call $init_pedigree)
      (call $init_maf_table)
      (call $build_cohort)
      (local.set $qc_blocks (call $compute_qc_mask))
      (local.set $mendel_errs (call $audit_mendelian_trios))

      (local.set $mismatch_cnt (i32.const 0))
      (local.set $cryptic_cnt (i32.const 0))
      (local.set $swap_cnt (i32.const 0))
      (local.set $phi_sum (i64.const 0))
      (local.set $ibs0_sum (i64.const 0))

      ;; All-pairs KING-robust kinship & IBS0 estimation: C(96, 2) = 4,560 pairs
      (local.set $i (i32.const 0))
      (loop $outer_i
        (local.set $j (i32.add (local.get $i) (i32.const 1)))
        (loop $inner_j
          (local.set $packed (call $king_pair_kernel (local.get $i) (local.get $j)))
          (local.set $phi  (i32.wrap_i64 (local.get $packed)))
          (local.set $ibs0 (i32.and (i32.wrap_i64 (i64.shr_u (local.get $packed) (i64.const 32))) (i32.const 65535)))
          (local.set $ibs2 (i32.and (i32.wrap_i64 (i64.shr_u (local.get $packed) (i64.const 48))) (i32.const 65535)))

          (local.set $inferred (call $classify_pair (local.get $phi) (local.get $ibs0)))
          (local.set $declared (call $declared_rel (local.get $i) (local.get $j)))

          ;; Increment relationship class histogram
          (i32.store
            (i32.add (global.get $HIST_BASE) (i32.shl (local.get $inferred) (i32.const 2)))
            (i32.add
              (i32.load (i32.add (global.get $HIST_BASE) (i32.shl (local.get $inferred) (i32.const 2))))
              (i32.const 1)))

          ;; Accumulate signed phi and ibs0 sums
          (local.set $phi_sum (i64.add (local.get $phi_sum) (i64.extend_i32_s (local.get $phi))))
          (local.set $ibs0_sum (i64.add (local.get $ibs0_sum) (i64.extend_i32_u (local.get $ibs0))))

          ;; Pedigree discrepancy detection (cold path)
          (i32.ne (local.get $inferred) (local.get $declared))
          (@metadata.code.branch_hint "\00")
          (if
            (then
              (local.set $mismatch_cnt (i32.add (local.get $mismatch_cnt) (i32.const 1)))
              ;; Cryptic relatedness: declared unrelated (0), inferred >= 2nd degree (>= 2)
              (if (i32.and (i32.eqz (local.get $declared)) (i32.ge_u (local.get $inferred) (i32.const 2)))
                (then
                  (local.set $cryptic_cnt (i32.add (local.get $cryptic_cnt) (i32.const 1)))
                )
              )
              ;; Sample swap / non-paternity: declared >= 1st degree (>= 3), inferred unrelated (0)
              (if (i32.and (i32.ge_u (local.get $declared) (i32.const 3)) (i32.eqz (local.get $inferred)))
                (then
                  (local.set $swap_cnt (i32.add (local.get $swap_cnt) (i32.const 1)))
                )
              )
              ;; Mix significant discrepancies into checksum
              (local.set $h
                (call $fnv_mix (local.get $h)
                  (i64.or
                    (i64.shl (i64.extend_i32_u (local.get $i)) (i64.const 24))
                    (i64.or
                      (i64.shl (i64.extend_i32_u (local.get $j)) (i64.const 16))
                      (i64.extend_i32_u (i32.or (i32.shl (local.get $declared) (i32.const 4)) (local.get $inferred)))))))
            )
          )

          ;; Mix IBS2 for closely related pairs
          (i32.ge_u (local.get $inferred) (i32.const 2))
          (@metadata.code.branch_hint "\00")
          (if
            (then
              (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (local.get $ibs2))))
            )
          )

          (local.set $j (i32.add (local.get $j) (i32.const 1)))
          (i32.lt_u (local.get $j) (global.get $NUM_SAMPLES))
          (@metadata.code.branch_hint "\01")
          (br_if $inner_j)
        )

        ;; Sign-extend expected_het_q8 metadata (exercises i32.extend16_s)
        (local.set $het_meta
          (i32.extend16_s
            (i32.load16_u offset=6
              (i32.add (global.get $PED_BASE) (i32.mul (local.get $i) (i32.const 8))))))
        (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_s (local.get $het_meta))))

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (i32.lt_u (local.get $i) (i32.sub (global.get $NUM_SAMPLES) (i32.const 1)))
        (@metadata.code.branch_hint "\01")
        (br_if $outer_i)
      )

      ;; Mix round aggregates into FNV-1a checksum
      (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (local.get $qc_blocks))))
      (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (local.get $mendel_errs))))
      (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (local.get $mismatch_cnt))))
      (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (local.get $cryptic_cnt))))
      (local.set $h (call $fnv_mix (local.get $h) (i64.extend_i32_u (local.get $swap_cnt))))
      (local.set $h (call $fnv_mix (local.get $h) (local.get $phi_sum)))
      (local.set $h (call $fnv_mix (local.get $h) (local.get $ibs0_sum)))

      (local.set $k (i32.const 0))
      (loop $hist_mix
        (local.set $h
          (call $fnv_mix (local.get $h)
            (i64.extend_i32_u (i32.load (i32.add (global.get $HIST_BASE) (i32.shl (local.get $k) (i32.const 2)))))))
        (local.set $k (i32.add (local.get $k) (i32.const 1)))
        (i32.lt_u (local.get $k) (i32.const 6))
        (@metadata.code.branch_hint "\01")
        (br_if $hist_mix)
      )

      (local.set $round (i32.add (local.get $round) (i32.const 1)))
      (i32.lt_u (local.get $round) (i32.const 2))
      (@metadata.code.branch_hint "\01")
      (br_if $round_loop)
    )

    (local.get $h)
  )
)
