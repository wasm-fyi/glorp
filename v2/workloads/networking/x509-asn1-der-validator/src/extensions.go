package main

import (
	"bytes"
	"strings"
)

const (
	KeyUsageDigitalSig  uint16 = 1 << 0
	KeyUsageContentComm uint16 = 1 << 1
	KeyUsageKeyEnciph   uint16 = 1 << 2
	KeyUsageDataEnciph  uint16 = 1 << 3
	KeyUsageKeyAgree    uint16 = 1 << 4
	KeyUsageKeyCertSign uint16 = 1 << 5
	KeyUsageCRLSign     uint16 = 1 << 6
)

type SanIP struct {
	Data [16]byte
	Len  uint8
}

type ExtensionsInfo struct {
	HasBasicConstraints bool
	IsCA                bool
	HasPathLen          bool
	PathLen             int64

	HasKeyUsage bool
	KeyUsage    uint16

	HasSAN     bool
	SanDNS     [8]string
	SanDNSLen  int
	SanIPs     [4]SanIP
	SanIPLen   int

	HasExtKeyUsage bool
	EkuServerAuth  bool
	EkuClientAuth  bool

	HasSKI bool
	SKI    [32]byte
	SKILen int

	HasAKI bool
	AKI    [32]byte
	AKILen int
}

const (
	ExtOK = iota
	ExtErrSyntax
	ExtErrDuplicate
	ExtErrUnknownCritical
)

func ParseExtensions(extSeqBytes []byte, stack *DerCursorStack) (ExtensionsInfo, int) {
	var info ExtensionsInfo
	if stack.Push(extSeqBytes) != DerOK {
		return info, ExtErrSyntax
	}
	defer func() { _ = stack.Pop() }()

	var seenMask uint32
	cur := stack.Top()
	for cur.Remaining() > 0 {
		extTLV, err := cur.ReadExpect(TagSequence)
		if err != DerOK {
			return info, ExtErrSyntax
		}
		if stack.Push(extTLV.Value) != DerOK {
			return info, ExtErrSyntax
		}
		ec := stack.Top()

		oidTLV, err := ec.ReadExpect(TagOID)
		if err != DerOK || ValidateDerOID(oidTLV.Value) != DerOK {
			return info, ExtErrSyntax
		}
		kind := LookupOID(oidTLV.Value)

		critical := false
		if nextTag, ok := ec.PeekTag(); ok && nextTag == TagBoolean {
			boolTLV, bErr := ec.ReadExpect(TagBoolean)
			if bErr != DerOK {
				return info, ExtErrSyntax
			}
			bv, vErr := ValidateDerBool(boolTLV.Value)
			if vErr != DerOK {
				return info, ExtErrSyntax
			}
			// DER rule: DEFAULT FALSE must NOT be encoded explicitly if false
			if !bv {
				return info, ExtErrSyntax
			}
			critical = true
		}

		valTLV, err := ec.ReadExpect(TagOctetString)
		if err != DerOK || stack.Pop() != DerOK {
			return info, ExtErrSyntax
		}

		switch kind {
		case OidBasicConstraints:
			if (seenMask & (1 << 0)) != 0 {
				return info, ExtErrDuplicate
			}
			seenMask |= 1 << 0
			if parseBasicConstraints(valTLV.Value, stack, &info) != DerOK {
				return info, ExtErrSyntax
			}
		case OidKeyUsage:
			if (seenMask & (1 << 1)) != 0 {
				return info, ExtErrDuplicate
			}
			seenMask |= 1 << 1
			if parseKeyUsage(valTLV.Value, &info) != DerOK {
				return info, ExtErrSyntax
			}
		case OidSubjectAltName:
			if (seenMask & (1 << 2)) != 0 {
				return info, ExtErrDuplicate
			}
			seenMask |= 1 << 2
			if parseSAN(valTLV.Value, stack, &info) != DerOK {
				return info, ExtErrSyntax
			}
		case OidExtKeyUsage:
			if (seenMask & (1 << 3)) != 0 {
				return info, ExtErrDuplicate
			}
			seenMask |= 1 << 3
			if parseEKU(valTLV.Value, stack, &info) != DerOK {
				return info, ExtErrSyntax
			}
		case OidSubjectKeyId:
			if (seenMask & (1 << 4)) != 0 {
				return info, ExtErrDuplicate
			}
			seenMask |= 1 << 4
			if parseSKI(valTLV.Value, &info) != DerOK {
				return info, ExtErrSyntax
			}
		case OidAuthorityKeyId:
			if (seenMask & (1 << 5)) != 0 {
				return info, ExtErrDuplicate
			}
			seenMask |= 1 << 5
			if parseAKI(valTLV.Value, stack, &info) != DerOK {
				return info, ExtErrSyntax
			}
		default:
			if critical {
				return info, ExtErrUnknownCritical
			}
		}
	}
	return info, ExtOK
}

func parseBasicConstraints(raw []byte, stack *DerCursorStack, info *ExtensionsInfo) int {
	c := DerCursor{Data: raw}
	seq, err := c.ReadExpect(TagSequence)
	if err != DerOK || c.Remaining() != 0 {
		return DerErrTrailingBytes
	}
	if stack.Push(seq.Value) != DerOK {
		return DerErrStackDepth
	}
	sc := stack.Top()
	info.HasBasicConstraints = true
	if tag, ok := sc.PeekTag(); ok && tag == TagBoolean {
		bt, bErr := sc.ReadExpect(TagBoolean)
		if bErr != DerOK {
			return bErr
		}
		v, vErr := ValidateDerBool(bt.Value)
		if vErr != DerOK || !v {
			return DerErrNonCanonicalBool
		}
		info.IsCA = true
	}
	if tag, ok := sc.PeekTag(); ok && tag == TagInteger {
		if !info.IsCA {
			return DerErrUnexpectedTag
		}
		it, iErr := sc.ReadExpect(TagInteger)
		if iErr != DerOK {
			return iErr
		}
		pl, pErr := ValidateDerSmallInt(it.Value)
		if pErr != DerOK || pl < 0 {
			return DerErrNonCanonicalInt
		}
		info.HasPathLen = true
		info.PathLen = pl
	}
	return stack.Pop()
}

func parseKeyUsage(raw []byte, info *ExtensionsInfo) int {
	c := DerCursor{Data: raw}
	bs, err := c.ReadExpect(TagBitString)
	if err != DerOK || c.Remaining() != 0 {
		return DerErrTrailingBytes
	}
	bits, _, bErr := ValidateDerBitString(bs.Value)
	if bErr != DerOK || len(bits) == 0 {
		return DerErrInvalidBitString
	}
	var mask uint16
	for i := 0; i < 8; i++ {
		if (bits[0] & (0x80 >> uint(i))) != 0 {
			mask |= 1 << uint(i)
		}
	}
	info.HasKeyUsage = true
	info.KeyUsage = mask
	return DerOK
}

func parseSAN(raw []byte, stack *DerCursorStack, info *ExtensionsInfo) int {
	c := DerCursor{Data: raw}
	seq, err := c.ReadExpect(TagSequence)
	if err != DerOK || c.Remaining() != 0 {
		return DerErrTrailingBytes
	}
	if stack.Push(seq.Value) != DerOK {
		return DerErrStackDepth
	}
	sc := stack.Top()
	info.HasSAN = true
	for sc.Remaining() > 0 {
		gn, gErr := sc.ReadTLV()
		if gErr != DerOK {
			return gErr
		}
		switch gn.Tag {
		case 0x82: // dNSName [2] IMPLICIT IA5String
			if info.SanDNSLen < 8 {
				info.SanDNS[info.SanDNSLen] = strings.ToLower(string(gn.Value))
				info.SanDNSLen++
			}
		case 0x87: // iPAddress [7] IMPLICIT OCTET STRING
			if len(gn.Value) != 4 && len(gn.Value) != 16 {
				return DerErrLengthOverflow
			}
			if info.SanIPLen < 4 {
				var ip SanIP
				ip.Len = uint8(len(gn.Value))
				copy(ip.Data[:], gn.Value)
				info.SanIPs[info.SanIPLen] = ip
				info.SanIPLen++
			}
		}
	}
	return stack.Pop()
}

func parseEKU(raw []byte, stack *DerCursorStack, info *ExtensionsInfo) int {
	c := DerCursor{Data: raw}
	seq, err := c.ReadExpect(TagSequence)
	if err != DerOK || c.Remaining() != 0 {
		return DerErrTrailingBytes
	}
	if stack.Push(seq.Value) != DerOK {
		return DerErrStackDepth
	}
	sc := stack.Top()
	info.HasExtKeyUsage = true
	for sc.Remaining() > 0 {
		ot, oErr := sc.ReadExpect(TagOID)
		if oErr != DerOK || ValidateDerOID(ot.Value) != DerOK {
			return DerErrInvalidOID
		}
		switch LookupOID(ot.Value) {
		case OidServerAuth:
			info.EkuServerAuth = true
		case OidClientAuth:
			info.EkuClientAuth = true
		}
	}
	return stack.Pop()
}

func parseSKI(raw []byte, info *ExtensionsInfo) int {
	c := DerCursor{Data: raw}
	ot, err := c.ReadExpect(TagOctetString)
	if err != DerOK || c.Remaining() != 0 || len(ot.Value) == 0 || len(ot.Value) > 32 {
		return DerErrTrailingBytes
	}
	info.HasSKI = true
	info.SKILen = len(ot.Value)
	copy(info.SKI[:], ot.Value)
	return DerOK
}

func parseAKI(raw []byte, stack *DerCursorStack, info *ExtensionsInfo) int {
	c := DerCursor{Data: raw}
	seq, err := c.ReadExpect(TagSequence)
	if err != DerOK || c.Remaining() != 0 {
		return DerErrTrailingBytes
	}
	if stack.Push(seq.Value) != DerOK {
		return DerErrStackDepth
	}
	sc := stack.Top()
	for sc.Remaining() > 0 {
		t, tErr := sc.ReadTLV()
		if tErr != DerOK {
			return tErr
		}
		if t.Tag == 0x80 && len(t.Value) > 0 && len(t.Value) <= 32 {
			info.HasAKI = true
			info.AKILen = len(t.Value)
			copy(info.AKI[:], t.Value)
		}
	}
	return stack.Pop()
}

func MatchHostDNS(info *ExtensionsInfo, host string) bool {
	h := strings.ToLower(host)
	for i := 0; i < info.SanDNSLen; i++ {
		pat := info.SanDNS[i]
		if pat == h {
			return true
		}
		// RFC 6125 single-label wildcard "*.domain.tld"
		if strings.HasPrefix(pat, "*.") {
			suffix := pat[1:] // ".domain.tld"
			if dot := strings.IndexByte(h, '.'); dot > 0 {
				if h[dot:] == suffix {
					return true
				}
			}
		}
	}
	return false
}

func MatchHostIP(info *ExtensionsInfo, ip []byte) bool {
	for i := 0; i < info.SanIPLen; i++ {
		if int(info.SanIPs[i].Len) == len(ip) && bytes.Equal(info.SanIPs[i].Data[:len(ip)], ip) {
			return true
		}
	}
	return false
}
