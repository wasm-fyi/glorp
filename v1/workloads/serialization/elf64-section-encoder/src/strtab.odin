package main

MAX_STRTAB_BYTES :: 8192
MAX_STRTAB_BUCKETS :: 512 // power of two

Strtab_Entry :: struct {
	off:  u32,
	len:  u32,
	hash: u32,
	used: bool,
}

// Deduplicated ELF string table (.strtab / .shstrtab) with open-addressed hash table
// and mandatory leading NUL byte at offset 0.
String_Pool :: struct {
	data:    [MAX_STRTAB_BYTES]u8,
	len:     u32,
	buckets: [MAX_STRTAB_BUCKETS]Strtab_Entry,
	count:   u32,
}

strtab_init :: proc "contextless" (sp: ^String_Pool) {
	sp.data[0] = 0
	sp.len = 1
	sp.count = 0
	for i := 0; i < MAX_STRTAB_BUCKETS; i += 1 {
		sp.buckets[i].used = false
	}
}

fnv1a32_str :: proc "contextless" (s: string) -> u32 {
	h: u32 = 2166136261
	for i := 0; i < len(s); i += 1 {
		h ~= u32(s[i])
		h *= 16777619
	}
	return h
}

strtab_intern :: proc "contextless" (sp: ^String_Pool, s: string) -> (u32, bool) {
	if len(s) == 0 {
		return 0, true
	}
	h := fnv1a32_str(s)
	mask := u32(MAX_STRTAB_BUCKETS - 1)
	slot := h & mask

	for probe := 0; probe < MAX_STRTAB_BUCKETS; probe += 1 {
		b := &sp.buckets[slot]
		if !b.used {
			// Insert new string
			need := u32(len(s)) + 1
			if sp.len + need > MAX_STRTAB_BYTES {
				return 0, false
			}
			off := sp.len
			for i := 0; i < len(s); i += 1 {
				sp.data[off + u32(i)] = s[i]
			}
			sp.data[off + u32(len(s))] = 0
			sp.len += need

			b.off = off
			b.len = u32(len(s))
			b.hash = h
			b.used = true
			sp.count += 1
			return off, true
		}

		if b.hash == h && b.len == u32(len(s)) {
			eq := true
			for i := 0; i < len(s); i += 1 {
				if sp.data[b.off + u32(i)] != s[i] {
					eq = false
					break
				}
			}
			if eq {
				return b.off, true
			}
		}

		slot = (slot + 1) & mask
	}
	return 0, false
}
