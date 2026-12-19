package main

import (
	"crypto/md5"
	"encoding/binary"
)

const (
	CodeAccessRequest      uint8 = 1
	CodeAccessAccept       uint8 = 2
	CodeAccessReject       uint8 = 3
	CodeAccountingRequest  uint8 = 4
	CodeAccountingResponse uint8 = 5
	CodeAccessChallenge    uint8 = 11

	AttrUserName             uint8 = 1
	AttrUserPassword         uint8 = 2
	AttrNASIPAddress         uint8 = 4
	AttrNASPort              uint8 = 5
	AttrServiceType          uint8 = 6
	AttrFramedProtocol       uint8 = 7
	AttrFramedIPAddress      uint8 = 8
	AttrReplyMessage         uint8 = 18
	AttrState                uint8 = 24
	AttrClass                uint8 = 25
	AttrVendorSpecific       uint8 = 26
	AttrSessionTimeout       uint8 = 27
	AttrCalledStationID      uint8 = 30
	AttrCallingStationID     uint8 = 31
	AttrAcctStatusType       uint8 = 40
	AttrAcctInputOctets      uint8 = 42
	AttrAcctOutputOctets     uint8 = 43
	AttrAcctSessionID        uint8 = 44
	AttrMessageAuthenticator uint8 = 80

	VendorCisco     uint32 = 9
	VendorMicrosoft uint32 = 311
	Vendor3GPP      uint32 = 10415
	VendorWISPr     uint32 = 14122

	MaxAttrs    = 64
	MaxVSASubs  = 64
	MaxPktBytes = 2048
)

type AttrEntry struct {
	Type   uint8
	Len    uint8
	ValOff uint16
	Next   int16
}

type VSASubEntry struct {
	VendorID uint32
	SubType  uint8
	SubLen   uint8
	ValOff   uint16
}

type RadiusPacket struct {
	Code          uint8
	Identifier    uint8
	Length        uint16
	Authenticator [16]byte
	AttrCount     int
	VSACount      int
	MAOffset      int
	Attrs         [MaxAttrs]AttrEntry
	TypeHead      [256]int16
	VSAs          [MaxVSASubs]VSASubEntry
}

func (p *RadiusPacket) Reset() {
	p.AttrCount = 0
	p.VSACount = 0
	p.MAOffset = -1
	for i := range p.TypeHead {
		p.TypeHead[i] = -1
	}
}

func (p *RadiusPacket) FindFirst(attrType uint8) (AttrEntry, bool) {
	idx := p.TypeHead[attrType]
	if idx < 0 {
		return AttrEntry{}, false
	}
	return p.Attrs[idx], true
}

// Parse decodes a RADIUS packet, indexing standard attributes and expanding VSA TLV chains.
func (p *RadiusPacket) Parse(raw []byte) bool {
	if len(raw) < 20 || len(raw) > MaxPktBytes {
		return false
	}
	p.Reset()
	p.Code = raw[0]
	p.Identifier = raw[1]
	p.Length = binary.BigEndian.Uint16(raw[2:4])
	if int(p.Length) < 20 || int(p.Length) > len(raw) {
		return false
	}
	copy(p.Authenticator[:], raw[4:20])

	pos := 20
	end := int(p.Length)
	for pos < end {
		if pos+2 > end {
			return false
		}
		atype := raw[pos]
		alen := raw[pos+1]
		if alen < 2 || pos+int(alen) > end {
			return false
		}
		valOff := pos + 2
		valLen := int(alen) - 2

		if p.AttrCount >= MaxAttrs {
			return false
		}
		slot := p.AttrCount
		p.Attrs[slot] = AttrEntry{
			Type:   atype,
			Len:    uint8(valLen),
			ValOff: uint16(valOff),
			Next:   p.TypeHead[atype],
		}
		p.TypeHead[atype] = int16(slot)
		p.AttrCount++

		if atype == AttrMessageAuthenticator {
			if valLen != 16 || p.MAOffset >= 0 {
				return false
			}
			p.MAOffset = valOff
		} else if atype == AttrVendorSpecific {
			if valLen < 6 {
				return false
			}
			vendorID := binary.BigEndian.Uint32(raw[valOff : valOff+4])
			vpos := valOff + 4
			vend := valOff + valLen
			for vpos < vend {
				if vpos+2 > vend {
					return false
				}
				stype := raw[vpos]
				slen := raw[vpos+1]
				if slen < 2 || vpos+int(slen) > vend {
					return false
				}
				if p.VSACount < MaxVSASubs {
					p.VSAs[p.VSACount] = VSASubEntry{
						VendorID: vendorID,
						SubType:  stype,
						SubLen:   slen - 2,
						ValOff:   uint16(vpos + 2),
					}
					p.VSACount++
				}
				vpos += int(slen)
			}
		}

		pos += int(alen)
	}
	return pos == end
}

// CryptUserPassword implements RFC 2865 §5.2 symmetric MD5-XOR password obfuscation/recovery.
func CryptUserPassword(dst, src []byte, secret []byte, reqAuth [16]byte) int {
	n := len(src)
	padded := (n + 15) & ^15
	if padded == 0 {
		padded = 16
	}
	var prev [16]byte
	prev = reqAuth
	for off := 0; off < padded; off += 16 {
		h := md5.New()
		h.Write(secret)
		h.Write(prev[:])
		var pad [16]byte
		copy(pad[:], h.Sum(nil))
		for i := 0; i < 16; i++ {
			var b byte
			if off+i < n {
				b = src[off+i]
			}
			out := b ^ pad[i]
			dst[off+i] = out
			prev[i] = out
		}
	}
	return padded
}

func DecryptUserPassword(dst, cipher []byte, secret []byte, reqAuth [16]byte) int {
	var prev [16]byte
	prev = reqAuth
	for off := 0; off < len(cipher); off += 16 {
		h := md5.New()
		h.Write(secret)
		h.Write(prev[:])
		var pad [16]byte
		copy(pad[:], h.Sum(nil))
		for i := 0; i < 16; i++ {
			c := cipher[off+i]
			dst[off+i] = c ^ pad[i]
			prev[i] = c
		}
	}
	n := len(cipher)
	for n > 0 && dst[n-1] == 0 {
		n--
	}
	return n
}

func ComputeResponseAuth(pkt []byte, reqAuth [16]byte, secret []byte) [16]byte {
	var out [16]byte
	h := md5.New()
	h.Write(pkt[0:4])
	h.Write(reqAuth[:])
	h.Write(pkt[20:])
	h.Write(secret)
	copy(out[:], h.Sum(nil))
	return out
}

func ComputeMessageAuth(pkt []byte, maValOff int, secret []byte) [16]byte {
	var saved [16]byte
	copy(saved[:], pkt[maValOff:maValOff+16])
	for i := 0; i < 16; i++ {
		pkt[maValOff+i] = 0
	}

	var k0 [64]byte
	if len(secret) > 64 {
		sum := md5.Sum(secret)
		copy(k0[:], sum[:])
	} else {
		copy(k0[:], secret)
	}

	var ipad [64]byte
	var opad [64]byte
	for i := 0; i < 64; i++ {
		ipad[i] = k0[i] ^ 0x36
		opad[i] = k0[i] ^ 0x5c
	}

	inner := md5.New()
	inner.Write(ipad[:])
	inner.Write(pkt)
	innerSum := inner.Sum(nil)

	outer := md5.New()
	outer.Write(opad[:])
	outer.Write(innerSum)
	var out [16]byte
	copy(out[:], outer.Sum(nil))

	copy(pkt[maValOff:maValOff+16], saved[:])
	return out
}
