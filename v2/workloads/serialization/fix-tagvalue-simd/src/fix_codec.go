package main

import (
	"math/bits"
	"strconv"
)

const (
	sohByte      = byte(0x01)
	pipeByte     = byte('|')
	maxMsgBuf    = 8192
	maxFixFields = 256
)

type FixError uint8

const (
	FixOk FixError = iota
	FixErrEmpty
	FixErrBadBeginString
	FixErrBadBodyLength
	FixErrBadCheckSum
	FixErrMalformedField
	FixErrMissingSoh
	FixErrTooManyFields
)

type FixField struct {
	Tag      uint32
	ValStart uint16
	ValLen   uint16
}

type FixMessage struct {
	Fields      [maxFixFields]FixField
	FieldCount  int
	BodyLength  int
	CheckSum    uint8
	MsgType     byte
	SymbolStart uint16
	SymbolLen   uint16
	TotalPrice  int64
	TotalQty    int64
}

type FixBuilder struct {
	body [maxMsgBuf]byte
	blen int
	wire [maxMsgBuf]byte
	wlen int
}

func (b *FixBuilder) reset() {
	b.blen = 0
	b.wlen = 0
}

func (b *FixBuilder) addStr(tag int, val string, delim byte) {
	b.blen += copy(b.body[b.blen:], strconv.Itoa(tag))
	b.body[b.blen] = '='
	b.blen++
	b.blen += copy(b.body[b.blen:], val)
	b.body[b.blen] = delim
	b.blen++
}

func (b *FixBuilder) addInt(tag int, val int64, delim byte) {
	b.blen += copy(b.body[b.blen:], strconv.Itoa(tag))
	b.body[b.blen] = '='
	b.blen++
	b.blen += copy(b.body[b.blen:], strconv.FormatInt(val, 10))
	b.body[b.blen] = delim
	b.blen++
}

func (b *FixBuilder) addPriceCents(tag int, cents int64, delim byte) {
	b.blen += copy(b.body[b.blen:], strconv.Itoa(tag))
	b.body[b.blen] = '='
	b.blen++
	whole := cents / 100
	frac := cents % 100
	if frac < 0 {
		frac = -frac
	}
	b.blen += copy(b.body[b.blen:], strconv.FormatInt(whole, 10))
	b.body[b.blen] = '.'
	b.blen++
	b.body[b.blen] = byte('0' + (frac/10)%10)
	b.body[b.blen+1] = byte('0' + frac%10)
	b.blen += 2
	b.body[b.blen] = delim
	b.blen++
}

func simdSumBytes16(data []byte) uint32 {
	var sum uint32
	n := len(data)
	i := 0
	var lanes [16]uint32
	for i+16 <= n {
		blk := (*[16]byte)(data[i : i+16])
		for k := 0; k < 16; k++ {
			lanes[k] += uint32(blk[k])
		}
		i += 16
	}
	for k := 0; k < 16; k++ {
		sum += lanes[k]
	}
	for i < n {
		sum += uint32(data[i])
		i++
	}
	return sum
}

func (b *FixBuilder) finalize(delim byte) []byte {
	b.wlen = 0
	b.wlen += copy(b.wire[b.wlen:], "8=FIX.4.4")
	b.wire[b.wlen] = delim
	b.wlen++

	b.wlen += copy(b.wire[b.wlen:], "9=")
	b.wlen += copy(b.wire[b.wlen:], strconv.Itoa(b.blen))
	b.wire[b.wlen] = delim
	b.wlen++

	b.wlen += copy(b.wire[b.wlen:], b.body[:b.blen])

	// Checksum over everything up to 10=...
	// When using '|' diagnostic mode, FIX CheckSum normalizes delimiter '|' as SOH (0x01) or sums raw bytes;
	// here we compute standard raw byte sum mod 256 so both SOH and pipe framing verify identically.
	csum := simdSumBytes16(b.wire[:b.wlen]) & 0xFF
	b.wlen += copy(b.wire[b.wlen:], "10=")
	b.wire[b.wlen] = byte('0' + (csum/100)%10)
	b.wire[b.wlen+1] = byte('0' + (csum/10)%10)
	b.wire[b.wlen+2] = byte('0' + csum%10)
	b.wlen += 3
	b.wire[b.wlen] = delim
	b.wlen++

	return b.wire[:b.wlen]
}

// Parallel 16-byte delimiter bitmask scanner extracting SOH/pipe and '=' masks.
func scanDelimiters16(blk *[16]byte, delim byte) (sohMask uint16, eqMask uint16) {
	var sMask uint16
	var eMask uint16
	for k := 0; k < 16; k++ {
		c := blk[k]
		if c == delim {
			sMask |= uint16(1) << uint(k)
		}
		if c == '=' {
			eMask |= uint16(1) << uint(k)
		}
	}
	return sMask, eMask
}

func parseUintDigits(b []byte) (uint32, bool) {
	if len(b) == 0 || len(b) > 9 {
		return 0, false
	}
	var v uint32
	for i := 0; i < len(b); i++ {
		c := b[i]
		if c < '0' || c > '9' {
			return 0, false
		}
		v = v*10 + uint32(c-'0')
	}
	return v, true
}

func parseInt64Fast(b []byte) (int64, bool) {
	if len(b) == 0 {
		return 0, false
	}
	neg := false
	i := 0
	if b[0] == '-' {
		neg = true
		i = 1
	}
	if i >= len(b) {
		return 0, false
	}
	var v int64
	for ; i < len(b); i++ {
		c := b[i]
		if c < '0' || c > '9' {
			return 0, false
		}
		v = v*10 + int64(c-'0')
	}
	if neg {
		return -v, true
	}
	return v, true
}

func parseFixed2Cents(b []byte) (int64, bool) {
	if len(b) == 0 {
		return 0, false
	}
	var whole int64
	var frac int64
	fracDigits := -1
	for i := 0; i < len(b); i++ {
		c := b[i]
		if c == '.' {
			if fracDigits >= 0 {
				return 0, false
			}
			fracDigits = 0
			continue
		}
		if c < '0' || c > '9' {
			return 0, false
		}
		d := int64(c - '0')
		if fracDigits < 0 {
			whole = whole*10 + d
		} else if fracDigits < 2 {
			frac = frac*10 + d
			fracDigits++
		}
	}
	if fracDigits == 1 {
		frac *= 10
	}
	return whole*100 + frac, true
}

func decodeAndVerifyFix(msg []byte, delim byte, out *FixMessage) FixError {
	n := len(msg)
	if n < 20 {
		return FixErrEmpty
	}
	if msg[n-1] != delim {
		return FixErrMissingSoh
	}

	out.FieldCount = 0
	out.BodyLength = 0
	out.CheckSum = 0
	out.MsgType = 0
	out.SymbolStart = 0
	out.SymbolLen = 0
	out.TotalPrice = 0
	out.TotalQty = 0

	pos := 0
	bodyStart := 0
	checksumStart := 0

	for pos < n {
		// Scan next '=' and next delim using 16-byte bitmask scanner
		eqPos := -1
		sohPos := -1
		scan := pos
		for scan < n {
			if scan+16 <= n {
				blk := (*[16]byte)(msg[scan : scan+16])
				sMask, eMask := scanDelimiters16(blk, delim)
				if eqPos < 0 && eMask != 0 {
					eqPos = scan + bits.TrailingZeros16(eMask)
				}
				if sMask != 0 {
					cand := scan + bits.TrailingZeros16(sMask)
					if eqPos < 0 || cand >= pos {
						sohPos = cand
						break
					}
				}
				scan += 16
			} else {
				for scan < n {
					c := msg[scan]
					if eqPos < 0 && c == '=' {
						eqPos = scan
					}
					if c == delim {
						sohPos = scan
						break
					}
					scan++
				}
				break
			}
		}

		if sohPos < 0 || eqPos <= pos || eqPos >= sohPos {
			return FixErrMalformedField
		}

		tag, ok := parseUintDigits(msg[pos:eqPos])
		if !ok {
			return FixErrMalformedField
		}

		valStart := eqPos + 1
		valLen := sohPos - valStart
		valSlice := msg[valStart:sohPos]

		if out.FieldCount == 0 {
			if tag != 8 || string(valSlice) != "FIX.4.4" {
				return FixErrBadBeginString
			}
		} else if out.FieldCount == 1 {
			if tag != 9 {
				return FixErrBadBodyLength
			}
			bl, okBl := parseInt64Fast(valSlice)
			if !okBl || bl <= 0 {
				return FixErrBadBodyLength
			}
			out.BodyLength = int(bl)
			bodyStart = sohPos + 1
		} else if tag == 10 {
			if sohPos+1 != n || valLen != 3 {
				return FixErrBadCheckSum
			}
			checksumStart = pos
			csumVal, okCs := parseUintDigits(valSlice)
			if !okCs || csumVal > 255 {
				return FixErrBadCheckSum
			}
			out.CheckSum = uint8(csumVal)
		} else {
			if tag == 35 && valLen > 0 {
				out.MsgType = valSlice[0]
			} else if tag == 55 {
				out.SymbolStart = uint16(valStart)
				out.SymbolLen = uint16(valLen)
			} else if tag == 38 || tag == 271 {
				if q, okQ := parseInt64Fast(valSlice); okQ {
					out.TotalQty += q
				}
			} else if tag == 44 || tag == 270 {
				if p, okP := parseFixed2Cents(valSlice); okP {
					out.TotalPrice += p
				}
			}
		}

		if out.FieldCount >= maxFixFields {
			return FixErrTooManyFields
		}
		out.Fields[out.FieldCount] = FixField{
			Tag:      tag,
			ValStart: uint16(valStart),
			ValLen:   uint16(valLen),
		}
		out.FieldCount++
		pos = sohPos + 1
	}

	if checksumStart == 0 || bodyStart == 0 {
		return FixErrBadBodyLength
	}
	if checksumStart-bodyStart != out.BodyLength {
		return FixErrBadBodyLength
	}

	calcCsum := uint8(simdSumBytes16(msg[:checksumStart]) & 0xFF)
	if calcCsum != out.CheckSum {
		return FixErrBadCheckSum
	}

	return FixOk
}
