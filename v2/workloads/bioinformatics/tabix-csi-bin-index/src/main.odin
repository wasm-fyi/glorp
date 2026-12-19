package main

g_index: CsiIndex
g_records: [MAX_RECORDS]CsiRecord
g_qbins: [MAX_QUERY_BINS]u32
g_qraw: [MAX_QUERY_CHUNKS]CsiChunk
g_qout: [MAX_QUERY_CHUNKS]CsiChunk

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

fnv64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

// Verify that every record overlapping [qbeg, qend) has a virtual offset covered by at least one returned chunk.
verify_query_recall :: proc "contextless" (
	records: []CsiRecord,
	n_records: int,
	chrom: u32,
	qbeg: i64,
	qend: i64,
	chunks: []CsiChunk,
	n_chunks: int,
) -> (u32, bool) {
	hits := u32(0)
	for i := 0; i < n_records; i += 1 {
		r := &records[i]
		if r.chrom != chrom {
			continue
		}
		if r.beg < qend && qbeg < r.end {
			hits += 1
			covered := false
			for j := 0; j < n_chunks; j += 1 {
				if chunks[j].beg <= r.voff_beg && r.voff_end <= chunks[j].end {
					covered = true
					break
				}
			}
			if !covered {
				return hits, false
			}
		}
	}
	return hits, true
}

sort_records_coord :: proc "contextless" (records: []CsiRecord, n: int) {
	gap := n / 2
	for gap > 0 {
		for i := gap; i < n; i += 1 {
			tmp := records[i]
			j := i
			for j >= gap && (records[j - gap].chrom > tmp.chrom ||
				(records[j - gap].chrom == tmp.chrom && records[j - gap].beg > tmp.beg) ||
				(records[j - gap].chrom == tmp.chrom && records[j - gap].beg == tmp.beg && records[j - gap].end > tmp.end)) {
				records[j] = records[j - gap]
				j -= gap
			}
			records[j] = tmp
		}
		gap /= 2
	}
}

run_kat :: proc "contextless" () -> bool {
	// Known Tabix values (min_shift=14, depth=5):
	// [0, 16384) -> bin 4681, level 5
	// [16383, 16385) -> crosses 16k boundary, stays in 128k bin 585, level 4
	b0, l0 := csi_reg2bin(0, 16384, 14, 5)
	b1, l1 := csi_reg2bin(16383, 16385, 14, 5)
	b2, l2 := csi_reg2bin(0, 200_000_000, 14, 5)
	if b0 != 4681 || l0 != 5 {
		return false
	}
	if b1 != 585 || l1 != 4 {
		return false
	}
	if b2 != 0 || l2 != 0 {
		return false
	}
	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !run_kat() {
		return 0xDEAD0001
	}

	rng := u64(0x517CC1B727220A95)
	acc := u64(14695981039346656037)

	// Run across two CSI parameterizations: Tabix-standard (14, 5) and high-res CSI (12, 6)
	min_shifts := [2]u32{14, 12}
	depths := [2]u32{5, 6}

	for cfg := 0; cfg < 2; cfg += 1 {
		min_shift := min_shifts[cfg]
		depth := depths[cfg]
		max_coord := i64(1) << (min_shift + depth * 3)
		// Cap synthesized chromosome length to 8 Mbp for dense bin/window coverage
		span_limit := i64(8_000_000)
		if span_limit > max_coord {
			span_limit = max_coord
		}

		for i := 0; i < MAX_RECORDS; i += 1 {
			c := u32(i) % MAX_CHROMS
			beg := i64(splitmix64(&rng) % u64(span_limit - 80_000))
			r := splitmix64(&rng) & 15
			len_bp := i64(80 + (splitmix64(&rng) % 2500))
			if r == 0 {
				// Occasional long structural variant / transcript span (up to 70 kbp)
				len_bp = i64(15_000 + (splitmix64(&rng) % 55_000))
			}
			g_records[i] = CsiRecord{
				chrom    = c,
				beg      = beg,
				end      = beg + len_bp,
				voff_beg = 0,
				voff_end = 0,
			}
		}

		sort_records_coord(g_records[:], MAX_RECORDS)

		// Assign monotonically increasing BGZF virtual offsets after coordinate sort
		bgzf_block := u64(1)
		in_block := u64(0)
		for i := 0; i < MAX_RECORDS; i += 1 {
			rec_bytes := u64(48 + (splitmix64(&rng) % 220))
			vb := (bgzf_block << 16) | in_block
			in_block += rec_bytes
			if in_block >= 65536 {
				bgzf_block += 1
				in_block -= 65536
			}
			ve := (bgzf_block << 16) | in_block
			g_records[i].voff_beg = vb
			g_records[i].voff_end = ve
		}

		csi_init(&g_index, min_shift, depth, MAX_CHROMS)
		for i := 0; i < MAX_RECORDS; i += 1 {
			bin_id, lvl := csi_add_record(&g_index, &g_records[i])
			// Exercise signed extension from i32 bin_id
			acc = fnv64(acc, u64(i64(bin_id)) ~ u64(lvl))
		}
		csi_finalize_lidx(&g_index)
		acc = fnv64(acc, u64(g_index.bin_count))
		acc = fnv64(acc, u64(g_index.n_nodes))

		// Execute 96 range queries across chromosomes and verify 100% recall
		for q := 0; q < 96; q += 1 {
			c := u32(q) % MAX_CHROMS
			qbeg := i64(splitmix64(&rng) % u64(span_limit - 120_000))
			qspan := i64(500 + (splitmix64(&rng) % 100_000))
			qend := qbeg + qspan

			n_chunks, pruned := csi_query(
				&g_index,
				c,
				qbeg,
				qend,
				4096,
				g_qout[:],
				g_qbins[:],
				g_qraw[:],
			)

			hits, ok := verify_query_recall(g_records[:], MAX_RECORDS, c, qbeg, qend, g_qout[:], n_chunks)
			if !ok {
				return 0xDEAD0002
			}
			acc = fnv64(acc, (u64(n_chunks) << 32) | (u64(pruned) << 16) | u64(hits))
			for j := 0; j < n_chunks; j += 1 {
				acc = fnv64(acc, g_qout[j].beg ~ g_qout[j].end)
			}
		}
	}

	return acc
}
