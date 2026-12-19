package main

g_cms: CountMinSketch
g_kset: KmerSet
g_stats: SpectrumStats
g_hap_a: [GENOME_LEN]u8
g_hap_b: [GENOME_LEN]u8
g_read_buf: [READ_LEN]u8

fnv64 :: proc "contextless" (h, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

verify_kat :: proc "contextless" () -> bool {
	// 1. Canonical k-mer: forward == revcomp(reverse_complement)
	s1 := [21]u8{'A','C','G','T','A','C','G','T','A','C','G','T','A','C','G','T','A','C','G','T','A'}
	s2 := [21]u8{'T','A','C','G','T','A','C','G','T','A','C','G','T','A','C','G','T','A','C','G','T'}
	k1, ok1 := encode_canonical_21mer(s1[:])
	k2, ok2 := encode_canonical_21mer(s2[:])
	if !ok1 || !ok2 || k1 != k2 do return false

	// 2. Count-Min Sketch heavy-hitter sanity check
	cms_reset(&g_cms)
	for i := 0; i < 42; i += 1 {
		cms_add(&g_cms, k1)
	}
	for i := 0; i < 7; i += 1 {
		cms_add(&g_cms, k1 ~ 0x12345)
	}
	q1 := cms_query(&g_cms, k1)
	q2 := cms_query(&g_cms, k1 ~ 0x12345)
	if q1 < 42 || q1 > 45 || q2 < 7 || q2 > 10 do return false

	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_kat() do return 0xDEAD0001

	cms_reset(&g_cms)
	kset_reset(&g_kset)
	g_stats.total_kmer_obs = 0

	generate_diploid_haplotypes(&g_hap_a, &g_hap_b, 0xCAFEBABE12345678)

	// Simulate 2,200 paired-style 75bp shotgun reads -> ~68x total diploid coverage
	rng: u64 = 0x9E3779B97F4A7C15
	NUM_READS :: 2200
	for r := 0; r < NUM_READS; r += 1 {
		sample_noisy_read(&g_hap_a, &g_hap_b, &g_read_buf, &rng)
		fwd: u64 = 0
		rev: u64 = 0
		valid_run := 0
		for i := 0; i < READ_LEN; i += 1 {
			code, ok := base_to_2bit(g_read_buf[i])
			if !ok {
				fwd = 0
				rev = 0
				valid_run = 0
				continue
			}
			fwd = ((fwd << 2) | code) & KMER_MASK
			comp := code ~ 3
			rev = (rev >> 2) | (comp << u32(2 * (KMER_K - 1)))
			valid_run += 1
			if valid_run >= KMER_K {
				canon := fwd < rev ? fwd : rev
				cms_add(&g_cms, canon)
				kset_insert(&g_kset, canon)
				g_stats.total_kmer_obs += 1
			}
		}
	}

	build_kmer_spectrum(&g_cms, &g_kset, &g_stats)

	h: u64 = 14695981039346656037
	h = fnv64(h, u64(g_stats.distinct_kmers))
	h = fnv64(h, g_stats.total_kmer_obs)
	h = fnv64(h, u64(g_stats.singleton_kmers))
	h = fnv64(h, u64(g_stats.error_valley))
	h = fnv64(h, u64(g_stats.het_peak_cov))
	h = fnv64(h, u64(g_stats.hom_peak_cov))
	h = fnv64(h, u64(g_stats.repeat_kmers))

	for c := 1; c < MAX_HIST_COV; c += 1 {
		h = fnv64(h, u64(g_stats.hist[c]))
	}

	return h
}
