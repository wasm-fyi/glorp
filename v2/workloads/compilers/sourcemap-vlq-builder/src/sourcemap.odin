package sourcemap

MAX_RECORDS :: 2048
MAX_LINES   :: 512
MAX_MAPPING_BYTES :: 32768

LineRecord :: struct {
	gen_line:  i32,
	gen_col:   i32,
	src_idx:   i32,
	orig_line: i32,
	orig_col:  i32,
	name_idx:  i32, // -1 if unmapped name
	has_src:   bool,
}

LineIndex :: struct {
	start: i32,
	count: i32,
}

SourceMapState :: struct {
	records:       [MAX_RECORDS]LineRecord,
	record_count:  int,
	decoded:       [MAX_RECORDS]LineRecord,
	decoded_count: int,
	line_index:    [MAX_LINES]LineIndex,
	num_lines:     int,
	mappings_buf:  [MAX_MAPPING_BYTES]u8,
	mappings_len:  int,
}

record_less :: proc "contextless" (a, b: LineRecord) -> bool {
	if a.gen_line != b.gen_line {
		return a.gen_line < b.gen_line
	}
	return a.gen_col < b.gen_col
}

// Deterministic bottom-up iterative merge sort or insertion-assisted shell sort.
sort_records :: proc "contextless" (recs: []LineRecord, n: int) {
	gap := n / 2
	for gap > 0 {
		for i := gap; i < n; i += 1 {
			tmp := recs[i]
			j := i
			for j >= gap && record_less(tmp, recs[j - gap]) {
				recs[j] = recs[j - gap]
				j -= gap
			}
			recs[j] = tmp
		}
		gap /= 2
	}
}

// Build SourceMap v3 `mappings` string from sorted line-table records.
build_mappings :: proc "contextless" (st: ^SourceMapState) -> int {
	n := st.record_count
	sort_records(st.records[:], n)

	pos := 0
	cur_gen_line: i32 = 0
	prev_gen_col: i32 = 0
	prev_src_idx: i32 = 0
	prev_orig_line: i32 = 0
	prev_orig_col: i32 = 0
	prev_name_idx: i32 = 0

	first_on_line := true

	for i := 0; i < n; i += 1 {
		rec := st.records[i]
		for cur_gen_line < rec.gen_line {
			if pos < MAX_MAPPING_BYTES {
				st.mappings_buf[pos] = ';'
			}
			pos += 1
			cur_gen_line += 1
			prev_gen_col = 0
			first_on_line = true
		}

		if !first_on_line {
			if pos < MAX_MAPPING_BYTES {
				st.mappings_buf[pos] = ','
			}
			pos += 1
		}
		first_on_line = false

		// Field 0: generated column (reset per line)
		pos = encode_vlq(rec.gen_col - prev_gen_col, st.mappings_buf[:], pos)
		prev_gen_col = rec.gen_col

		if rec.has_src {
			// Field 1: source file index (relative across lines)
			pos = encode_vlq(rec.src_idx - prev_src_idx, st.mappings_buf[:], pos)
			prev_src_idx = rec.src_idx

			// Field 2: original line (relative across lines)
			pos = encode_vlq(rec.orig_line - prev_orig_line, st.mappings_buf[:], pos)
			prev_orig_line = rec.orig_line

			// Field 3: original column (relative across lines)
			pos = encode_vlq(rec.orig_col - prev_orig_col, st.mappings_buf[:], pos)
			prev_orig_col = rec.orig_col

			// Field 4: optional name index (relative across lines)
			if rec.name_idx >= 0 {
				pos = encode_vlq(rec.name_idx - prev_name_idx, st.mappings_buf[:], pos)
				prev_name_idx = rec.name_idx
			}
		}
	}

	st.mappings_len = pos
	st.num_lines = int(cur_gen_line) + 1
	return pos
}

// Parse the generated `mappings` string back and populate line_index for O(log M) binary search.
parse_and_index_mappings :: proc "contextless" (st: ^SourceMapState) -> bool {
	data := st.mappings_buf[:st.mappings_len]
	pos := 0

	cur_line: i32 = 0
	prev_gen_col: i32 = 0
	prev_src_idx: i32 = 0
	prev_orig_line: i32 = 0
	prev_orig_col: i32 = 0
	prev_name_idx: i32 = 0

	dec_n := 0
	line_start: i32 = 0

	for i := 0; i < MAX_LINES; i += 1 {
		st.line_index[i] = LineIndex{0, 0}
	}

	for pos < len(data) {
		ch := data[pos]
		if ch == ';' {
			if int(cur_line) < MAX_LINES {
				st.line_index[cur_line] = LineIndex{line_start, i32(dec_n) - line_start}
			}
			line_start = i32(dec_n)
			cur_line += 1
			prev_gen_col = 0
			pos += 1
			continue
		}
		if ch == ',' {
			pos += 1
			continue
		}

		// Decode up to 5 fields of a segment
		fields: [5]i32
		fcount := 0
		for fcount < 5 && pos < len(data) {
			c := data[pos]
			if c == ',' || c == ';' {
				break
			}
			val, next_pos, ok := decode_vlq(data, pos)
			if !ok {
				return false
			}
			fields[fcount] = val
			fcount += 1
			pos = next_pos
		}

		if fcount != 1 && fcount != 4 && fcount != 5 {
			return false
		}

		rec: LineRecord
		rec.gen_line = cur_line
		prev_gen_col += fields[0]
		rec.gen_col = prev_gen_col

		if fcount >= 4 {
			rec.has_src = true
			prev_src_idx += fields[1]
			prev_orig_line += fields[2]
			prev_orig_col += fields[3]
			rec.src_idx = prev_src_idx
			rec.orig_line = prev_orig_line
			rec.orig_col = prev_orig_col
			if fcount == 5 {
				prev_name_idx += fields[4]
				rec.name_idx = prev_name_idx
			} else {
				rec.name_idx = -1
			}
		} else {
			rec.has_src = false
			rec.src_idx = -1
			rec.orig_line = -1
			rec.orig_col = -1
			rec.name_idx = -1
		}

		if dec_n < MAX_RECORDS {
			st.decoded[dec_n] = rec
			dec_n += 1
		}
	}

	if int(cur_line) < MAX_LINES {
		st.line_index[cur_line] = LineIndex{line_start, i32(dec_n) - line_start}
	}
	st.decoded_count = dec_n
	st.num_lines = int(cur_line) + 1
	return true
}

// Binary search for the rightmost mapping segment on `gen_line` with `gen_col <= target_col`.
lookup_position :: proc "contextless" (st: ^SourceMapState, gen_line: i32, target_col: i32) -> (LineRecord, bool) {
	if gen_line < 0 || int(gen_line) >= st.num_lines || int(gen_line) >= MAX_LINES {
		return LineRecord{}, false
	}
	idx := st.line_index[gen_line]
	if idx.count <= 0 {
		return LineRecord{}, false
	}

	lo := int(idx.start)
	hi := int(idx.start + idx.count) - 1
	best := -1
	for lo <= hi {
		mid := lo + (hi - lo) / 2
		col := st.decoded[mid].gen_col
		if col <= target_col {
			best = mid
			lo = mid + 1
		} else {
			hi = mid - 1
		}
	}
	if best < 0 {
		return LineRecord{}, false
	}
	return st.decoded[best], true
}
