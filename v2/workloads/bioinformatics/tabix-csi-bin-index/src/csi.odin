package main

// HTSlib/SAMtools Tabix & CSI hierarchical genomic bin index + linear index + chunk coalescing.

MAX_CHROMS        :: 6
MAX_RECORDS       :: 2400
MAX_BINS_TABLE    :: 8192
MAX_RAW_CHUNKS    :: 8192
MAX_QUERY_BINS    :: 512
MAX_QUERY_CHUNKS  :: 1024
MAX_LIDX_WINDOWS  :: 1024

CsiChunk :: struct {
	beg: u64,
	end: u64,
}

CsiRecord :: struct {
	chrom:    u32,
	beg:      i64,
	end:      i64,
	voff_beg: u64,
	voff_end: u64,
}

BinSlot :: struct {
	key:       u64, // (u64(chrom + 1) << 32) | u64(bin_id), 0 = empty
	head_node: i32, // index into chunk_nodes linked list, -1 = none
	n_chunks:  u32,
}

ChunkNode :: struct {
	chunk: CsiChunk,
	next:  i32,
}

CsiIndex :: struct {
	min_shift:    u32,
	depth:        u32,
	n_chroms:     u32,
	bins:         [MAX_BINS_TABLE]BinSlot,
	nodes:        [MAX_RAW_CHUNKS]ChunkNode,
	n_nodes:      i32,
	lidx:         [MAX_CHROMS][MAX_LIDX_WINDOWS]u64,
	lidx_len:     [MAX_CHROMS]u32,
	bin_count:    u32,
}

// Compute smallest CSI hierarchical bin containing [beg, end) (0-based, half-open).
// Uses signed i64/i32 arithmetic so sign-extension instructions are exercised.
csi_reg2bin :: proc "contextless" (beg: i64, end: i64, min_shift: u32, depth: u32) -> (i32, u32) {
	end_m1 := end - 1
	s := min_shift
	t := ((1 << (depth * 3)) - 1) / 7
	for l := i32(depth); l > 0; l -= 1 {
		if (beg >> s) == (end_m1 >> s) {
			bin_id := i32(t) + i32(beg >> s)
			return bin_id, u32(l)
		}
		t -= 1 << (u32(l - 1) * 3)
		s += 3
	}
	return 0, 0
}

// Enumerate all hierarchical bins overlapping query interval [beg, end).
csi_reg2bins :: proc "contextless" (
	beg: i64,
	end: i64,
	min_shift: u32,
	depth: u32,
	out_bins: []u32,
) -> int {
	if beg >= end {
		return 0
	}
	k := 0
	out_bins[k] = 0
	k += 1

	end_m1 := end - 1
	s := min_shift + depth * 3
	t := u32(0)
	for l := u32(1); l <= depth; l += 1 {
		t += 1 << ((l - 1) * 3)
		s -= 3
		b0 := int(beg >> s)
		b1 := int(end_m1 >> s)
		for i := b0; i <= b1; i += 1 {
			if k < len(out_bins) {
				out_bins[k] = t + u32(i)
				k += 1
			}
		}
	}
	return k
}

csi_init :: proc "contextless" (idx: ^CsiIndex, min_shift: u32, depth: u32, n_chroms: u32) {
	idx.min_shift = min_shift
	idx.depth = depth
	idx.n_chroms = n_chroms
	idx.n_nodes = 0
	idx.bin_count = 0
	for i := 0; i < MAX_BINS_TABLE; i += 1 {
		idx.bins[i] = BinSlot{key = 0, head_node = -1, n_chunks = 0}
	}
	for c := u32(0); c < n_chroms; c += 1 {
		idx.lidx_len[c] = 0
		for w := 0; w < MAX_LIDX_WINDOWS; w += 1 {
			idx.lidx[c][w] = 0xFFFF_FFFF_FFFF_FFFF
		}
	}
}

hash_bin_key :: proc "contextless" (k: u64) -> u32 {
	x := k
	x ~= x >> 33
	x *= 0xff51afd7ed558ccd
	x ~= x >> 33
	x *= 0xc4ceb9fe1a85ec53
	x ~= x >> 33
	return u32(x) & (MAX_BINS_TABLE - 1)
}

find_or_insert_bin :: proc "contextless" (idx: ^CsiIndex, chrom: u32, bin_id: u32, create: bool) -> (i32, bool) {
	key := (u64(chrom + 1) << 32) | u64(bin_id)
	pos := hash_bin_key(key)
	for probe := 0; probe < MAX_BINS_TABLE; probe += 1 {
		slot := &idx.bins[pos]
		if slot.key == key {
			return i32(pos), true
		}
		if slot.key == 0 {
			if !create {
				return -1, false
			}
			slot.key = key
			slot.head_node = -1
			slot.n_chunks = 0
			idx.bin_count += 1
			return i32(pos), true
		}
		pos = (pos + 1) & (MAX_BINS_TABLE - 1)
	}
	return -1, false
}

// Insert a sorted genomic record into the CSI bin index & linear index.
csi_add_record :: proc "contextless" (idx: ^CsiIndex, rec: ^CsiRecord) -> (i32, u32) {
	bin_u, level := csi_reg2bin(rec.beg, rec.end, idx.min_shift, idx.depth)
	slot_idx, ok := find_or_insert_bin(idx, rec.chrom, u32(bin_u), true)
	if ok && idx.n_nodes < MAX_RAW_CHUNKS {
		slot := &idx.bins[slot_idx]
		// Coalesce immediately with head chunk if contiguous or overlapping virtual offsets
		if slot.head_node >= 0 {
			head := &idx.nodes[slot.head_node]
			if rec.voff_beg <= head.chunk.end {
				if rec.voff_end > head.chunk.end {
					head.chunk.end = rec.voff_end
				}
			} else {
				nid := idx.n_nodes
				idx.n_nodes += 1
				idx.nodes[nid] = ChunkNode{
					chunk = CsiChunk{beg = rec.voff_beg, end = rec.voff_end},
					next  = slot.head_node,
				}
				slot.head_node = nid
				slot.n_chunks += 1
			}
		} else {
			nid := idx.n_nodes
			idx.n_nodes += 1
			idx.nodes[nid] = ChunkNode{
				chunk = CsiChunk{beg = rec.voff_beg, end = rec.voff_end},
				next  = -1,
			}
			slot.head_node = nid
			slot.n_chunks = 1
		}
	}

	// Update linear index for covered 2^min_shift windows
	w_beg := u32(rec.beg >> idx.min_shift)
	w_end := u32((rec.end - 1) >> idx.min_shift)
	if w_end >= MAX_LIDX_WINDOWS {
		w_end = MAX_LIDX_WINDOWS - 1
	}
	for w := w_beg; w <= w_end; w += 1 {
		if rec.voff_beg < idx.lidx[rec.chrom][w] {
			idx.lidx[rec.chrom][w] = rec.voff_beg
		}
	}
	if w_end + 1 > idx.lidx_len[rec.chrom] {
		idx.lidx_len[rec.chrom] = w_end + 1
	}

	return bin_u, level
}

// Finalize linear index: propagate minimum known offset across empty windows.
csi_finalize_lidx :: proc "contextless" (idx: ^CsiIndex) {
	for c := u32(0); c < idx.n_chroms; c += 1 {
		n := idx.lidx_len[c]
		if n == 0 {
			continue
		}
		last_off := u64(0)
		for w := u32(0); w < n; w += 1 {
			if idx.lidx[c][w] == 0xFFFF_FFFF_FFFF_FFFF {
				idx.lidx[c][w] = last_off
			} else {
				last_off = idx.lidx[c][w]
			}
		}
	}
}

sort_chunks :: proc "contextless" (chunks: []CsiChunk, n: int) {
	// Shellsort for deterministic O(n log n) in-place chunk ordering
	gap := n / 2
	for gap > 0 {
		for i := gap; i < n; i += 1 {
			tmp := chunks[i]
			j := i
			for j >= gap && (chunks[j - gap].beg > tmp.beg || (chunks[j - gap].beg == tmp.beg && chunks[j - gap].end > tmp.end)) {
				chunks[j] = chunks[j - gap]
				j -= gap
			}
			chunks[j] = tmp
		}
		gap /= 2
	}
}

// Query overlapping chunks, prune via linear index, sort, and coalesce overlapping/close chunks.
csi_query :: proc "contextless" (
	idx: ^CsiIndex,
	chrom: u32,
	beg: i64,
	end: i64,
	gap_merge: u64,
	out_chunks: []CsiChunk,
	tmp_bins: []u32,
	tmp_chunks: []CsiChunk,
) -> (int, u32) {
	if chrom >= idx.n_chroms || beg >= end {
		return 0, 0
	}

	w_beg := u32(beg >> idx.min_shift)
	min_voff := u64(0)
	if w_beg < idx.lidx_len[chrom] {
		min_voff = idx.lidx[chrom][w_beg]
	}

	nbins := csi_reg2bins(beg, end, idx.min_shift, idx.depth, tmp_bins)
	raw_n := 0
	pruned := u32(0)

	for i := 0; i < nbins; i += 1 {
		slot_idx, ok := find_or_insert_bin(idx, chrom, tmp_bins[i], false)
		if !ok {
			continue
		}
		cur := idx.bins[slot_idx].head_node
		for cur >= 0 {
			ch := idx.nodes[cur].chunk
			if ch.end > min_voff {
				if raw_n < len(tmp_chunks) {
					tmp_chunks[raw_n] = ch
					raw_n += 1
				}
			} else {
				pruned += 1
			}
			cur = idx.nodes[cur].next
		}
	}

	if raw_n == 0 {
		return 0, pruned
	}

	sort_chunks(tmp_chunks, raw_n)

	out_n := 0
	cur := tmp_chunks[0]
	for i := 1; i < raw_n; i += 1 {
		nxt := tmp_chunks[i]
		if nxt.beg <= cur.end + gap_merge {
			if nxt.end > cur.end {
				cur.end = nxt.end
			}
		} else {
			if out_n < len(out_chunks) {
				out_chunks[out_n] = cur
				out_n += 1
			}
			cur = nxt
		}
	}
	if out_n < len(out_chunks) {
		out_chunks[out_n] = cur
		out_n += 1
	}

	return out_n, pruned
}
