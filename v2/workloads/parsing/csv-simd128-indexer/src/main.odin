package csv_simd

run_csv_kat :: proc "contextless" () -> u64 {
	// KAT 1: 16-byte boundary spanning quotes, embedded newlines, "" escapes, CRLF & empty fields
	w: Writer
	w_reset(&w)
	w_bytes(&w, "col1,col2,col3,col4\r\n")
	w_bytes(&w, "\"0123456789abcde,f\",\"hello \"\"world\"\"\nline2\",,42\r\n")
	w_bytes(&w, "plain,\"a,b,c\",\"\",-99\n")

	data := g_csv_buf[:w.pos]
	rc := stage1_index_csv(data)
	if rc != 0 {
		return 0xDEAD0001
	}
	if g_index.row_count != 3 || g_index.field_count != 12 {
		return 0xDEAD0002
	}

	// Verify unescaping of field index 5: `"hello ""world""\nline2"` -> `hello "world"\nline2`
	flen, quoted, ok := unescape_field(data, g_index.field_starts[5], g_index.field_ends[5])
	if !ok || !quoted || flen != 19 {
		return 0xDEAD0003
	}
	expected := "hello \"world\"\nline2"
	for i := 0; i < len(expected); i += 1 {
		if g_unescape_buf[i] != expected[i] {
			return 0xDEAD0004
		}
	}

	// Verify empty field index 6
	flen6, quoted6, ok6 := unescape_field(data, g_index.field_starts[6], g_index.field_ends[6])
	if !ok6 || quoted6 || flen6 != 0 {
		return 0xDEAD0005
	}

	// Negative KAT: unclosed quote must return -1
	w_reset(&w)
	w_bytes(&w, "a,b\n1,\"unterminated,field\n")
	if stage1_index_csv(g_csv_buf[:w.pos]) != -1 {
		return 0xDEAD0006
	}

	return 0
}

@(export)
benchmark :: proc "c" () -> u64 {
	if kat := run_csv_kat(); kat != 0 {
		return kat
	}

	h: u64 = 14695981039346656037
	for round := u64(0); round < 8; round += 1 {
		data := build_csv_corpus(320, 0x9E3779B97F4A7C15 ~ (round * 0xBF58476D1CE4E5B9))
		if stage1_index_csv(data) != 0 {
			return 0xDEAD0010
		}
		rh, qcnt, ok := evaluate_indexed_csv(data)
		if !ok {
			return 0xDEAD0011
		}
		h = fnv1a64_u64(h, rh)
		h = fnv1a64_u64(h, u64(qcnt))
	}
	return h
}
