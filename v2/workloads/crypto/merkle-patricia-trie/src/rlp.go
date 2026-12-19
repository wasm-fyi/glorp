package main

// RLP encoding/decoding and Ethereum Hex-Prefix (HP) nibble compact encoding (zero-alloc).

func writeRLPLen(dst []byte, pos int, length int, base byte) int {
	if length < 56 {
		dst[pos] = base + byte(length)
		return pos + 1
	}
	var lenBytes [8]byte
	n := 0
	v := length
	for v > 0 {
		lenBytes[7-n] = byte(v & 0xff)
		v >>= 8
		n++
	}
	dst[pos] = base + 55 + byte(n)
	pos++
	for i := 0; i < n; i++ {
		dst[pos+i] = lenBytes[8-n+i]
	}
	return pos + n
}

func writeRLPBytes(dst []byte, pos int, b []byte) int {
	if len(b) == 1 && b[0] < 0x80 {
		dst[pos] = b[0]
		return pos + 1
	}
	pos = writeRLPLen(dst, pos, len(b), 0x80)
	copy(dst[pos:], b)
	return pos + len(b)
}

func writeRLPList(dst []byte, payload []byte) int {
	pos := writeRLPLen(dst, 0, len(payload), 0xc0)
	copy(dst[pos:], payload)
	return pos + len(payload)
}

type rlpItem struct {
	isList  bool
	payload []byte
	raw     []byte
}

func decodeRLPItem(src []byte) (rlpItem, int, bool) {
	if len(src) == 0 {
		return rlpItem{}, 0, false
	}
	b := src[0]
	if b < 0x80 {
		return rlpItem{isList: false, payload: src[0:1], raw: src[0:1]}, 1, true
	}
	if b <= 0xb7 {
		l := int(b - 0x80)
		if 1+l > len(src) {
			return rlpItem{}, 0, false
		}
		if l == 1 && src[1] < 0x80 {
			return rlpItem{}, 0, false
		}
		return rlpItem{isList: false, payload: src[1 : 1+l], raw: src[:1+l]}, 1 + l, true
	}
	if b <= 0xbf {
		lenBytes := int(b - 0xb7)
		if 1+lenBytes > len(src) {
			return rlpItem{}, 0, false
		}
		l := 0
		for i := 0; i < lenBytes; i++ {
			l = (l << 8) | int(src[1+i])
		}
		if l < 56 || 1+lenBytes+l > len(src) {
			return rlpItem{}, 0, false
		}
		start := 1 + lenBytes
		return rlpItem{isList: false, payload: src[start : start+l], raw: src[:start+l]}, start + l, true
	}
	if b <= 0xf7 {
		l := int(b - 0xc0)
		if 1+l > len(src) {
			return rlpItem{}, 0, false
		}
		return rlpItem{isList: true, payload: src[1 : 1+l], raw: src[:1+l]}, 1 + l, true
	}
	lenBytes := int(b - 0xf7)
	if 1+lenBytes > len(src) {
		return rlpItem{}, 0, false
	}
	l := 0
	for i := 0; i < lenBytes; i++ {
		l = (l << 8) | int(src[1+i])
	}
	if l < 56 || 1+lenBytes+l > len(src) {
		return rlpItem{}, 0, false
	}
	start := 1 + lenBytes
	return rlpItem{isList: true, payload: src[start : start+l], raw: src[:start+l]}, start + l, true
}

func decodeRLPListItems(rawList []byte, out []rlpItem) (int, bool) {
	item, consumed, ok := decodeRLPItem(rawList)
	if !ok || !item.isList || consumed != len(rawList) {
		return 0, false
	}
	p := item.payload
	cnt := 0
	for len(p) > 0 {
		if cnt >= len(out) {
			return 0, false
		}
		elem, c, ok2 := decodeRLPItem(p)
		if !ok2 {
			return 0, false
		}
		out[cnt] = elem
		cnt++
		p = p[c:]
	}
	return cnt, true
}

func keyToNibbles(key []byte, dst []byte) int {
	pos := 0
	for i := 0; i < len(key); i++ {
		b := key[i]
		dst[pos] = b >> 4
		dst[pos+1] = b & 0x0f
		pos += 2
	}
	return pos
}

func compactEncode(nibbles []byte, isLeaf bool, dst []byte) int {
	var flags byte
	if isLeaf {
		flags = 2
	}
	pos := 0
	if len(nibbles)&1 != 0 {
		flags |= 1
		dst[pos] = (flags << 4) | nibbles[0]
		pos++
		for i := 1; i < len(nibbles); i += 2 {
			dst[pos] = (nibbles[i] << 4) | nibbles[i+1]
			pos++
		}
	} else {
		dst[pos] = flags << 4
		pos++
		for i := 0; i < len(nibbles); i += 2 {
			dst[pos] = (nibbles[i] << 4) | nibbles[i+1]
			pos++
		}
	}
	return pos
}

func compactDecode(encoded []byte, dst []byte) (int, bool, bool) {
	if len(encoded) == 0 {
		return 0, false, false
	}
	first := encoded[0]
	flags := first >> 4
	isLeaf := (flags & 2) != 0
	isOdd := (flags & 1) != 0
	pos := 0
	if isOdd {
		dst[pos] = first & 0x0f
		pos++
	}
	for i := 1; i < len(encoded); i++ {
		dst[pos] = encoded[i] >> 4
		dst[pos+1] = encoded[i] & 0x0f
		pos += 2
	}
	return pos, isLeaf, true
}
