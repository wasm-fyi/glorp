package main

import (
	"unicode/utf16"
	"unicode/utf8"
)

func parseHex4(src string, off int) (uint16, bool) {
	if off+4 > len(src) {
		return 0, false
	}
	var v uint16
	for i := 0; i < 4; i++ {
		c := src[off+i]
		v <<= 4
		switch {
		case c >= '0' && c <= '9':
			v |= uint16(c - '0')
		case c >= 'a' && c <= 'f':
			v |= uint16(c - 'a' + 10)
		case c >= 'A' && c <= 'F':
			v |= uint16(c - 'A' + 10)
		default:
			return 0, false
		}
	}
	return v, true
}

func isHighSurrogate(u uint16) bool {
	return u >= 0xD800 && u <= 0xDBFF
}

func isLowSurrogate(u uint16) bool {
	return u >= 0xDC00 && u <= 0xDFFF
}

func combineSurrogatePair(hi, lo uint16) rune {
	return utf16.DecodeRune(rune(hi), rune(lo))
}

func appendUTF8RuneToArena(a *DomArena, r rune) bool {
	if !utf8.ValidRune(r) {
		return false
	}
	var buf [4]byte
	n := utf8.EncodeRune(buf[:], r)
	if int(a.StrLen)+n > MaxStrBuf {
		return false
	}
	for i := 0; i < n; i++ {
		a.StrData[a.StrLen] = buf[i]
		a.StrLen++
	}
	return true
}

func validateUTF8Sequence(src string, pos int) (int, bool) {
	r, size := utf8.DecodeRuneInString(src[pos:])
	if r == utf8.RuneError && size <= 1 {
		if size != 3 {
			return 0, false
		}
	}
	return size, true
}
