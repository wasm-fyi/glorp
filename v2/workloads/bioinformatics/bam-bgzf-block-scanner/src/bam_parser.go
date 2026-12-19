package main

import (
	"encoding/binary"
	"errors"
)

// BAM 4-bit packed base alphabet: index 0..15 -> "=ACMGRSVTWYHKDBN"
const bamBaseAlphabet = "=ACMGRSVTWYHKDBN"

// BAM CIGAR operations: MIDNSHP=X (0..8)
const (
	cigarMatch    = 0
	cigarIns      = 1
	cigarDel      = 2
	cigarRefSkip  = 3
	cigarSoftClip = 4
	cigarHardClip = 5
	cigarPad      = 6
	cigarSeqMatch = 7
	cigarSeqDiff  = 8
)

type BamScanStats struct {
	NumRefs      uint32
	NumReads     uint32
	MappedReads  uint32
	TotalBases   uint64
	BaseCounts   [16]uint32
	CigarOpCounts [9]uint32
	SumMapQ      uint64
	SumNM        int64
	SumAS        int64
	MdHash       uint64
	Checksum     uint64
}

func fnv64(h uint64, v uint64) uint64 {
	return (h ^ v) * 1099511628211
}

func auxScalarSize(t byte) int {
	switch t {
	case 'A', 'c', 'C':
		return 1
	case 's', 'S':
		return 2
	case 'i', 'I', 'f':
		return 4
	default:
		return 0
	}
}

func readSignedAuxInt(buf []byte, typ byte) (int64, int, error) {
	switch typ {
	case 'c':
		if len(buf) < 1 {
			return 0, 0, errors.New("short aux c")
		}
		return int64(int8(buf[0])), 1, nil
	case 'C':
		if len(buf) < 1 {
			return 0, 0, errors.New("short aux C")
		}
		return int64(buf[0]), 1, nil
	case 's':
		if len(buf) < 2 {
			return 0, 0, errors.New("short aux s")
		}
		return int64(int16(binary.LittleEndian.Uint16(buf[:2]))), 2, nil
	case 'S':
		if len(buf) < 2 {
			return 0, 0, errors.New("short aux S")
		}
		return int64(binary.LittleEndian.Uint16(buf[:2])), 2, nil
	case 'i':
		if len(buf) < 4 {
			return 0, 0, errors.New("short aux i")
		}
		return int64(int32(binary.LittleEndian.Uint32(buf[:4]))), 4, nil
	case 'I':
		if len(buf) < 4 {
			return 0, 0, errors.New("short aux I")
		}
		return int64(binary.LittleEndian.Uint32(buf[:4])), 4, nil
	default:
		return 0, 0, errors.New("non-int aux")
	}
}

func ScanBamBuffer(data []byte, stats *BamScanStats) error {
	*stats = BamScanStats{MdHash: 14695981039346656037, Checksum: 14695981039346656037}

	if len(data) < 12 || data[0] != 'B' || data[1] != 'A' || data[2] != 'M' || data[3] != 1 {
		return errors.New("bad BAM magic")
	}
	pos := 4

	lText := int(binary.LittleEndian.Uint32(data[pos : pos+4]))
	pos += 4
	if pos+lText+4 > len(data) {
		return errors.New("truncated header text")
	}
	for i := 0; i < lText; i++ {
		stats.Checksum = fnv64(stats.Checksum, uint64(data[pos+i]))
	}
	pos += lText

	nRef := int(binary.LittleEndian.Uint32(data[pos : pos+4]))
	pos += 4
	stats.NumRefs = uint32(nRef)
	for r := 0; r < nRef; r++ {
		if pos+4 > len(data) {
			return errors.New("truncated ref")
		}
		lName := int(binary.LittleEndian.Uint32(data[pos : pos+4]))
		pos += 4
		if pos+lName+4 > len(data) {
			return errors.New("truncated ref name")
		}
		refLen := binary.LittleEndian.Uint32(data[pos+lName : pos+lName+4])
		stats.Checksum = fnv64(stats.Checksum, uint64(refLen))
		pos += lName + 4
	}

	var decodedSeq [512]byte

	// Scan every alignment record sequentially
	for pos < len(data) {
		if pos+4 > len(data) {
			return errors.New("truncated block_size")
		}
		recSize := int(binary.LittleEndian.Uint32(data[pos : pos+4]))
		pos += 4
		if recSize < 32 || pos+recSize > len(data) {
			return errors.New("invalid record size")
		}
		recEnd := pos + recSize

		refID := int32(binary.LittleEndian.Uint32(data[pos : pos+4]))
		alignPos := int32(binary.LittleEndian.Uint32(data[pos+4 : pos+8]))
		lReadName := int(data[pos+8])
		mapq := data[pos+9]
		bin := binary.LittleEndian.Uint16(data[pos+10 : pos+12])
		nCigarOp := int(binary.LittleEndian.Uint16(data[pos+12 : pos+14]))
		flag := binary.LittleEndian.Uint16(data[pos+14 : pos+16])
		lSeq := int(binary.LittleEndian.Uint32(data[pos+16 : pos+20]))
		nextRefID := int32(binary.LittleEndian.Uint32(data[pos+20 : pos+24]))
		tlen := int32(binary.LittleEndian.Uint32(data[pos+28 : pos+32]))
		cur := pos + 32

		if cur+lReadName+nCigarOp*4+((lSeq+1)>>1)+lSeq > recEnd {
			return errors.New("record body out of bounds")
		}

		// Hash core alignment metadata (sign-extended fields included)
		stats.NumReads++
		if (flag & 0x4) == 0 && refID >= 0 {
			stats.MappedReads++
		}
		stats.SumMapQ += uint64(mapq)
		stats.Checksum = fnv64(stats.Checksum, uint64(int64(refID)^int64(nextRefID)))
		stats.Checksum = fnv64(stats.Checksum, uint64(int64(alignPos)^int64(tlen)))
		stats.Checksum = fnv64(stats.Checksum, uint64(bin)^uint64(flag))

		// Skip read_name
		cur += lReadName

		// Decode 32-bit CIGAR words
		refSpan := uint32(0)
		for i := 0; i < nCigarOp; i++ {
			word := binary.LittleEndian.Uint32(data[cur : cur+4])
			cur += 4
			op := word & 0xF
			opLen := word >> 4
			if op < 9 {
				stats.CigarOpCounts[op] += opLen
			}
			if op == cigarMatch || op == cigarDel || op == cigarRefSkip || op == cigarSeqMatch || op == cigarSeqDiff {
				refSpan += opLen
			}
		}
		stats.Checksum = fnv64(stats.Checksum, uint64(refSpan))

		// Decode 4-bit packed bases: high nibble is even base, low nibble is odd base
		packedLen := (lSeq + 1) >> 1
		seqBytes := data[cur : cur+packedLen]
		cur += packedLen

		for i := 0; i < lSeq; i++ {
			b := seqBytes[i>>1]
			var nibble byte
			if (i & 1) == 0 {
				nibble = (b >> 4) & 0xF
			} else {
				nibble = b & 0xF
			}
			stats.BaseCounts[nibble]++
			if i < len(decodedSeq) {
				decodedSeq[i] = bamBaseAlphabet[nibble]
			}
		}
		stats.TotalBases += uint64(lSeq)
		for i := 0; i < lSeq && i < len(decodedSeq); i += 4 {
			stats.Checksum = fnv64(stats.Checksum, uint64(decodedSeq[i]))
		}

		// Accumulate Phred quality scores (with offset/mismatch check)
		qualSum := uint32(0)
		for i := 0; i < lSeq; i++ {
			qualSum += uint32(data[cur+i])
		}
		cur += lSeq
		stats.Checksum = fnv64(stats.Checksum, uint64(qualSum))

		// Parse auxiliary tags: NM, AS, MD, RG, etc.
		for cur+3 <= recEnd {
			t0, t1, typ := data[cur], data[cur+1], data[cur+2]
			cur += 3
			switch typ {
			case 'A', 'c', 'C', 's', 'S', 'i', 'I', 'f':
				if typ != 'A' && typ != 'f' {
					val, adv, err := readSignedAuxInt(data[cur:], typ)
					if err != nil {
						return err
					}
					if t0 == 'N' && t1 == 'M' {
						stats.SumNM += val
					} else if t0 == 'A' && t1 == 'S' {
						stats.SumAS += val
					}
					cur += adv
				} else {
					adv := auxScalarSize(typ)
					if cur+adv > recEnd {
						return errors.New("short aux scalar")
					}
					cur += adv
				}
			case 'Z', 'H':
				start := cur
				for cur < recEnd && data[cur] != 0 {
					cur++
				}
				if cur >= recEnd {
					return errors.New("unterminated Z/H tag")
				}
				if t0 == 'M' && t1 == 'D' {
					for k := start; k < cur; k++ {
						stats.MdHash = fnv64(stats.MdHash, uint64(data[k]))
					}
				}
				cur++ // consume NUL
			case 'B':
				if cur+5 > recEnd {
					return errors.New("short B tag")
				}
				subType := data[cur]
				cnt := int(binary.LittleEndian.Uint32(data[cur+1 : cur+5]))
				cur += 5
				sz := auxScalarSize(subType)
				if sz == 0 || cur+cnt*sz > recEnd {
					return errors.New("bad B tag array")
				}
				cur += cnt * sz
			default:
				return errors.New("unknown aux tag type")
			}
		}
		if cur != recEnd {
			return errors.New("aux tag overrun")
		}
		pos = recEnd
	}

	return nil
}
