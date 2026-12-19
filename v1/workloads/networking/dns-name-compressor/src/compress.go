package main

import (
	"encoding/binary"
)

const (
	TypeA     uint16 = 1
	TypeNS    uint16 = 2
	TypeCNAME uint16 = 5
	TypeSOA   uint16 = 6
	TypePTR   uint16 = 12
	TypeMX    uint16 = 15
	TypeTXT   uint16 = 16
	TypeAAAA  uint16 = 28
	TypeSRV   uint16 = 33

	ClassIN uint16 = 1

	maxWireSize   = 4096
	maxNameBytes  = 255
	maxLabels     = 32
	tableCapacity = 512
	tableMask     = tableCapacity - 1
	maxQuestions  = 4
	maxRecords    = 8
)

type NameBuf struct {
	Data [maxNameBytes]byte
	Len  uint8
}

func (nb *NameBuf) SetString(s string) {
	n := len(s)
	if n > maxNameBytes {
		n = maxNameBytes
	}
	for i := 0; i < n; i++ {
		nb.Data[i] = s[i]
	}
	nb.Len = uint8(n)
}

func (nb *NameBuf) SetConcat(prefix, suffix string) {
	p := len(prefix)
	s := len(suffix)
	if p+s > maxNameBytes {
		return
	}
	for i := 0; i < p; i++ {
		nb.Data[i] = prefix[i]
	}
	for i := 0; i < s; i++ {
		nb.Data[p+i] = suffix[i]
	}
	nb.Len = uint8(p + s)
}

func (nb *NameBuf) Slice() []byte {
	return nb.Data[:nb.Len]
}

type DnsQuestion struct {
	Name  NameBuf
	QType uint16
	Class uint16
}

type DnsRecord struct {
	Name      NameBuf
	Type      uint16
	Class     uint16
	TTL       uint32
	Target    NameBuf
	Target2   NameBuf
	HasTarget bool
	HasTarget2 bool
	Pref      uint16
	Weight    uint16
	Port      uint16
	Serial    uint32
	IP4       [4]byte
	IP6       [16]byte
	Txt       [64]byte
	TxtLen    uint8
}

type DnsMessage struct {
	ID         uint16
	Flags      uint16
	Questions  [maxQuestions]DnsQuestion
	QCount     int
	Answers    [maxRecords]DnsRecord
	AnCount    int
	Authority  [maxRecords]DnsRecord
	NsCount    int
	Additional [maxRecords]DnsRecord
	ArCount    int
}

func (m *DnsMessage) Reset() {
	m.QCount = 0
	m.AnCount = 0
	m.NsCount = 0
	m.ArCount = 0
}

type suffixSlot struct {
	used   bool
	hash   uint64
	offset uint16
	canon  [maxNameBytes]byte
	clen   uint8
}

type CompressionTable struct {
	slots [tableCapacity]suffixSlot
}

func (t *CompressionTable) Reset() {
	for i := range t.slots {
		t.slots[i].used = false
	}
}

func asciiLower(b byte) byte {
	if b >= 'A' && b <= 'Z' {
		return b + ('a' - 'A')
	}
	return b
}

func EqualFoldName(a, b *NameBuf) bool {
	if a.Len != b.Len {
		return false
	}
	for i := 0; i < int(a.Len); i++ {
		if asciiLower(a.Data[i]) != asciiLower(b.Data[i]) {
			return false
		}
	}
	return true
}

func HashBytes64(b []byte) uint64 {
	var h uint64 = 0xcbf29ce484222325
	for _, c := range b {
		h ^= uint64(c)
		h *= 0x100000001b3
	}
	return h
}

func (t *CompressionTable) Lookup(canon []byte) (uint16, bool) {
	h := HashBytes64(canon)
	idx := int(h) & tableMask
	for step := 0; step < tableCapacity; step++ {
		pos := (idx + step) & tableMask
		s := &t.slots[pos]
		if !s.used {
			return 0, false
		}
		if s.hash == h && int(s.clen) == len(canon) {
			eq := true
			for i := 0; i < len(canon); i++ {
				if s.canon[i] != canon[i] {
					eq = false
					break
				}
			}
			if eq {
				return s.offset, true
			}
		}
	}
	return 0, false
}

func (t *CompressionTable) Insert(canon []byte, offset uint16) {
	if offset >= 16384 || len(canon) == 0 || len(canon) > maxNameBytes {
		return
	}
	h := HashBytes64(canon)
	idx := int(h) & tableMask
	for step := 0; step < tableCapacity; step++ {
		pos := (idx + step) & tableMask
		s := &t.slots[pos]
		if !s.used {
			s.used = true
			s.hash = h
			s.offset = offset
			s.clen = uint8(len(canon))
			copy(s.canon[:], canon)
			return
		}
		if s.hash == h && int(s.clen) == len(canon) {
			eq := true
			for i := 0; i < len(canon); i++ {
				if s.canon[i] != canon[i] {
					eq = false
					break
				}
			}
			if eq {
				return
			}
		}
	}
}

func buildCanonicalWire(name []byte, canonBuf *[maxNameBytes]byte, labelStarts *[maxLabels]int) (int, int) {
	n := len(name)
	if n > 0 && name[n-1] == '.' {
		n--
	}
	if n == 0 {
		canonBuf[0] = 0
		return 1, 0
	}

	outPos := 0
	lblCount := 0
	start := 0
	for i := 0; i <= n; i++ {
		if i == n || name[i] == '.' {
			llen := i - start
			if llen <= 0 || llen > 63 || lblCount >= maxLabels || outPos+1+llen >= maxNameBytes {
				return 0, 0
			}
			labelStarts[lblCount] = outPos
			lblCount++
			canonBuf[outPos] = byte(llen)
			outPos++
			for j := start; j < i; j++ {
				canonBuf[outPos] = asciiLower(name[j])
				outPos++
			}
			start = i + 1
		}
	}
	canonBuf[outPos] = 0
	outPos++
	return outPos, lblCount
}

func writeCompressedName(buf []byte, pos int, name *NameBuf, tbl *CompressionTable, compress bool) int {
	var canon [maxNameBytes]byte
	var starts [maxLabels]int
	clen, nLabels := buildCanonicalWire(name.Slice(), &canon, &starts)
	if clen == 0 {
		return -1
	}
	if nLabels == 0 {
		buf[pos] = 0
		return pos + 1
	}

	matchedIdx := -1
	var matchedPtr uint16
	if compress {
		for l := 0; l < nLabels; l++ {
			suffix := canon[starts[l]:clen]
			if off, ok := tbl.Lookup(suffix); ok {
				matchedIdx = l
				matchedPtr = off
				break
			}
		}
	}

	limit := nLabels
	if matchedIdx >= 0 {
		limit = matchedIdx
	}

	for l := 0; l < limit; l++ {
		wireOff := pos
		if compress {
			tbl.Insert(canon[starts[l]:clen], uint16(wireOff))
		}
		lStart := starts[l]
		lLen := int(canon[lStart])
		buf[pos] = byte(lLen)
		pos++
		copy(buf[pos:pos+lLen], canon[lStart+1:lStart+1+lLen])
		pos += lLen
	}

	if matchedIdx >= 0 {
		binary.BigEndian.PutUint16(buf[pos:pos+2], 0xC000|matchedPtr)
		pos += 2
	} else {
		buf[pos] = 0
		pos++
	}
	return pos
}

func writeRecord(buf []byte, pos int, rr *DnsRecord, tbl *CompressionTable, compress bool) int {
	pos = writeCompressedName(buf, pos, &rr.Name, tbl, compress)
	if pos < 0 {
		return -1
	}
	binary.BigEndian.PutUint16(buf[pos:pos+2], rr.Type)
	binary.BigEndian.PutUint16(buf[pos+2:pos+4], rr.Class)
	binary.BigEndian.PutUint32(buf[pos+4:pos+8], rr.TTL)
	rdLenPos := pos + 8
	pos += 10
	rdataStart := pos

	switch rr.Type {
	case TypeA:
		copy(buf[pos:pos+4], rr.IP4[:])
		pos += 4
	case TypeAAAA:
		copy(buf[pos:pos+16], rr.IP6[:])
		pos += 16
	case TypeNS, TypeCNAME, TypePTR:
		pos = writeCompressedName(buf, pos, &rr.Target, tbl, compress)
	case TypeMX:
		binary.BigEndian.PutUint16(buf[pos:pos+2], rr.Pref)
		pos += 2
		pos = writeCompressedName(buf, pos, &rr.Target, tbl, compress)
	case TypeSRV:
		binary.BigEndian.PutUint16(buf[pos:pos+2], rr.Pref)
		binary.BigEndian.PutUint16(buf[pos+2:pos+4], rr.Weight)
		binary.BigEndian.PutUint16(buf[pos+4:pos+6], rr.Port)
		pos += 6
		pos = writeCompressedName(buf, pos, &rr.Target, tbl, compress)
	case TypeSOA:
		pos = writeCompressedName(buf, pos, &rr.Target, tbl, compress)
		if pos < 0 {
			return -1
		}
		pos = writeCompressedName(buf, pos, &rr.Target2, tbl, compress)
		if pos < 0 {
			return -1
		}
		binary.BigEndian.PutUint32(buf[pos:pos+4], rr.Serial)
		binary.BigEndian.PutUint32(buf[pos+4:pos+8], 3600)
		binary.BigEndian.PutUint32(buf[pos+8:pos+12], 900)
		binary.BigEndian.PutUint32(buf[pos+12:pos+16], 1209600)
		binary.BigEndian.PutUint32(buf[pos+16:pos+20], 300)
		pos += 20
	case TypeTXT:
		tlen := int(rr.TxtLen)
		buf[pos] = byte(tlen)
		pos++
		copy(buf[pos:pos+tlen], rr.Txt[:tlen])
		pos += tlen
	}
	if pos < 0 {
		return -1
	}
	binary.BigEndian.PutUint16(buf[rdLenPos:rdLenPos+2], uint16(pos-rdataStart))
	return pos
}

func EncodeDnsMessage(msg *DnsMessage, out []byte, tbl *CompressionTable, compress bool) int {
	if len(out) < 12 {
		return -1
	}
	tbl.Reset()
	binary.BigEndian.PutUint16(out[0:2], msg.ID)
	binary.BigEndian.PutUint16(out[2:4], msg.Flags)
	binary.BigEndian.PutUint16(out[4:6], uint16(msg.QCount))
	binary.BigEndian.PutUint16(out[6:8], uint16(msg.AnCount))
	binary.BigEndian.PutUint16(out[8:10], uint16(msg.NsCount))
	binary.BigEndian.PutUint16(out[10:12], uint16(msg.ArCount))

	pos := 12
	for i := 0; i < msg.QCount; i++ {
		pos = writeCompressedName(out, pos, &msg.Questions[i].Name, tbl, compress)
		if pos < 0 {
			return -1
		}
		binary.BigEndian.PutUint16(out[pos:pos+2], msg.Questions[i].QType)
		binary.BigEndian.PutUint16(out[pos+2:pos+4], msg.Questions[i].Class)
		pos += 4
	}
	for i := 0; i < msg.AnCount; i++ {
		pos = writeRecord(out, pos, &msg.Answers[i], tbl, compress)
		if pos < 0 {
			return -1
		}
	}
	for i := 0; i < msg.NsCount; i++ {
		pos = writeRecord(out, pos, &msg.Authority[i], tbl, compress)
		if pos < 0 {
			return -1
		}
	}
	for i := 0; i < msg.ArCount; i++ {
		pos = writeRecord(out, pos, &msg.Additional[i], tbl, compress)
		if pos < 0 {
			return -1
		}
	}
	return pos
}

func DecodeDnsName(wire []byte, offset int, outName *NameBuf) (int, bool) {
	pos := offset
	nextPos := -1
	outLen := 0
	jumps := 0
	minVisited := offset

	for {
		if pos < 0 || pos >= len(wire) {
			return 0, false
		}
		b := wire[pos]
		if b == 0 {
			if nextPos < 0 {
				nextPos = pos + 1
			}
			break
		}
		if (b & 0xC0) == 0xC0 {
			if pos+1 >= len(wire) {
				return 0, false
			}
			ptr := int(binary.BigEndian.Uint16(wire[pos:pos+2]) & 0x3FFF)
			if ptr >= len(wire) || ptr >= minVisited {
				return 0, false
			}
			if nextPos < 0 {
				nextPos = pos + 2
			}
			jumps++
			if jumps > 16 {
				return 0, false
			}
			minVisited = ptr
			pos = ptr
			continue
		}
		if (b & 0xC0) != 0 {
			return 0, false
		}
		llen := int(b)
		pos++
		if pos+llen > len(wire) || outLen+llen+1 > maxNameBytes {
			return 0, false
		}
		for i := 0; i < llen; i++ {
			outName.Data[outLen] = asciiLower(wire[pos+i])
			outLen++
		}
		outName.Data[outLen] = '.'
		outLen++
		pos += llen
	}
	outName.Len = uint8(outLen)
	return nextPos, true
}

func decodeSection(wire []byte, pos int, count int, dst *[maxRecords]DnsRecord, dstCount *int) (int, bool) {
	if count > maxRecords {
		return pos, false
	}
	*dstCount = 0
	for i := 0; i < count; i++ {
		rr := &dst[i]
		rr.HasTarget = false
		rr.HasTarget2 = false
		np, ok := DecodeDnsName(wire, pos, &rr.Name)
		if !ok || np+10 > len(wire) {
			return pos, false
		}
		rr.Type = binary.BigEndian.Uint16(wire[np : np+2])
		rr.Class = binary.BigEndian.Uint16(wire[np+2 : np+4])
		rr.TTL = binary.BigEndian.Uint32(wire[np+4 : np+8])
		rdlen := int(binary.BigEndian.Uint16(wire[np+8 : np+10]))
		rstart := np + 10
		rend := rstart + rdlen
		if rend > len(wire) {
			return pos, false
		}
		switch rr.Type {
		case TypeA:
			if rdlen != 4 {
				return pos, false
			}
			copy(rr.IP4[:], wire[rstart:rend])
		case TypeAAAA:
			if rdlen != 16 {
				return pos, false
			}
			copy(rr.IP6[:], wire[rstart:rend])
		case TypeNS, TypeCNAME, TypePTR:
			nextP, ok2 := DecodeDnsName(wire, rstart, &rr.Target)
			if !ok2 || nextP != rend {
				return pos, false
			}
			rr.HasTarget = true
		case TypeMX:
			if rdlen < 3 {
				return pos, false
			}
			rr.Pref = binary.BigEndian.Uint16(wire[rstart : rstart+2])
			nextP, ok2 := DecodeDnsName(wire, rstart+2, &rr.Target)
			if !ok2 || nextP != rend {
				return pos, false
			}
			rr.HasTarget = true
		case TypeSRV:
			if rdlen < 7 {
				return pos, false
			}
			rr.Pref = binary.BigEndian.Uint16(wire[rstart : rstart+2])
			rr.Weight = binary.BigEndian.Uint16(wire[rstart+2 : rstart+4])
			rr.Port = binary.BigEndian.Uint16(wire[rstart+4 : rstart+6])
			nextP, ok2 := DecodeDnsName(wire, rstart+6, &rr.Target)
			if !ok2 || nextP != rend {
				return pos, false
			}
			rr.HasTarget = true
		case TypeSOA:
			p1, ok2 := DecodeDnsName(wire, rstart, &rr.Target)
			if !ok2 {
				return pos, false
			}
			p2, ok3 := DecodeDnsName(wire, p1, &rr.Target2)
			if !ok3 || p2+20 != rend {
				return pos, false
			}
			rr.HasTarget = true
			rr.HasTarget2 = true
			rr.Serial = binary.BigEndian.Uint32(wire[p2 : p2+4])
		case TypeTXT:
			if rdlen < 1 || int(wire[rstart])+1 != rdlen || int(wire[rstart]) > 64 {
				return pos, false
			}
			tlen := int(wire[rstart])
			rr.TxtLen = uint8(tlen)
			copy(rr.Txt[:tlen], wire[rstart+1:rend])
		}
		*dstCount = i + 1
		pos = rend
	}
	return pos, true
}

func DecodeDnsMessage(wire []byte, out *DnsMessage) bool {
	if len(wire) < 12 {
		return false
	}
	out.Reset()
	out.ID = binary.BigEndian.Uint16(wire[0:2])
	out.Flags = binary.BigEndian.Uint16(wire[2:4])
	qd := int(binary.BigEndian.Uint16(wire[4:6]))
	an := int(binary.BigEndian.Uint16(wire[6:8]))
	ns := int(binary.BigEndian.Uint16(wire[8:10]))
	ar := int(binary.BigEndian.Uint16(wire[10:12]))
	if qd > maxQuestions {
		return false
	}

	pos := 12
	for i := 0; i < qd; i++ {
		np, ok := DecodeDnsName(wire, pos, &out.Questions[i].Name)
		if !ok || np+4 > len(wire) {
			return false
		}
		out.Questions[i].QType = binary.BigEndian.Uint16(wire[np : np+2])
		out.Questions[i].Class = binary.BigEndian.Uint16(wire[np+2 : np+4])
		out.QCount = i + 1
		pos = np + 4
	}

	var ok bool
	pos, ok = decodeSection(wire, pos, an, &out.Answers, &out.AnCount)
	if !ok {
		return false
	}
	pos, ok = decodeSection(wire, pos, ns, &out.Authority, &out.NsCount)
	if !ok {
		return false
	}
	pos, ok = decodeSection(wire, pos, ar, &out.Additional, &out.ArCount)
	if !ok {
		return false
	}
	return pos == len(wire)
}
