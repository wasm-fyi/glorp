package main

type XorShift struct {
	s uint32
}

func (r *XorShift) Next() uint32 {
	x := r.s
	x ^= x << 13
	x ^= x >> 17
	x ^= x << 5
	r.s = x
	return x
}

func appendStr(buf []byte, pos int, s string) int {
	for i := 0; i < len(s) && pos < len(buf); i++ {
		buf[pos] = s[i]
		pos++
	}
	return pos
}

func appendUint(buf []byte, pos int, v uint32) int {
	var tmp [12]byte
	n := 0
	if v == 0 {
		if pos < len(buf) {
			buf[pos] = '0'
			return pos + 1
		}
		return pos
	}
	for v > 0 {
		tmp[n] = byte('0' + (v % 10))
		v /= 10
		n++
	}
	for i := n - 1; i >= 0 && pos < len(buf); i-- {
		buf[pos] = tmp[i]
		pos++
	}
	return pos
}

// buildTelemetryCorpus creates structured JSON-like sensor telemetry records (~6 KB).
func buildTelemetryCorpus(dst []byte) int {
	rng := XorShift{s: 0x4A1B2C3D}
	pos := 0
	nodes := [4]string{"edge-01", "edge-02", "core-07", "gw-west"}
	levels := [3]string{"INFO", "WARN", "TRACE"}
	metrics := [4]string{"cpu_pct", "mem_kb", "lat_us", "tx_pkts"}

	for seq := uint32(1000); pos < len(dst)-96; seq++ {
		r := rng.Next()
		pos = appendStr(dst, pos, "{\"seq\":")
		pos = appendUint(dst, pos, seq)
		pos = appendStr(dst, pos, ",\"node\":\"")
		pos = appendStr(dst, pos, nodes[r&3])
		pos = appendStr(dst, pos, "\",\"lvl\":\"")
		pos = appendStr(dst, pos, levels[(r>>4)%3])
		pos = appendStr(dst, pos, "\",\"")
		pos = appendStr(dst, pos, metrics[(r>>8)&3])
		pos = appendStr(dst, pos, "\":")
		pos = appendUint(dst, pos, ((r>>12)&255)+10)
		pos = appendStr(dst, pos, ",\"ok\":true}\n")
	}
	return pos
}

// buildMarkovProseCorpus creates English-like trigram-correlated prose (~6 KB).
func buildMarkovProseCorpus(dst []byte) int {
	rng := XorShift{s: 0x71E39A55}
	words := [16]string{
		"the ", "context ", "model ", "predicts ",
		"each ", "symbol ", "using ", "order ",
		"escape ", "counts ", "and ", "exact ",
		"range ", "coding ", "over ", "streams. ",
	}
	clauses := [6]string{
		"When the probability shifts, ",
		"In higher order tries, ",
		"Exclusion masks remove ",
		"Periodic rescaling adapts ",
		"Every byte is decoded ",
		"Deterministic checks verify ",
	}
	pos := 0
	for line := 0; pos < len(dst)-64; line++ {
		pos = appendStr(dst, pos, clauses[line%6])
		for w := 0; w < 6 && pos < len(dst)-24; w++ {
			idx := (rng.Next() + uint32(line*3+w)) & 15
			pos = appendStr(dst, pos, words[idx])
		}
		if pos < len(dst) {
			dst[pos] = '\n'
			pos++
		}
	}
	return pos
}

// buildBytecodeCorpus creates correlated VM instruction tuples (~5 KB).
func buildBytecodeCorpus(dst []byte) int {
	rng := XorShift{s: 0xCAFE5150}
	pos := 0
	// Correlated 4-byte instruction patterns: [op, regA, regB, imm]
	templates := [8][4]byte{
		{0x10, 0x01, 0x02, 0x00},
		{0x11, 0x02, 0x03, 0x04},
		{0x24, 0x01, 0x04, 0x08},
		{0x24, 0x02, 0x05, 0x0C},
		{0x38, 0x04, 0x01, 0x10},
		{0x42, 0x05, 0x02, 0x01},
		{0x50, 0x00, 0x01, 0xFF},
		{0x61, 0x03, 0x04, 0x20},
	}
	for pos+4 <= len(dst) {
		r := rng.Next()
		t := templates[(r>>2)&7]
		dst[pos] = t[0]
		dst[pos+1] = t[1] + byte((r>>8)&1)
		dst[pos+2] = t[2]
		dst[pos+3] = t[3] ^ byte((r>>16)&3)
		pos += 4
	}
	return pos
}

// buildWaveformCorpus creates smooth correlated 8-bit quantized sensor samples (~5 KB).
func buildWaveformCorpus(dst []byte) int {
	rng := XorShift{s: 0x13572468}
	val := int32(128)
	delta := int32(3)
	for i := 0; i < len(dst); i++ {
		r := int32(rng.Next()&7) - 3
		if val > 210 {
			delta = -4
		} else if val < 45 {
			delta = 4
		}
		val += delta + (r >> 1)
		if val < 0 {
			val = 0
		} else if val > 255 {
			val = 255
		}
		dst[i] = byte(val)
	}
	return len(dst)
}
