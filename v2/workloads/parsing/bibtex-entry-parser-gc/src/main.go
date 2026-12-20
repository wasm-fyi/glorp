package main

var gSrcBuf [16384]byte

func copyToSrc(s string) []byte {
	n := len(s)
	if n > len(gSrcBuf) {
		n = len(gSrcBuf)
	}
	for i := 0; i < n; i++ {
		gSrcBuf[i] = s[i]
	}
	return gSrcBuf[:n]
}

func fnvMixBytes(h uint64, b []byte) uint64 {
	for i := 0; i < len(b); i++ {
		h ^= uint64(b[i])
		h *= 1099511628211
	}
	return h
}

func fnvMixU64(h, v uint64) uint64 {
	for i := 0; i < 8; i++ {
		h ^= (v >> uint(i*8)) & 0xFF
		h *= 1099511628211
	}
	return h
}

func runBibTeXKAT() uint64 {
	gParser.Reset(copyToSrc(katBibTeX))
	n := gParser.ParseAll()
	if n != 1 {
		return 0xDEAD0001
	}
	e := gParser.entries[0]
	if e.Kind != KindInproceedings || e.AuthorCnt != 3 {
		return 0xDEAD0002
	}
	if !bytesEqualASCII(gParser.spanBytes(e.CiteKey), []byte("smith2025simd")) {
		return 0xDEAD0003
	}
	// Verify `{Barnes and Noble}` was kept intact as author 0
	a0 := gParser.spanBytes(gParser.authors[e.AuthorOff])
	if !bytesEqualASCII(a0, []byte("{Barnes and Noble}")) {
		return 0xDEAD0004
	}
	// Verify `#` concatenation expanded `conf # " (2025)"` -> `Proceedings of the {PLDI} Symposium (2025)`
	foundBooktitle := false
	for i := uint32(0); i < e.FieldCount; i++ {
		f := gParser.fields[e.FieldStart+i]
		if bytesEqualASCII(gParser.spanBytes(f.Name), []byte("booktitle")) {
			if !bytesEqualASCII(gParser.spanBytes(f.Val), []byte("Proceedings of the {PLDI} Symposium (2025)")) {
				return 0xDEAD0005
			}
			foundBooktitle = true
		}
	}
	if !foundBooktitle {
		return 0xDEAD0006
	}
	return 0
}

func hashParsedState(h uint64) uint64 {
	h = fnvMixU64(h, uint64(gParser.entryCount))
	h = fnvMixU64(h, uint64(gParser.macroCount))
	for i := 0; i < gParser.entryCount; i++ {
		e := gParser.entries[i]
		h = fnvMixU64(h, uint64(e.Kind))
		h = fnvMixBytes(h, gParser.spanBytes(e.CiteKey))
		h = fnvMixU64(h, uint64(e.FieldCount))
		h = fnvMixU64(h, uint64(e.AuthorCnt))
		for j := uint32(0); j < e.FieldCount; j++ {
			f := gParser.fields[e.FieldStart+j]
			h = fnvMixBytes(h, gParser.spanBytes(f.Name))
			h = fnvMixBytes(h, gParser.spanBytes(f.Val))
		}
		for a := uint32(0); a < e.AuthorCnt; a++ {
			au := gParser.authors[e.AuthorOff+a]
			h = fnvMixBytes(h, gParser.spanBytes(au))
		}
	}
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if kat := runBibTeXKAT(); kat != 0 {
		return kat
	}

	var h uint64 = 14695981039346656037
	src := copyToSrc(corpusBibTeX)
	for round := 0; round < 20; round++ {
		gParser.Reset(src)
		gParser.ParseAll()
		h = hashParsedState(h)
	}
	return h
}

func main() {}
