package main

import "encoding/binary"

func splitMix64(s *uint64) uint64 {
	*s += 0x9e3779b97f4a7c15
	z := *s
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

// SynthesizeBamStream builds a valid binary BAM byte stream with header,
// 4 reference contigs, and 360 alignment records with 4-bit packed sequences,
// multi-op CIGARs, Phred qualities, and NM/AS/MD auxiliary tags.
func SynthesizeBamStream(dst []byte) int {
	pos := 0
	copy(dst[pos:], "BAM\x01")
	pos += 4

	samHdr := "@HD\tVN:1.6\tSO:coordinate\n@RG\tID:rg1\tSM:NA12878\tPL:ILLUMINA\n"
	binary.LittleEndian.PutUint32(dst[pos:pos+4], uint32(len(samHdr)))
	pos += 4
	copy(dst[pos:], samHdr)
	pos += len(samHdr)

	refs := [4]struct {
		name string
		size uint32
	}{
		{"chr1", 248956422},
		{"chr2", 242193529},
		{"chr17", 83257441},
		{"chrM", 16569},
	}
	binary.LittleEndian.PutUint32(dst[pos:pos+4], uint32(len(refs)))
	pos += 4
	for _, r := range refs {
		binary.LittleEndian.PutUint32(dst[pos:pos+4], uint32(len(r.name)+1))
		pos += 4
		copy(dst[pos:], r.name)
		pos += len(r.name)
		dst[pos] = 0
		pos++
		binary.LittleEndian.PutUint32(dst[pos:pos+4], r.size)
		pos += 4
	}

	// Base nibble codes for A=1, C=2, G=4, T=8, N=15
	baseNibbles := [5]byte{1, 2, 4, 8, 15}
	rng := uint64(0xBA11B62F00000001)

	const numReads = 360
	for rIdx := 0; rIdx < numReads; rIdx++ {
		recStart := pos
		pos += 4 // reserve block_size

		refID := int32(rIdx % 4)
		if rIdx%29 == 0 {
			refID = -1
		}
		alignPos := int32(10000 + rIdx*47)
		if refID < 0 {
			alignPos = -1
		}

		// Read name: "r000\x00" (5 bytes)
		rname := [6]byte{
			'r',
			byte('0' + (rIdx/100)%10),
			byte('0' + (rIdx/10)%10),
			byte('0' + rIdx%10),
			0,
		}
		lReadName := 5

		lSeq := 100 + (rIdx%5)*10 // 100..140 bp
		mapq := byte(60 - (rIdx%7)*8)
		flag := uint16(0x63)
		if refID < 0 {
			flag = 0x4
			mapq = 0
		} else if (rIdx & 1) == 1 {
			flag |= 0x10
		}

		// Build 3 CIGAR operations summing to lSeq query length
		var cigar [3]uint32
		nCigar := 0
		if refID >= 0 {
			clip := uint32(rIdx % 7)
			ins := uint32((rIdx / 7) % 3)
			mid := uint32(lSeq) - clip - ins
			if clip > 0 {
				cigar[nCigar] = (clip << 4) | cigarSoftClip
				nCigar++
			}
			cigar[nCigar] = (mid << 4) | cigarMatch
			nCigar++
			if ins > 0 {
				cigar[nCigar] = (ins << 4) | cigarIns
				nCigar++
			}
		}

		tlen := int32(280 + (rIdx%40)*3)
		if (rIdx & 1) == 1 {
			tlen = -tlen
		}

		binary.LittleEndian.PutUint32(dst[pos:pos+4], uint32(refID))
		binary.LittleEndian.PutUint32(dst[pos+4:pos+8], uint32(alignPos))
		dst[pos+8] = byte(lReadName)
		dst[pos+9] = mapq
		binary.LittleEndian.PutUint16(dst[pos+10:pos+12], uint16(4681+(rIdx&63)))
		binary.LittleEndian.PutUint16(dst[pos+12:pos+14], uint16(nCigar))
		binary.LittleEndian.PutUint16(dst[pos+14:pos+16], flag)
		binary.LittleEndian.PutUint32(dst[pos+16:pos+20], uint32(lSeq))
		binary.LittleEndian.PutUint32(dst[pos+20:pos+24], uint32(refID))
		binary.LittleEndian.PutUint32(dst[pos+24:pos+28], uint32(alignPos+150))
		binary.LittleEndian.PutUint32(dst[pos+28:pos+32], uint32(tlen))
		pos += 32

		copy(dst[pos:pos+lReadName], rname[:lReadName])
		pos += lReadName

		for c := 0; c < nCigar; c++ {
			binary.LittleEndian.PutUint32(dst[pos:pos+4], cigar[c])
			pos += 4
		}

		// Write 4-bit packed bases
		packedLen := (lSeq + 1) >> 1
		for p := 0; p < packedLen; p++ {
			dst[pos+p] = 0
		}
		for i := 0; i < lSeq; i++ {
			v := splitMix64(&rng)
			idx := int(v & 3)
			if (v & 63) == 0 {
				idx = 4 // occasional N
			}
			nib := baseNibbles[idx]
			if (i & 1) == 0 {
				dst[pos+(i>>1)] |= nib << 4
			} else {
				dst[pos+(i>>1)] |= nib
			}
		}
		pos += packedLen

		// Write Phred qualities (raw 2..40)
		for i := 0; i < lSeq; i++ {
			q := byte(24 + ((rIdx + i) % 17))
			if i > lSeq-8 {
				q -= 10
			}
			dst[pos+i] = q
		}
		pos += lSeq

		// Auxiliary tags: NM:c (signed int8), AS:s (signed int16), MD:Z
		nm := int8(rIdx % 5)
		as := int16(lSeq*2 - int(nm)*6 - (rIdx%11)*2)
		dst[pos] = 'N'; dst[pos+1] = 'M'; dst[pos+2] = 'c'; dst[pos+3] = byte(nm)
		pos += 4
		dst[pos] = 'A'; dst[pos+1] = 'S'; dst[pos+2] = 's'
		binary.LittleEndian.PutUint16(dst[pos+3:pos+5], uint16(as))
		pos += 5
		dst[pos] = 'M'; dst[pos+1] = 'D'; dst[pos+2] = 'Z'
		pos += 3
		mdStr := "48A49"
		if nm == 0 {
			mdStr = "100"
		} else if nm >= 3 {
			mdStr = "32C18T21G25"
		}
		copy(dst[pos:], mdStr)
		pos += len(mdStr)
		dst[pos] = 0
		pos++

		blockSize := uint32(pos - (recStart + 4))
		binary.LittleEndian.PutUint32(dst[recStart:recStart+4], blockSize)
	}

	return pos
}
