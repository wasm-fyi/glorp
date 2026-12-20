package main

import (
	"encoding/binary"
	"hash/crc32"
)

var (
	gRawBuf    [2048]byte
	gEncBuf    [2100]byte
	gDecBuf    [2048]byte
	gStreamBuf [16384]byte
)

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func fnv1a64Bytes(h uint64, b []byte) uint64 {
	for i := 0; i < len(b); i++ {
		h ^= uint64(b[i])
		h *= 1099511628211
	}
	return h
}

func bytesEqual(a, b []byte) bool {
	if len(a) != len(b) {
		return false
	}
	for i := 0; i < len(a); i++ {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

func checkKATVector(in, want []byte) bool {
	n := CobsEncode(gEncBuf[:], in)
	if !bytesEqual(gEncBuf[:n], want) {
		return false
	}
	if HasZeroByte(gEncBuf[:n]) {
		return false
	}
	dn, ok := CobsDecode(gDecBuf[:], gEncBuf[:n])
	if !ok || !bytesEqual(gDecBuf[:dn], in) {
		return false
	}
	return true
}

func verifyCheshireBakerVectors() bool {
	// Cheshire & Baker (1999) COBS specification test vectors
	if !checkKATVector([]byte{}, []byte{0x01}) {
		return false
	}
	if !checkKATVector([]byte{0x00}, []byte{0x01, 0x01}) {
		return false
	}
	if !checkKATVector([]byte{0x00, 0x00}, []byte{0x01, 0x01, 0x01}) {
		return false
	}
	if !checkKATVector([]byte{0x11, 0x22, 0x00, 0x33}, []byte{0x03, 0x11, 0x22, 0x02, 0x33}) {
		return false
	}
	if !checkKATVector([]byte{0x11, 0x00, 0x00, 0x00}, []byte{0x02, 0x11, 0x01, 0x01, 0x01}) {
		return false
	}

	// 254 non-zero bytes [1..254] => [0xFF, 1..254] (exact block boundary)
	var b254 [254]byte
	var w255 [255]byte
	w255[0] = 0xFF
	for i := 0; i < 254; i++ {
		b254[i] = byte(i + 1)
		w255[i+1] = byte(i + 1)
	}
	if !checkKATVector(b254[:], w255[:]) {
		return false
	}

	// 254 non-zero bytes followed by 0x00 => [0xFF, 1..254, 0x01, 0x01]
	var b254z [255]byte
	var w257z [257]byte
	copy(b254z[:254], b254[:])
	b254z[254] = 0x00
	copy(w257z[:255], w255[:])
	w257z[255] = 0x01
	w257z[256] = 0x01
	if !checkKATVector(b254z[:], w257z[:]) {
		return false
	}

	// 255 non-zero bytes [1..255] => [0xFF, 1..254, 0x02, 255]
	var b255 [255]byte
	var w257 [257]byte
	w257[0] = 0xFF
	for i := 0; i < 254; i++ {
		b255[i] = byte(i + 1)
		w257[i+1] = byte(i + 1)
	}
	b255[254] = 0xFF
	w257[255] = 0x02
	w257[256] = 0xFF
	if !checkKATVector(b255[:], w257[:]) {
		return false
	}

	// Malformed frame containing 0x00 must be rejected
	if _, ok := CobsDecode(gDecBuf[:], []byte{0x03, 0x11, 0x00, 0x22}); ok {
		return false
	}
	return true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyCheshireBakerVectors() {
		return 0xDEAD0001
	}

	var checksum uint64 = 14695981039346656037
	var rng uint64 = 0x434F4253_53455231

	for batch := 0; batch < 16; batch++ {
		streamPos := 0
		var expectedPacketCRCs [8]uint32
		var expectedPacketLens [8]int

		// Pack 8 heterogeneous packets into a zero-delimited serial wire stream
		for p := 0; p < 8; p++ {
			pktLen := 32 + ((batch*37 + p*173) % 1400)
			for i := 0; i < pktLen; i++ {
				if (p & 3) == 0 {
					// Dense zeros
					if (i & 3) == 0 {
						gRawBuf[i] = 0
					} else {
						gRawBuf[i] = byte(splitmix64(&rng) | 1)
					}
				} else if (p & 3) == 1 {
					// Long non-zero runs exceeding 254 bytes to force 0xFF blocks
					if i == 512 || i == 900 {
						gRawBuf[i] = 0
					} else {
						gRawBuf[i] = byte((splitmix64(&rng) % 255) + 1)
					}
				} else {
					gRawBuf[i] = byte(splitmix64(&rng) & 0xFF)
				}
			}

			// Append 4-byte CRC32 integrity trailer to the raw payload before COBS stuffing
			crc := crc32.ChecksumIEEE(gRawBuf[:pktLen])
			binary.LittleEndian.PutUint32(gRawBuf[pktLen:pktLen+4], crc)
			totalRaw := pktLen + 4
			expectedPacketCRCs[p] = crc
			expectedPacketLens[p] = pktLen

			encLen := CobsEncode(gStreamBuf[streamPos:], gRawBuf[:totalRaw])
			maxBound := totalRaw + (totalRaw+253)/254
			if totalRaw == 0 {
				maxBound = 1
			}
			if encLen > maxBound || HasZeroByte(gStreamBuf[streamPos:streamPos+encLen]) {
				return 0xDEAD0002
			}
			streamPos += encLen
			gStreamBuf[streamPos] = 0x00 // Packet delimiter
			streamPos++
		}

		// Scan zero-delimited stream, unframe each packet, decode COBS, verify CRC32
		checksum = fnv1a64Bytes(checksum, gStreamBuf[:streamPos])
		cursor := 0
		pktIdx := 0
		for cursor < streamPos {
			end := cursor
			for end < streamPos && gStreamBuf[end] != 0x00 {
				end++
			}
			if end >= streamPos {
				return 0xDEAD0003
			}
			decLen, ok := CobsDecode(gDecBuf[:], gStreamBuf[cursor:end])
			if !ok || decLen != expectedPacketLens[pktIdx]+4 {
				return 0xDEAD0004
			}
			payloadLen := decLen - 4
			gotCRC := binary.LittleEndian.Uint32(gDecBuf[payloadLen:decLen])
			calcCRC := crc32.ChecksumIEEE(gDecBuf[:payloadLen])
			if gotCRC != calcCRC || gotCRC != expectedPacketCRCs[pktIdx] {
				return 0xDEAD0005
			}
			checksum ^= uint64(gotCRC) | (uint64(decLen) << 32)
			checksum *= 1099511628211
			cursor = end + 1
			pktIdx++
		}
		if pktIdx != 8 {
			return 0xDEAD0006
		}
	}

	return checksum
}

func main() {}
