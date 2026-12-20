package main

import (
	"math"
)

type ParseErr uint8

const (
	ErrOK ParseErr = iota
	ErrUnexpectedEOF
	ErrInvalidSyntax
	ErrInvalidString
	ErrInvalidEscape
	ErrInvalidSurrogate
	ErrInvalidUTF8
	ErrInvalidNumber
	ErrMaxDepth
	ErrTrailingData
	ErrArenaFull
)

type Parser struct {
	src   string
	pos   int
	arena *DomArena
	err   ParseErr
}

func isWs(b byte) bool {
	return b == ' ' || b == '\t' || b == '\n' || b == '\r'
}

func (p *Parser) skipWs() {
	for p.pos < len(p.src) && isWs(p.src[p.pos]) {
		p.pos++
	}
}

func (p *Parser) parseStringIntoArena() (uint32, uint32, bool) {
	if p.pos >= len(p.src) || p.src[p.pos] != '"' {
		p.err = ErrInvalidSyntax
		return 0, 0, false
	}
	p.pos++

	startOff := p.arena.StrLen

	for p.pos < len(p.src) {
		b := p.src[p.pos]
		if b == '"' {
			p.pos++
			return startOff, p.arena.StrLen - startOff, true
		}
		if b < 0x20 {
			p.err = ErrInvalidString
			return 0, 0, false
		}
		if b == '\\' {
			p.pos++
			if p.pos >= len(p.src) {
				p.err = ErrUnexpectedEOF
				return 0, 0, false
			}
			esc := p.src[p.pos]
			p.pos++
			var outByte byte
			switch esc {
			case '"':
				outByte = '"'
			case '\\':
				outByte = '\\'
			case '/':
				outByte = '/'
			case 'b':
				outByte = '\b'
			case 'f':
				outByte = '\f'
			case 'n':
				outByte = '\n'
			case 'r':
				outByte = '\r'
			case 't':
				outByte = '\t'
			case 'u':
				u1, ok := parseHex4(p.src, p.pos)
				if !ok {
					p.err = ErrInvalidEscape
					return 0, 0, false
				}
				p.pos += 4
				var r rune
				if isHighSurrogate(u1) {
					if p.pos+6 > len(p.src) || p.src[p.pos] != '\\' || p.src[p.pos+1] != 'u' {
						p.err = ErrInvalidSurrogate
						return 0, 0, false
					}
					u2, ok2 := parseHex4(p.src, p.pos+2)
					if !ok2 || !isLowSurrogate(u2) {
						p.err = ErrInvalidSurrogate
						return 0, 0, false
					}
					p.pos += 6
					r = combineSurrogatePair(u1, u2)
				} else if isLowSurrogate(u1) {
					p.err = ErrInvalidSurrogate
					return 0, 0, false
				} else {
					r = rune(u1)
				}
				if int(p.arena.StrLen)+4 > MaxStrBuf {
					p.err = ErrArenaFull
					return 0, 0, false
				}
				if !appendUTF8RuneToArena(p.arena, r) {
					p.err = ErrInvalidSurrogate
					return 0, 0, false
				}
				continue
			default:
				p.err = ErrInvalidEscape
				return 0, 0, false
			}
			if int(p.arena.StrLen)+1 > MaxStrBuf {
				p.err = ErrArenaFull
				return 0, 0, false
			}
			p.arena.StrData[p.arena.StrLen] = outByte
			p.arena.StrLen++
			continue
		}

		if b < 0x80 {
			if int(p.arena.StrLen)+1 > MaxStrBuf {
				p.err = ErrArenaFull
				return 0, 0, false
			}
			p.arena.StrData[p.arena.StrLen] = b
			p.arena.StrLen++
			p.pos++
		} else {
			sz, ok := validateUTF8Sequence(p.src, p.pos)
			if !ok {
				p.err = ErrInvalidUTF8
				return 0, 0, false
			}
			if int(p.arena.StrLen)+sz > MaxStrBuf {
				p.err = ErrArenaFull
				return 0, 0, false
			}
			for k := 0; k < sz; k++ {
				p.arena.StrData[p.arena.StrLen] = p.src[p.pos+k]
				p.arena.StrLen++
			}
			p.pos += sz
		}
	}

	p.err = ErrUnexpectedEOF
	return 0, 0, false
}

func scalePow10(val float64, exp int) float64 {
	if exp == 0 || val == 0 {
		return val
	}
	pow10Tab := [23]float64{
		1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7,
		1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15,
		1e16, 1e17, 1e18, 1e19, 1e20, 1e21, 1e22,
	}
	if exp > 0 {
		if exp < len(pow10Tab) {
			return val * pow10Tab[exp]
		}
		return val * math.Pow10(exp)
	}
	neg := -exp
	if neg < len(pow10Tab) {
		return val / pow10Tab[neg]
	}
	return val * math.Pow10(exp)
}

func (p *Parser) parseNumber() (int32, bool) {
	neg := false
	if p.src[p.pos] == '-' {
		neg = true
		p.pos++
		if p.pos >= len(p.src) {
			p.err = ErrInvalidNumber
			return -1, false
		}
	}

	var mant uint64
	var mantDigits int
	var extraIntDigits int
	var overflowI64 bool

	if p.src[p.pos] == '0' {
		p.pos++
		if p.pos < len(p.src) && p.src[p.pos] >= '0' && p.src[p.pos] <= '9' {
			p.err = ErrInvalidNumber
			return -1, false
		}
	} else if p.src[p.pos] >= '1' && p.src[p.pos] <= '9' {
		for p.pos < len(p.src) && p.src[p.pos] >= '0' && p.src[p.pos] <= '9' {
			d := uint64(p.src[p.pos] - '0')
			if mantDigits < 19 {
				if mant > (9223372036854775807-d)/10 {
					overflowI64 = true
				}
				mant = mant*10 + d
				mantDigits++
			} else {
				overflowI64 = true
				extraIntDigits++
			}
			p.pos++
		}
	} else {
		p.err = ErrInvalidNumber
		return -1, false
	}

	isFloat := false
	fracDigits := 0
	if p.pos < len(p.src) && p.src[p.pos] == '.' {
		isFloat = true
		p.pos++
		if p.pos >= len(p.src) || p.src[p.pos] < '0' || p.src[p.pos] > '9' {
			p.err = ErrInvalidNumber
			return -1, false
		}
		for p.pos < len(p.src) && p.src[p.pos] >= '0' && p.src[p.pos] <= '9' {
			if mantDigits < 19 {
				mant = mant*10 + uint64(p.src[p.pos]-'0')
				mantDigits++
				fracDigits++
			}
			p.pos++
		}
	}

	expVal := 0
	if p.pos < len(p.src) && (p.src[p.pos] == 'e' || p.src[p.pos] == 'E') {
		isFloat = true
		p.pos++
		expNeg := false
		if p.pos < len(p.src) && (p.src[p.pos] == '+' || p.src[p.pos] == '-') {
			expNeg = p.src[p.pos] == '-'
			p.pos++
		}
		if p.pos >= len(p.src) || p.src[p.pos] < '0' || p.src[p.pos] > '9' {
			p.err = ErrInvalidNumber
			return -1, false
		}
		for p.pos < len(p.src) && p.src[p.pos] >= '0' && p.src[p.pos] <= '9' {
			if expVal < 10000 {
				expVal = expVal*10 + int(p.src[p.pos]-'0')
			}
			p.pos++
		}
		if expNeg {
			expVal = -expVal
		}
	}

	if !isFloat && !overflowI64 {
		id, ok := p.arena.AllocNode(KindInt)
		if !ok {
			p.err = ErrArenaFull
			return -1, false
		}
		if neg {
			p.arena.Nodes[id].IntVal = -int64(mant)
		} else {
			p.arena.Nodes[id].IntVal = int64(mant)
		}
		return id, true
	}

	fv := scalePow10(float64(mant), expVal+extraIntDigits-fracDigits)
	if neg {
		fv = -fv
	}
	if math.IsInf(fv, 0) || math.IsNaN(fv) {
		p.err = ErrInvalidNumber
		return -1, false
	}
	id, ok := p.arena.AllocNode(KindFloat)
	if !ok {
		p.err = ErrArenaFull
		return -1, false
	}
	p.arena.Nodes[id].FloatBits = math.Float64bits(fv)
	return id, true
}
