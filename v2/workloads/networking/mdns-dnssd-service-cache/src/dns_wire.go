package main

import (
	"encoding/binary"
	"strings"
)

const (
	rrTypeA    uint16 = 1
	rrTypePTR  uint16 = 12
	rrTypeTXT  uint16 = 16
	rrTypeAAAA uint16 = 28
	rrTypeSRV  uint16 = 33
	rrTypeANY  uint16 = 255

	rrClassIN     uint16 = 1
	rrCacheFlush  uint16 = 0x8000
	dnsFlagQR     uint16 = 0x8000
	dnsFlagAA     uint16 = 0x0400
)

type DnsHeader struct {
	ID      uint16
	Flags   uint16
	QDCount uint16
	ANCount uint16
	NSCount uint16
	ARCount uint16
}

type DnsQuestion struct {
	Name   string
	QType  uint16
	QClass uint16
	QU     bool
}

type DnsRR struct {
	Name       string
	Type       uint16
	Class      uint16
	CacheFlush bool
	TTL        uint32
	RData      []byte
	Target     string
	Priority   uint16
	Weight     uint16
	Port       uint16
	TxtSummary string
}

// decodeDnsName decodes a DNS wire-format name starting at off, following compression pointers.
func decodeDnsName(pkt []byte, off int) (string, int, bool) {
	if off < 0 || off >= len(pkt) {
		return "", off, false
	}
	var sb strings.Builder
	cur := off
	nextOff := -1
	jumps := 0
	for {
		if cur >= len(pkt) {
			return "", off, false
		}
		l := int(pkt[cur])
		if l == 0 {
			if nextOff < 0 {
				nextOff = cur + 1
			}
			break
		}
		if (l & 0xC0) == 0xC0 {
			if cur+1 >= len(pkt) {
				return "", off, false
			}
			ptr := ((l & 0x3F) << 8) | int(pkt[cur+1])
			if ptr >= len(pkt) || jumps >= 8 {
				return "", off, false
			}
			if nextOff < 0 {
				nextOff = cur + 2
			}
			cur = ptr
			jumps++
			continue
		}
		if (l & 0xC0) != 0 || cur+1+l > len(pkt) {
			return "", off, false
		}
		if sb.Len() > 0 {
			sb.WriteByte('.')
		}
		sb.Write(pkt[cur+1 : cur+1+l])
		cur += 1 + l
	}
	return strings.ToLower(sb.String()), nextOff, true
}

// encodeDnsName writes a DNS name into dst using simple suffix compression against compMap.
func encodeDnsName(dst []byte, pos int, name string, compKeys []string, compOffs []int) (int, []string, []int) {
	trimmed := strings.TrimSuffix(name, ".")
	if trimmed == "" {
		dst[pos] = 0
		return pos + 1, compKeys, compOffs
	}
	rem := trimmed
	for len(rem) > 0 {
		matchedOff := -1
		for i := 0; i < len(compKeys); i++ {
			if compKeys[i] == rem {
				matchedOff = compOffs[i]
				break
			}
		}
		if matchedOff >= 0 && matchedOff < 0x3FFF {
			dst[pos] = byte(0xC0 | (matchedOff >> 8))
			dst[pos+1] = byte(matchedOff & 0xFF)
			return pos + 2, compKeys, compOffs
		}

		dot := strings.IndexByte(rem, '.')
		var label string
		if dot < 0 {
			label = rem
			rem = ""
		} else {
			label = rem[:dot]
			rem = rem[dot+1:]
		}
		if len(compKeys) < 32 && pos < 0x3FFF {
			full := label
			if rem != "" {
				full = label + "." + rem
			}
			compKeys = append(compKeys, full)
			compOffs = append(compOffs, pos)
		}
		dst[pos] = byte(len(label))
		pos++
		copy(dst[pos:pos+len(label)], label)
		pos += len(label)
	}
	dst[pos] = 0
	return pos + 1, compKeys, compOffs
}

func decodeDnsPacket(pkt []byte) (DnsHeader, []DnsQuestion, []DnsRR, bool) {
	var hdr DnsHeader
	if len(pkt) < 12 {
		return hdr, nil, nil, false
	}
	hdr.ID = binary.BigEndian.Uint16(pkt[0:2])
	hdr.Flags = binary.BigEndian.Uint16(pkt[2:4])
	hdr.QDCount = binary.BigEndian.Uint16(pkt[4:6])
	hdr.ANCount = binary.BigEndian.Uint16(pkt[6:8])
	hdr.NSCount = binary.BigEndian.Uint16(pkt[8:10])
	hdr.ARCount = binary.BigEndian.Uint16(pkt[10:12])

	off := 12
	qds := make([]DnsQuestion, 0, hdr.QDCount)
	for i := 0; i < int(hdr.QDCount); i++ {
		name, next, ok := decodeDnsName(pkt, off)
		if !ok || next+4 > len(pkt) {
			return hdr, nil, nil, false
		}
		qtype := binary.BigEndian.Uint16(pkt[next : next+2])
		qclassRaw := binary.BigEndian.Uint16(pkt[next+2 : next+4])
		qds = append(qds, DnsQuestion{
			Name:   name,
			QType:  qtype,
			QClass: qclassRaw & 0x7FFF,
			QU:     (qclassRaw & 0x8000) != 0,
		})
		off = next + 4
	}

	totalRRs := int(hdr.ANCount) + int(hdr.NSCount) + int(hdr.ARCount)
	rrs := make([]DnsRR, 0, totalRRs)
	for i := 0; i < totalRRs; i++ {
		name, next, ok := decodeDnsName(pkt, off)
		if !ok || next+10 > len(pkt) {
			return hdr, nil, nil, false
		}
		rtype := binary.BigEndian.Uint16(pkt[next : next+2])
		rclassRaw := binary.BigEndian.Uint16(pkt[next+2 : next+4])
		ttl := binary.BigEndian.Uint32(pkt[next+4 : next+8])
		rdlen := int(binary.BigEndian.Uint16(pkt[next+8 : next+10]))
		rdataStart := next + 10
		if rdataStart+rdlen > len(pkt) {
			return hdr, nil, nil, false
		}
		rdata := make([]byte, rdlen)
		copy(rdata, pkt[rdataStart:rdataStart+rdlen])

		rr := DnsRR{
			Name:       name,
			Type:       rtype,
			Class:      rclassRaw & 0x7FFF,
			CacheFlush: (rclassRaw & rrCacheFlush) != 0,
			TTL:        ttl,
			RData:      rdata,
		}
		switch rtype {
		case rrTypePTR:
			tname, _, tok := decodeDnsName(pkt, rdataStart)
			if !tok {
				return hdr, nil, nil, false
			}
			rr.Target = tname
		case rrTypeSRV:
			if rdlen < 7 {
				return hdr, nil, nil, false
			}
			rr.Priority = binary.BigEndian.Uint16(pkt[rdataStart : rdataStart+2])
			rr.Weight = binary.BigEndian.Uint16(pkt[rdataStart+2 : rdataStart+4])
			rr.Port = binary.BigEndian.Uint16(pkt[rdataStart+4 : rdataStart+6])
			tname, _, tok := decodeDnsName(pkt, rdataStart+6)
			if !tok {
				return hdr, nil, nil, false
			}
			rr.Target = tname
		case rrTypeTXT:
			rr.TxtSummary = parseTxtRData(rdata)
		}
		rrs = append(rrs, rr)
		off = rdataStart + rdlen
	}
	return hdr, qds, rrs, true
}

func parseTxtRData(rdata []byte) string {
	var sb strings.Builder
	i := 0
	for i < len(rdata) {
		l := int(rdata[i])
		i++
		if i+l > len(rdata) {
			break
		}
		if sb.Len() > 0 {
			sb.WriteByte(';')
		}
		sb.Write(rdata[i : i+l])
		i += l
	}
	return sb.String()
}

func buildTxtRData(kv []string) []byte {
	out := make([]byte, 0, 64)
	for _, item := range kv {
		if len(item) > 255 {
			continue
		}
		out = append(out, byte(len(item)))
		out = append(out, item...)
	}
	return out
}
