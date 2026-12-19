package main

import (
	"bytes"
)

type ibanCountryLen struct {
	code   [2]byte
	length int
}

var ibanCountryLengths = [...]ibanCountryLen{
	{[2]byte{'A', 'T'}, 20},
	{[2]byte{'B', 'E'}, 16},
	{[2]byte{'C', 'H'}, 21},
	{[2]byte{'D', 'E'}, 22},
	{[2]byte{'D', 'K'}, 18},
	{[2]byte{'E', 'S'}, 24},
	{[2]byte{'F', 'I'}, 18},
	{[2]byte{'F', 'R'}, 27},
	{[2]byte{'G', 'B'}, 22},
	{[2]byte{'I', 'E'}, 22},
	{[2]byte{'I', 'T'}, 27},
	{[2]byte{'L', 'U'}, 20},
	{[2]byte{'N', 'L'}, 18},
	{[2]byte{'N', 'O'}, 15},
	{[2]byte{'P', 'L'}, 28},
	{[2]byte{'P', 'T'}, 25},
	{[2]byte{'S', 'E'}, 24},
}

func isUpperAlpha(b byte) bool {
	return b >= 'A' && b <= 'Z'
}

func isDigit(b byte) bool {
	return b >= '0' && b <= '9'
}

func isAlphaNumUpper(b byte) bool {
	return isUpperAlpha(b) || isDigit(b)
}

func isHexChar(b byte) bool {
	return isDigit(b) || (b >= 'a' && b <= 'f') || (b >= 'A' && b <= 'F')
}

// ValidateIBAN checks ISO 13616 country length, check digits, and mod-97 == 1.
func ValidateIBAN(raw []byte) bool {
	b := bytes.TrimSpace(raw)
	n := len(b)
	if n < 15 || n > 34 {
		return false
	}
	if !isUpperAlpha(b[0]) || !isUpperAlpha(b[1]) {
		return false
	}
	if !isDigit(b[2]) || !isDigit(b[3]) {
		return false
	}
	// Check known SEPA/EU country length if listed
	for i := 0; i < len(ibanCountryLengths); i++ {
		if ibanCountryLengths[i].code[0] == b[0] && ibanCountryLengths[i].code[1] == b[1] {
			if n != ibanCountryLengths[i].length {
				return false
			}
			break
		}
	}

	// Streaming mod-97 over rearranged IBAN (b[4:] followed by b[0:4])
	rem := 0
	for pass := 0; pass < 2; pass++ {
		start, end := 4, n
		if pass == 1 {
			start, end = 0, 4
		}
		for i := start; i < end; i++ {
			ch := b[i]
			if isDigit(ch) {
				rem = (rem*10 + int(ch-'0')) % 97
			} else if isUpperAlpha(ch) {
				val := int(ch-'A') + 10
				rem = (rem*10 + val/10) % 97
				rem = (rem*10 + val%10) % 97
			} else {
				return false
			}
		}
	}
	return rem == 1
}

// ComputeIBANCheckDigits computes the two ISO 7064 mod-97 check digits for BBAN.
func ComputeIBANCheckDigits(country [2]byte, bban []byte) (byte, byte) {
	rem := 0
	for i := 0; i < len(bban); i++ {
		ch := bban[i]
		if isDigit(ch) {
			rem = (rem*10 + int(ch-'0')) % 97
		} else {
			val := int(ch-'A') + 10
			rem = (rem*10 + val/10) % 97
			rem = (rem*10 + val%10) % 97
		}
	}
	for i := 0; i < 2; i++ {
		val := int(country[i]-'A') + 10
		rem = (rem*10 + val/10) % 97
		rem = (rem*10 + val%10) % 97
	}
	rem = (rem * 100) % 97
	chk := 98 - rem
	return byte('0' + chk/10), byte('0' + chk%10)
}

// ValidateBIC validates ISO 9362 8- or 11-character Business Identifier Code.
func ValidateBIC(raw []byte) bool {
	b := bytes.TrimSpace(raw)
	n := len(b)
	if n != 8 && n != 11 {
		return false
	}
	for i := 0; i < 6; i++ {
		if !isUpperAlpha(b[i]) {
			return false
		}
	}
	for i := 6; i < n; i++ {
		if !isAlphaNumUpper(b[i]) {
			return false
		}
	}
	return true
}

// ValidateUETR validates RFC 4122 UUID v4 format (8-4-4-4-12 with version 4 & variant 8..b).
func ValidateUETR(raw []byte) bool {
	b := bytes.TrimSpace(raw)
	if len(b) != 36 {
		return false
	}
	for i := 0; i < 36; i++ {
		if i == 8 || i == 13 || i == 18 || i == 23 {
			if b[i] != '-' {
				return false
			}
		} else if !isHexChar(b[i]) {
			return false
		}
	}
	if b[14] != '4' {
		return false
	}
	v := b[19]
	return v == '8' || v == '9' || v == 'a' || v == 'b' || v == 'A' || v == 'B'
}

// CurrencyCode returns canonical 0..4 index for EUR, USD, GBP, CHF, JPY or -1.
func CurrencyCode(ccy []byte) int {
	c := bytes.TrimSpace(ccy)
	if len(c) != 3 {
		return -1
	}
	if c[0] == 'E' && c[1] == 'U' && c[2] == 'R' {
		return 0
	}
	if c[0] == 'U' && c[1] == 'S' && c[2] == 'D' {
		return 1
	}
	if c[0] == 'G' && c[1] == 'B' && c[2] == 'P' {
		return 2
	}
	if c[0] == 'C' && c[1] == 'H' && c[2] == 'F' {
		return 3
	}
	if c[0] == 'J' && c[1] == 'P' && c[2] == 'Y' {
		return 4
	}
	return -1
}

// ParseAmountMinor parses decimal amount string into integer minor units (10^-2, or 10^0 for JPY).
func ParseAmountMinor(raw []byte, ccyIdx int) (int64, bool) {
	b := bytes.TrimSpace(raw)
	if len(b) == 0 || ccyIdx < 0 {
		return 0, false
	}
	maxFrac := 2
	if ccyIdx == 4 {
		maxFrac = 0 // JPY has 0 decimal places in ISO 4217
	}
	var whole int64
	var frac int64
	fracDigits := 0
	seenDot := false
	seenDigit := false
	for i := 0; i < len(b); i++ {
		ch := b[i]
		if ch == '.' {
			if seenDot || maxFrac == 0 {
				return 0, false
			}
			seenDot = true
		} else if isDigit(ch) {
			seenDigit = true
			d := int64(ch - '0')
			if !seenDot {
				if whole > 9_000_000_000_000 {
					return 0, false
				}
				whole = whole*10 + d
			} else {
				fracDigits++
				if fracDigits > maxFrac {
					return 0, false
				}
				frac = frac*10 + d
			}
		} else {
			return 0, false
		}
	}
	if !seenDigit {
		return 0, false
	}
	if maxFrac == 2 {
		if fracDigits == 0 {
			frac = 0
		} else if fracDigits == 1 {
			frac *= 10
		}
		return whole*100 + frac, true
	}
	return whole, true
}
