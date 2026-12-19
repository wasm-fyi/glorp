package main

import (
	"bytes"
	"compress/flate"
	"encoding/binary"
	"hash/crc32"
)

const (
	PackedWDLBytes = NumStates / 4 // 131,072 bytes (2 bits per state)
)

// CompressedTable stores a bit-packed 2-bit WDL bitset, a packed 6-bit DTM stream,
// and a DEFLATE-compressed block with CRC32 checksum.
type CompressedTable struct {
	WDLBits      [PackedWDLBytes]byte
	PackedStream [NumStates]byte
	CompLen      int
	CRC32        uint32
	UnpackedCRC  uint32
}

var (
	gCompBuf    bytes.Buffer
	gFlateW     *flate.Writer
	gFlateReady bool
)

func packAndCompressTable(dst *CompressedTable) {
	// Pack 2-bit WDL values (4 states per byte) and combined (wdl<<6 | dtm&0x3F) byte table.
	for i := 0; i < PackedWDLBytes; i++ {
		base := i << 2
		b := (gWDL[base] & 3) |
			((gWDL[base+1] & 3) << 2) |
			((gWDL[base+2] & 3) << 4) |
			((gWDL[base+3] & 3) << 6)
		dst.WDLBits[i] = b
	}
	for i := 0; i < NumStates; i++ {
		w := gWDL[i] & 3
		d := gDTM[i] & 0x3F
		if w == WDLUnknown || w == WDLInvalid {
			d = 0x3F
		}
		dst.PackedStream[i] = (w << 6) | d
	}

	dst.UnpackedCRC = crc32.ChecksumIEEE(dst.PackedStream[:])

	if !gFlateReady {
		w, err := flate.NewWriter(&gCompBuf, flate.BestSpeed)
		if err != nil || w == nil {
			dst.CRC32 = 0xDEAD1001
			return
		}
		gFlateW = w
		gFlateReady = true
	}
	var totalComp int
	h := crc32.NewIEEE()
	for off := 0; off < len(dst.PackedStream); off += 16384 {
		end := off + 16384
		if end > len(dst.PackedStream) {
			end = len(dst.PackedStream)
		}
		gCompBuf.Reset()
		gFlateW.Reset(&gCompBuf)
		_, _ = gFlateW.Write(dst.PackedStream[off:end])
		_ = gFlateW.Close()
		cb := gCompBuf.Bytes()
		totalComp += len(cb)
		var bHdr [4]byte
		binary.LittleEndian.PutUint32(bHdr[:], uint32(len(cb)))
		_, _ = h.Write(bHdr[:])
		_, _ = h.Write(cb)
	}
	dst.CompLen = totalComp
	dst.CRC32 = h.Sum32()
}

func queryPacked(tbl *CompressedTable, stm, wk, bk, wp int) (wdl uint8, dtm uint8) {
	idx := encodeState(stm, wk, bk, wp)
	wdl = (tbl.WDLBits[idx>>2] >> ((idx & 3) * 2)) & 3
	dtm = tbl.PackedStream[idx] & 0x3F
	return
}
