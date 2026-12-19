package main

import "base:intrinsics"

CORPUS_CAP :: 98304
g_corpus: [CORPUS_CAP]u8

VCARD_STATIC_CORPUS ::
	"BEGIN:VCARD\r\n" +
	"VERSION:4.0\r\n" +
	"N:Gump;Forrest;;Mr.;\r\n" +
	"FN:Forrest Gump\r\n" +
	"ORG:Bubba Gump Shrimp Co.\r\n" +
	"TITLE:Shrimp Man\r\n" +
	"TEL;TYPE=\"work,voice\";VALUE=uri;PREF=1:tel:+1-111-555-1212\r\n" +
	"TEL;TYPE=\"home,voice\";VALUE=uri;PREF=2:tel:+1-404-555-1212\r\n" +
	"ADR;TYPE=WORK;PREF=1;LABEL=\"100 Waters Edge\\nBaytown\\, LA 30314\\nUnited States\":;;100 Waters Edge;Baytown;LA;30314;United States of America\r\n" +
	"EMAIL;TYPE=work:forrestgump@example.com\r\n" +
	"NOTE:Likes running\\; allergic to \\\"rain\\, sleet\\, and snow\\\".\\nCall before 17:00\\\\UTC.\r\n" +
	"CATEGORIES:VIP,Maritime,Supplier\r\n" +
	"REV:20080424T195243Z\r\n" +
	"END:VCARD\r\n" +
	"BEGIN:VCARD\r\n" +
	"VERSION:4.0\r\n" +
	"FN;LANGUAGE=fr:Ren\xc3\xa9 Descartes\\, PhD\r\n" +
	"N:Descartes;Ren\xc3\xa9;;Dr.;\r\n" +
	"item1.TEL;PREF=1;TYPE=cell:+33-6-55-55-01-99\r\n" +
	"item1.EMAIL;PREF=2:rene@cogito.example\r\n" +
	"ADR;TYPE=home;GEO=\"geo:48.8566,2.3522\":;;Rue de l'Ecole;Paris;IDF;75005;France\r\n" +
	"NOTE:Long folded note line 1\\, continued across\r\n" +
	"  a CRLF-SPACE boundary and\r\n" +
	"\ta CRLF-TAB boundary\\nwith final\\\\slash.\r\n" +
	"END:VCARD\r\n"

fnv1a_u64 :: proc "contextless" (h_in: u64, v: u64) -> u64 {
	h := h_in
	for s: u32 = 0; s < 64; s += 8 {
		h ~= (v >> s) & 0xFF
		h *= 1099511628211
	}
	return h
}

fnv1a_bytes :: proc "contextless" (h_in: u64, data: []u8) -> u64 {
	h := h_in
	for i := 0; i < len(data); i += 1 {
		h ~= u64(data[i])
		h *= 1099511628211
	}
	return h
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

append_str :: proc "contextless" (buf: []u8, pos: ^u32, s: string) {
	n := u32(len(s))
	if pos^ + n > u32(len(buf)) do return
	if n > 0 {
		intrinsics.mem_copy(&buf[pos^], raw_data(s), int(n))
		pos^ += n
	}
}

append_dec :: proc "contextless" (buf: []u8, pos: ^u32, v: u32) {
	tmp: [12]u8
	x := v
	n := 0
	if x == 0 {
		tmp[0] = '0'
		n = 1
	} else {
		for x > 0 {
			tmp[n] = u8('0' + (x % 10))
			x /= 10
			n += 1
		}
	}
	for i := n - 1; i >= 0; i -= 1 {
		if pos^ < u32(len(buf)) {
			buf[pos^] = tmp[i]
			pos^ += 1
		}
	}
}

build_corpus :: proc "contextless" () -> u32 {
	pos: u32 = 0
	append_str(g_corpus[:], &pos, VCARD_STATIC_CORPUS)

	first_names := [8]string{"Alice", "Bob", "Carlos", "Dina", "Elena", "Farid", "Grace", "Hiro"}
	last_names  := [8]string{"Vance", "O'Connor", "Mendez", "Kowalski", "Petrova", "Al-Mansoor", "Hopper", "Tanaka"}
	cities      := [6]string{"Seattle", "Austin", "Boston", "Zurich", "Tokyo", "Toronto"}
	roles       := [4]string{"Principal Engineer", "Systems Architect", "Security Lead", "Staff Researcher"}

	rng: u64 = 0x5643415244363335
	for i: u32 = 0; i < 96; i += 1 {
		r := splitmix64(&rng)
		fn_name := first_names[r & 7]
		ln_name := last_names[(r >> 3) & 7]
		city    := cities[(r >> 6) % 6]
		role    := roles[(r >> 10) & 3]
		pref    := u32((r >> 12) & 3) + 1

		append_str(g_corpus[:], &pos, "BEGIN:VCARD\r\nVERSION:4.0\r\nN:")
		append_str(g_corpus[:], &pos, ln_name)
		append_str(g_corpus[:], &pos, ";")
		append_str(g_corpus[:], &pos, fn_name)
		append_str(g_corpus[:], &pos, ";;;\r\nFN:")
		append_str(g_corpus[:], &pos, fn_name)
		append_str(g_corpus[:], &pos, " ")
		append_str(g_corpus[:], &pos, ln_name)
		append_str(g_corpus[:], &pos, "\r\nTEL;PREF=")
		append_dec(g_corpus[:], &pos, pref)
		append_str(g_corpus[:], &pos, ";TYPE=\"work,voice\";VALUE=uri:tel:+1-206-555-")
		append_dec(g_corpus[:], &pos, 1000 + u32((r >> 16) % 9000))
		append_str(g_corpus[:], &pos, "\r\nADR;TYPE=work;PREF=1:;;")
		append_dec(g_corpus[:], &pos, 100 + (i * 7))
		append_str(g_corpus[:], &pos, " Market St\\, Suite ")
		append_dec(g_corpus[:], &pos, 200 + i)
		append_str(g_corpus[:], &pos, ";\r\n ")
		append_str(g_corpus[:], &pos, city)
		append_str(g_corpus[:], &pos, ";WA;98101;USA\r\nTITLE:")
		append_str(g_corpus[:], &pos, role)
		append_str(g_corpus[:], &pos, "\r\nNOTE:Escaped\\; note \\, line 1\\n\r\n\tfolded line 2\\\\end.\r\nEND:VCARD\r\n")
	}
	return pos
}

@(export)
benchmark :: proc "contextless" () -> u64 {
	corpus_len := build_corpus()
	h: u64 = 14695981039346656037

	for pass := 0; pass < 8; pass += 1 {
		parse_vcard_stream(&g_parser, g_corpus[:corpus_len])
		h = fnv1a_u64(h, u64(g_parser.vcard_cnt))
		h = fnv1a_u64(h, u64(g_parser.prop_cnt))
		h = fnv1a_u64(h, u64(g_parser.param_cnt))
		h = fnv1a_u64(h, u64(g_parser.comp_cnt))
		h = fnv1a_u64(h, u64(g_parser.folded_joins))
		h = fnv1a_u64(h, u64(g_parser.unescaped_cnt))
		h = fnv1a_u64(h, u64(g_parser.errors))

		for ci: u32 = 0; ci < g_parser.vcard_cnt; ci += 1 {
			vc := g_parser.vcards[ci]
			h = fnv1a_u64(h, u64(vc.prop_cnt) | (u64(vc.version_4) << 16) | (u64(vc.has_fn) << 17))
		}
		for pi: u32 = 0; pi < g_parser.prop_cnt; pi += 1 {
			pr := g_parser.props[pi]
			h = fnv1a_u64(h, u64(pr.kind) | (u64(pr.param_cnt) << 8) | (u64(pr.comp_cnt) << 24))
			if pr.unesc_val.len > 0 {
				h = fnv1a_bytes(h, g_parser.text_pool[pr.unesc_val.off : pr.unesc_val.off + pr.unesc_val.len])
			}
			for ki: u16 = 0; ki < pr.param_cnt; ki += 1 {
				pm := g_parser.params[pr.param_off + u32(ki)]
				h = fnv1a_u64(h, u64(pm.kind) | (u64(pm.val_cnt) << 8) | (u64(pm.pref_num) << 16))
			}
		}
	}
	return h
}
