package main

import (
	"encoding/binary"
	"unicode/utf8"
	"unsafe"
)

const MaxVarInt = 268435455 // 0x0FFFFFFF

// EncodeVarInt writes an MQTT 5.0 Variable Byte Integer into dst and returns bytes written (0 if invalid).
func EncodeVarInt(dst []byte, v uint32) ([]byte, bool) {
	if v > MaxVarInt {
		return dst, false
	}
	for {
		b := byte(v & 0x7F)
		v >>= 7
		if v > 0 {
			b |= 0x80
		}
		dst = append(dst, b)
		if v == 0 {
			break
		}
	}
	return dst, true
}

// DecodeVarInt parses an MQTT 5.0 Variable Byte Integer, rejecting overlong or >4-byte encodings.
func DecodeVarInt(src []byte) (val uint32, n int, ok bool) {
	var mul uint32 = 1
	for i := 0; i < 4; i++ {
		if i >= len(src) {
			return 0, 0, false
		}
		b := src[i]
		val += uint32(b&0x7F) * mul
		if (b & 0x80) == 0 {
			// Reject non-minimal (overlong) encoding: trailing zero continuation byte
			if i > 0 && b == 0 {
				return 0, 0, false
			}
			return val, i + 1, true
		}
		mul <<= 7
	}
	return 0, 0, false
}

// ValidMQTTUTF8 checks MQTT 5.0 §1.5.4 UTF-8 String validity (no U+0000, valid UTF-8).
func ValidMQTTUTF8(b []byte) bool {
	if !utf8.Valid(b) {
		return false
	}
	for i := 0; i < len(b); i++ {
		if b[i] == 0 {
			return false
		}
	}
	return true
}

// ValidMQTTUTF8Str checks MQTT 5.0 §1.5.4 UTF-8 String validity without allocating.
func ValidMQTTUTF8Str(s string) bool {
	if !utf8.ValidString(s) {
		return false
	}
	for i := 0; i < len(s); i++ {
		if s[i] == 0 {
			return false
		}
	}
	return true
}

func AppendMQTTString(dst []byte, s string) ([]byte, bool) {
	if len(s) > 65535 || !ValidMQTTUTF8Str(s) {
		return dst, false
	}
	dst = append(dst, byte(len(s)>>8), byte(len(s)))
	dst = append(dst, s...)
	return dst, true
}

func ReadMQTTString(src []byte) (s string, n int, ok bool) {
	if len(src) < 2 {
		return "", 0, false
	}
	l := int(binary.BigEndian.Uint16(src[:2]))
	if 2+l > len(src) {
		return "", 0, false
	}
	raw := src[2 : 2+l]
	if !ValidMQTTUTF8(raw) {
		return "", 0, false
	}
	if len(raw) == 0 {
		return "", 2 + l, true
	}
	return unsafe.String(&raw[0], len(raw)), 2 + l, true
}

func AppendMQTTBinary(dst []byte, b []byte) ([]byte, bool) {
	if len(b) > 65535 {
		return dst, false
	}
	dst = append(dst, byte(len(b)>>8), byte(len(b)))
	dst = append(dst, b...)
	return dst, true
}

func ReadMQTTBinary(src []byte) (b []byte, n int, ok bool) {
	if len(src) < 2 {
		return nil, 0, false
	}
	l := int(binary.BigEndian.Uint16(src[:2]))
	if 2+l > len(src) {
		return nil, 0, false
	}
	return src[2 : 2+l], 2 + l, true
}
