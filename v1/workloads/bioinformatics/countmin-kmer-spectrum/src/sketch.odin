package main

CMS_ROWS :: 4
CMS_COLS :: 65536
CMS_MASK :: 65535

// Open-addressed hash set of distinct observed canonical 21-mers (power of 2 >= 4x distinct kmers)
KSET_CAP :: 65536
KSET_MASK :: 65535

MAX_HIST_COV :: 256

CountMinSketch :: struct {
	table: [CMS_ROWS][CMS_COLS]u16,
}

KmerSet :: struct {
	keys:     [KSET_CAP]u64,
	occupied: [KSET_CAP]u8,
	count:    u32,
}

SpectrumStats :: struct {
	hist:            [MAX_HIST_COV]u32,
	distinct_kmers:  u32,
	total_kmer_obs:  u64,
	singleton_kmers: u32,
	error_valley:    u32,
	het_peak_cov:    u32,
	hom_peak_cov:    u32,
	repeat_kmers:    u32,
}

cms_reset :: proc "contextless" (cms: ^CountMinSketch) {
	for r := 0; r < CMS_ROWS; r += 1 {
		for c := 0; c < CMS_COLS; c += 1 {
			cms.table[r][c] = 0
		}
	}
}

kset_reset :: proc "contextless" (ks: ^KmerSet) {
	for i := 0; i < KSET_CAP; i += 1 {
		ks.occupied[i] = 0
		ks.keys[i] = 0
	}
	ks.count = 0
}

mix_kmer_hash :: proc "contextless" (kmer: u64, seed: u64) -> u64 {
	x := kmer ~ seed
	x = (x ~ (x >> 30)) * 0xbf58476d1ce4e5b9
	x = (x ~ (x >> 27)) * 0x94d049bb133111eb
	return x ~ (x >> 31)
}

cms_add :: proc "contextless" (cms: ^CountMinSketch, kmer: u64) {
	seeds := [CMS_ROWS]u64{
		0x9e3779b97f4a7c15,
		0xc2b2ae3d27d4eb4f,
		0x165667b19e3779f9,
		0x85ebca77c2b2ae63,
	}
	for r := 0; r < CMS_ROWS; r += 1 {
		col := mix_kmer_hash(kmer, seeds[r]) & CMS_MASK
		cur := cms.table[r][col]
		if cur < 65535 {
			cms.table[r][col] = cur + 1
		}
	}
}

cms_query :: proc "contextless" (cms: ^CountMinSketch, kmer: u64) -> u16 {
	seeds := [CMS_ROWS]u64{
		0x9e3779b97f4a7c15,
		0xc2b2ae3d27d4eb4f,
		0x165667b19e3779f9,
		0x85ebca77c2b2ae63,
	}
	best: u16 = 65535
	for r := 0; r < CMS_ROWS; r += 1 {
		col := mix_kmer_hash(kmer, seeds[r]) & CMS_MASK
		val := cms.table[r][col]
		if val < best {
			best = val
		}
	}
	return best
}

kset_insert :: proc "contextless" (ks: ^KmerSet, kmer: u64) {
	idx := u32(mix_kmer_hash(kmer, 0x517cc1b727220a95) & KSET_MASK)
	for probe := u32(0); probe < KSET_CAP; probe += 1 {
		slot := (idx + probe) & KSET_MASK
		if ks.occupied[slot] == 0 {
			ks.occupied[slot] = 1
			ks.keys[slot] = kmer
			ks.count += 1
			return
		}
		if ks.keys[slot] == kmer {
			return
		}
	}
}

build_kmer_spectrum :: proc "contextless" (cms: ^CountMinSketch, ks: ^KmerSet, stats: ^SpectrumStats) {
	for i := 0; i < MAX_HIST_COV; i += 1 {
		stats.hist[i] = 0
	}
	stats.distinct_kmers = ks.count
	stats.singleton_kmers = 0
	stats.repeat_kmers = 0

	for i := 0; i < KSET_CAP; i += 1 {
		if ks.occupied[i] != 0 {
			cov := u32(cms_query(cms, ks.keys[i]))
			if cov == 1 {
				stats.singleton_kmers += 1
			}
			if cov >= MAX_HIST_COV - 1 {
				stats.hist[MAX_HIST_COV - 1] += 1
				stats.repeat_kmers += 1
			} else if cov > 0 {
				stats.hist[cov] += 1
			}
		}
	}

	// Find local minimum valley separating erroneous singletons from true genome k-mers
	valley_cov: u32 = 2
	valley_val: u32 = stats.hist[2]
	for c := u32(3); c <= 20; c += 1 {
		if stats.hist[c] < valley_val {
			valley_val = stats.hist[c]
			valley_cov = c
		}
	}
	stats.error_valley = valley_cov

	// Find main diploid homozygous peak above the valley
	hom_cov := valley_cov + 1
	hom_val := stats.hist[hom_cov]
	for c := valley_cov + 1; c < MAX_HIST_COV - 1; c += 1 {
		if stats.hist[c] > hom_val {
			hom_val = stats.hist[c]
			hom_cov = c
		}
	}
	stats.hom_peak_cov = hom_cov

	// Search for heterozygous 1n peak around [valley+1, hom_cov * 3 / 4]
	het_hi := (hom_cov * 3) / 4
	if het_hi <= valley_cov + 1 {
		het_hi = valley_cov + 1
	}
	het_cov := valley_cov + 1
	het_val := stats.hist[het_cov]
	for c := valley_cov + 1; c <= het_hi; c += 1 {
		if stats.hist[c] > het_val {
			het_val = stats.hist[c]
			het_cov = c
		}
	}
	stats.het_peak_cov = het_cov
}
