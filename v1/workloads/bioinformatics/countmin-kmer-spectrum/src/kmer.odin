package main

KMER_K :: 21
KMER_MASK :: u64((1 << (2 * KMER_K)) - 1)
GENOME_LEN :: 2400
READ_LEN :: 75

base_to_2bit :: proc "contextless" (b: u8) -> (u64, bool) {
	switch b {
	case 'A', 'a': return 0, true
	case 'C', 'c': return 1, true
	case 'G', 'g': return 2, true
	case 'T', 't': return 3, true
	}
	return 0, false
}

encode_canonical_21mer :: proc "contextless" (seq: []u8) -> (u64, bool) {
	if len(seq) < KMER_K do return 0, false
	fwd: u64 = 0
	rev: u64 = 0
	for i := 0; i < KMER_K; i += 1 {
		code, ok := base_to_2bit(seq[i])
		if !ok do return 0, false
		fwd = (fwd << 2) | code
		comp := code ~ 3
		rev = rev | (comp << u32(2 * i))
	}
	return fwd < rev ? fwd : rev, true
}

next_rng :: proc "contextless" (s: ^u64) -> u32 {
	s^ = s^ * 6364136223846793005 + 1442695040888963407
	return u32(s^ >> 32)
}

generate_diploid_haplotypes :: proc "contextless" (hap_a, hap_b: ^[GENOME_LEN]u8, seed: u64) {
	bases := [4]u8{'A', 'C', 'G', 'T'}
	rng := seed
	for i := 0; i < GENOME_LEN; i += 1 {
		b := bases[next_rng(&rng) & 3]
		hap_a[i] = b
		hap_b[i] = b
	}
	// Plant a 180bp homozygous repeat segment (copied twice in both haplotypes)
	for i := 0; i < 180; i += 1 {
		b := hap_a[200 + i]
		hap_a[1400 + i] = b
		hap_b[1400 + i] = b
	}
	// Plant heterozygous SNPs (~1.8%) outside the repeat so 1n and 2n peaks clearly separate
	for i := 30; i < GENOME_LEN - 30; i += 55 {
		if i >= 190 && i <= 390 do continue
		if i >= 1390 && i <= 1590 do continue
		orig := hap_a[i]
		alt := bases[(u32(orig) + 1 + (next_rng(&rng) % 3)) & 3]
		if alt == orig {
			alt = orig == 'A' ? 'C' : 'A'
		}
		hap_b[i] = alt
	}
}

sample_noisy_read :: proc "contextless" (
	hap_a, hap_b: ^[GENOME_LEN]u8,
	out_read: ^[READ_LEN]u8,
	rng: ^u64,
) {
	bases := [4]u8{'A', 'C', 'G', 'T'}
	use_b := (next_rng(rng) & 1) == 1
	src := use_b ? hap_b : hap_a
	start := int(next_rng(rng) % u32(GENOME_LEN - READ_LEN))
	for i := 0; i < READ_LEN; i += 1 {
		b := src[start + i]
		// ~0.7% per-base sequencing error rate -> generates singleton error k-mers
		if (next_rng(rng) % 140) == 0 {
			b = bases[(u32(b) + 1 + (next_rng(rng) % 3)) & 3]
		}
		out_read[i] = b
	}
}
