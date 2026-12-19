package main

import (
	"bytes"
	"encoding/binary"
	"math/big"
)

const (
	TagBoolean     byte = 0x01
	TagInteger     byte = 0x02
	TagBitString   byte = 0x03
	TagOctetString byte = 0x04
	TagNull        byte = 0x05
	TagOID         byte = 0x06
	TagUTF8String  byte = 0x0C
	TagPrintable   byte = 0x13
	TagIA5String   byte = 0x16
	TagUTCTime     byte = 0x17
	TagGenTime     byte = 0x18
	TagSequence    byte = 0x30
	TagSet         byte = 0x31
)

const (
	DerOK = iota
	DerErrEOF
	DerErrIndefiniteLen
	DerErrNonMinimalLen
	DerErrLengthOverflow
	DerErrUnexpectedTag
	DerErrNonCanonicalInt
	DerErrNonCanonicalBool
	DerErrInvalidBitString
	DerErrInvalidOID
	DerErrTrailingBytes
	DerErrStackDepth
)

type DerTLV struct {
	Tag   byte
	Raw   []byte
	Value []byte
}

type DerCursor struct {
	Data []byte
	Pos  int
}

type DerCursorStack struct {
	Frames [16]DerCursor
	Depth  int
}

func (s *DerCursorStack) Push(buf []byte) int {
	if s.Depth >= 16 {
		return DerErrStackDepth
	}
	s.Frames[s.Depth] = DerCursor{Data: buf, Pos: 0}
	s.Depth++
	return DerOK
}

func (s *DerCursorStack) Pop() int {
	if s.Depth <= 0 {
		return DerErrEOF
	}
	top := &s.Frames[s.Depth-1]
	if top.Pos != len(top.Data) {
		return DerErrTrailingBytes
	}
	s.Depth--
	return DerOK
}

func (s *DerCursorStack) Top() *DerCursor {
	return &s.Frames[s.Depth-1]
}

func (c *DerCursor) Remaining() int {
	return len(c.Data) - c.Pos
}

func (c *DerCursor) PeekTag() (byte, bool) {
	if c.Pos >= len(c.Data) {
		return 0, false
	}
	return c.Data[c.Pos], true
}

func (c *DerCursor) ReadTLV() (DerTLV, int) {
	var tlv DerTLV
	if c.Pos+2 > len(c.Data) {
		return tlv, DerErrEOF
	}
	start := c.Pos
	tag := c.Data[c.Pos]
	c.Pos++
	// High-tag-number form not expected in standard X.509 DER profile
	if (tag & 0x1F) == 0x1F {
		return tlv, DerErrUnexpectedTag
	}

	lb := c.Data[c.Pos]
	c.Pos++
	var valLen int
	if (lb & 0x80) == 0 {
		valLen = int(lb)
	} else {
		nOct := int(lb & 0x7F)
		if nOct == 0 {
			return tlv, DerErrIndefiniteLen
		}
		if nOct > 4 {
			return tlv, DerErrLengthOverflow
		}
		if c.Pos+nOct > len(c.Data) {
			return tlv, DerErrEOF
		}
		// DER requires minimal length encoding: no leading 0x00 byte
		if c.Data[c.Pos] == 0x00 {
			return tlv, DerErrNonMinimalLen
		}
		for i := 0; i < nOct; i++ {
			valLen = (valLen << 8) | int(c.Data[c.Pos])
			c.Pos++
		}
		// DER requires values < 128 to use short form
		if valLen < 128 {
			return tlv, DerErrNonMinimalLen
		}
	}

	if valLen < 0 || c.Pos+valLen > len(c.Data) {
		return tlv, DerErrEOF
	}
	val := c.Data[c.Pos : c.Pos+valLen]
	c.Pos += valLen
	tlv = DerTLV{
		Tag:   tag,
		Raw:   c.Data[start:c.Pos],
		Value: val,
	}
	return tlv, DerOK
}

func (c *DerCursor) ReadExpect(expectedTag byte) (DerTLV, int) {
	tlv, err := c.ReadTLV()
	if err != DerOK {
		return tlv, err
	}
	if tlv.Tag != expectedTag {
		return tlv, DerErrUnexpectedTag
	}
	return tlv, DerOK
}

func ValidateDerBool(val []byte) (bool, int) {
	if len(val) != 1 {
		return false, DerErrNonCanonicalBool
	}
	switch val[0] {
	case 0x00:
		return false, DerOK
	case 0xFF:
		return true, DerOK
	default:
		return false, DerErrNonCanonicalBool
	}
}

func ValidateDerPositiveInt(val []byte) (*big.Int, int) {
	if len(val) == 0 {
		return nil, DerErrNonCanonicalInt
	}
	if (val[0] & 0x80) != 0 {
		return nil, DerErrNonCanonicalInt
	}
	if len(val) > 1 && val[0] == 0x00 && (val[1]&0x80) == 0 {
		return nil, DerErrNonCanonicalInt
	}
	z := new(big.Int).SetBytes(val)
	return z, DerOK
}

func ValidateDerSmallInt(val []byte) (int64, int) {
	if len(val) == 0 || len(val) > 8 {
		return 0, DerErrNonCanonicalInt
	}
	if len(val) > 1 {
		if (val[0] == 0x00 && (val[1]&0x80) == 0) || (val[0] == 0xFF && (val[1]&0x80) != 0) {
			return 0, DerErrNonCanonicalInt
		}
	}
	var acc int64
	if (val[0] & 0x80) != 0 {
		acc = -1
	}
	for _, b := range val {
		acc = (acc << 8) | int64(b)
	}
	return acc, DerOK
}

func ValidateDerBitString(val []byte) ([]byte, byte, int) {
	if len(val) == 0 {
		return nil, 0, DerErrInvalidBitString
	}
	unused := val[0]
	if unused > 7 {
		return nil, 0, DerErrInvalidBitString
	}
	bits := val[1:]
	if len(bits) == 0 && unused != 0 {
		return nil, 0, DerErrInvalidBitString
	}
	if len(bits) > 0 && unused > 0 {
		mask := byte((1 << unused) - 1)
		if (bits[len(bits)-1] & mask) != 0 {
			return nil, 0, DerErrInvalidBitString
		}
	}
	return bits, unused, DerOK
}

func ValidateDerOID(val []byte) int {
	if len(val) == 0 {
		return DerErrInvalidOID
	}
	i := 1
	for i < len(val) {
		if val[i] == 0x80 {
			return DerErrInvalidOID // non-minimal base-128 subidentifier
		}
		octs := 0
		for i < len(val) {
			b := val[i]
			i++
			octs++
			if octs > 5 {
				return DerErrInvalidOID
			}
			if (b & 0x80) == 0 {
				break
			}
			if i == len(val) {
				return DerErrInvalidOID
			}
		}
	}
	return DerOK
}

type OidKind uint8

const (
	OidUnknown OidKind = iota
	OidSha256WithRSA
	OidEcdsaWithSHA256
	OidEd25519
	OidRsaEncryption
	OidEcPublicKey
	OidPrime256v1
	OidBasicConstraints
	OidKeyUsage
	OidSubjectAltName
	OidExtKeyUsage
	OidSubjectKeyId
	OidAuthorityKeyId
	OidServerAuth
	OidClientAuth
	OidCN
	OidO
	OidC
)

type OidEntry struct {
	Raw  []byte
	Kind OidKind
}

var KnownOIDs = []OidEntry{
	{Raw: []byte{0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x0B}, Kind: OidSha256WithRSA},
	{Raw: []byte{0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02}, Kind: OidEcdsaWithSHA256},
	{Raw: []byte{0x2B, 0x65, 0x70}, Kind: OidEd25519},
	{Raw: []byte{0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01}, Kind: OidRsaEncryption},
	{Raw: []byte{0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01}, Kind: OidEcPublicKey},
	{Raw: []byte{0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07}, Kind: OidPrime256v1},
	{Raw: []byte{0x55, 0x1D, 0x13}, Kind: OidBasicConstraints},
	{Raw: []byte{0x55, 0x1D, 0x0F}, Kind: OidKeyUsage},
	{Raw: []byte{0x55, 0x1D, 0x11}, Kind: OidSubjectAltName},
	{Raw: []byte{0x55, 0x1D, 0x25}, Kind: OidExtKeyUsage},
	{Raw: []byte{0x55, 0x1D, 0x0E}, Kind: OidSubjectKeyId},
	{Raw: []byte{0x55, 0x1D, 0x23}, Kind: OidAuthorityKeyId},
	{Raw: []byte{0x2B, 0x06, 0x01, 0x05, 0x05, 0x07, 0x03, 0x01}, Kind: OidServerAuth},
	{Raw: []byte{0x2B, 0x06, 0x01, 0x05, 0x05, 0x07, 0x03, 0x02}, Kind: OidClientAuth},
	{Raw: []byte{0x55, 0x04, 0x03}, Kind: OidCN},
	{Raw: []byte{0x55, 0x04, 0x0A}, Kind: OidO},
	{Raw: []byte{0x55, 0x04, 0x06}, Kind: OidC},
}

func LookupOID(raw []byte) OidKind {
	if ValidateDerOID(raw) != DerOK {
		return OidUnknown
	}
	for _, e := range KnownOIDs {
		if bytes.Equal(e.Raw, raw) {
			return e.Kind
		}
	}
	return OidUnknown
}

func EncodeDerTLV(tag byte, val []byte) []byte {
	n := len(val)
	var hdr [6]byte
	hdr[0] = tag
	hlen := 2
	if n < 128 {
		hdr[1] = byte(n)
	} else if n <= 0xFF {
		hdr[1] = 0x81
		hdr[2] = byte(n)
		hlen = 3
	} else if n <= 0xFFFF {
		hdr[1] = 0x82
		binary.BigEndian.PutUint16(hdr[2:4], uint16(n))
		hlen = 4
	} else {
		hdr[1] = 0x83
		hdr[2] = byte(n >> 16)
		hdr[3] = byte(n >> 8)
		hdr[4] = byte(n)
		hlen = 5
	}
	out := make([]byte, hlen+n)
	copy(out[:hlen], hdr[:hlen])
	copy(out[hlen:], val)
	return out
}

func EncodeDerConcat(tag byte, parts ...[]byte) []byte {
	total := 0
	for _, p := range parts {
		total += len(p)
	}
	body := make([]byte, 0, total)
	for _, p := range parts {
		body = append(body, p...)
	}
	return EncodeDerTLV(tag, body)
}
