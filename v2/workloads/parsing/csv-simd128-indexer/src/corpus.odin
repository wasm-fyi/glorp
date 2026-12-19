package csv_simd

g_csv_buf: [MAX_CSV_BYTES]u8

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

Writer :: struct {
	pos: int,
}

w_reset :: proc "contextless" (w: ^Writer) {
	w.pos = 0
}

w_bytes :: proc "contextless" (w: ^Writer, s: string) {
	for i := 0; i < len(s); i += 1 {
		if w.pos < len(g_csv_buf) {
			g_csv_buf[w.pos] = s[i]
			w.pos += 1
		}
	}
}

w_u64 :: proc "contextless" (w: ^Writer, v: u64) {
	if v == 0 {
		w_bytes(w, "0")
		return
	}
	tmp: [24]u8
	n := 0
	x := v
	for x > 0 {
		tmp[n] = u8('0' + (x % 10))
		x /= 10
		n += 1
	}
	for i := n - 1; i >= 0; i -= 1 {
		if w.pos < len(g_csv_buf) {
			g_csv_buf[w.pos] = tmp[i]
			w.pos += 1
		}
	}
}

w_i64 :: proc "contextless" (w: ^Writer, v: i64) {
	if v < 0 {
		w_bytes(w, "-")
		w_u64(w, u64(-v))
	} else {
		w_u64(w, u64(v))
	}
}

build_csv_corpus :: proc "contextless" (rows: int, seed: u64) -> []u8 {
	w: Writer
	w_reset(&w)
	rng := seed

	w_bytes(&w, "id,tenant,note,amount_cents,region,flags\r\n")

	tenants := [4]string{"acme-corp", "globex, inc.", "initech \"core\"", "soylent\nfoods"}
	regions := [4]string{"us-east-1", "eu-central-1", "ap-south-1", "us-west-2"}
	notes := [4]string{
		"\"settlement, batch #1\"",
		"\"quoted \"\"escaped\"\" payload, OK\"",
		"plain_ascii_token",
		"\"multi\nline, entry \"\"x\"\"\"",
	}

	for r := 0; r < rows; r += 1 {
		v := splitmix64(&rng)
		w_u64(&w, u64(r + 1))
		w_bytes(&w, ",")

		t_idx := int(v & 3)
		if t_idx == 1 {
			w_bytes(&w, "\"globex, inc.\"")
		} else if t_idx == 2 {
			w_bytes(&w, "\"initech \"\"core\"\"\"")
		} else if t_idx == 3 {
			w_bytes(&w, "\"soylent\nfoods\"")
		} else {
			w_bytes(&w, tenants[0])
		}
		w_bytes(&w, ",")

		n_idx := int((v >> 4) & 3)
		w_bytes(&w, notes[n_idx])
		w_bytes(&w, ",")

		amt := i64((v >> 8) & 0xFFFF) - 12000
		w_i64(&w, amt)
		w_bytes(&w, ",")

		w_bytes(&w, regions[int((v >> 24) & 3)])
		w_bytes(&w, ",")

		if (r & 7) == 0 {
			// Empty trailing field
			w_bytes(&w, "")
		} else {
			w_u64(&w, (v >> 28) & 0xFF)
		}

		if (r & 1) == 0 {
			w_bytes(&w, "\r\n")
		} else {
			w_bytes(&w, "\n")
		}
	}

	return g_csv_buf[:w.pos]
}
