package main

import (
	"bytes"
	"compress/flate"
	"encoding/binary"
	"errors"
	"hash/crc32"
	"io"
)

const (
	bgzfMaxBlockSize = 65536
)

// BgzfCodec holds reusable buffers and flate reader/writer so repeated
// benchmark() invocations under -gc=leaking do not accumulate heap allocations.
type BgzfCodec struct {
	writer    *flate.Writer
	reader    io.ReadCloser
	srcReader bytes.Reader
	scratch   [bgzfMaxBlockSize]byte
	compTmp   bytes.Buffer
}

func (c *BgzfCodec) Init() {
	if c.writer == nil {
		c.writer, _ = flate.NewWriter(&c.compTmp, flate.DefaultCompression)
	}
	if c.reader == nil {
		c.reader = flate.NewReader(nil)
	}
}

// EncodeStream splits raw BAM bytes into BGZF blocks (each <= 60 KiB uncompressed)
// with RFC 1952 gzip framing + 'BC' XLEN subfield + IEEE CRC32 + ISIZE.
func (c *BgzfCodec) EncodeStream(raw []byte, dst []byte) (int, error) {
	c.Init()
	const chunkCap = 16384
	outPos := 0

	for off := 0; off < len(raw); {
		end := off + chunkCap
		if end > len(raw) {
			end = len(raw)
		}
		chunk := raw[off:end]

		c.compTmp.Reset()
		c.writer.Reset(&c.compTmp)
		if _, err := c.writer.Write(chunk); err != nil {
			return 0, err
		}
		if err := c.writer.Close(); err != nil {
			return 0, err
		}

		cdata := c.compTmp.Bytes()
		// Header (10) + XLEN (2) + BC subfield (6) + cdata + CRC32 (4) + ISIZE (4)
		blockSize := 10 + 2 + 6 + len(cdata) + 8
		if blockSize > bgzfMaxBlockSize || outPos+blockSize > len(dst) {
			return 0, errors.New("bgzf block overflow")
		}

		// RFC 1952 header with FEXTRA (0x04) and OS=255
		dst[outPos+0] = 0x1f
		dst[outPos+1] = 0x8b
		dst[outPos+2] = 0x08
		dst[outPos+3] = 0x04
		binary.LittleEndian.PutUint32(dst[outPos+4:outPos+8], 0)
		dst[outPos+8] = 0
		dst[outPos+9] = 255
		// XLEN = 6
		binary.LittleEndian.PutUint16(dst[outPos+10:outPos+12], 6)
		// Subfield 'B', 'C', SLEN=2, BSIZE=blockSize-1
		dst[outPos+12] = 'B'
		dst[outPos+13] = 'C'
		binary.LittleEndian.PutUint16(dst[outPos+14:outPos+16], 2)
		binary.LittleEndian.PutUint16(dst[outPos+16:outPos+18], uint16(blockSize-1))

		copy(dst[outPos+18:outPos+18+len(cdata)], cdata)

		trailerPos := outPos + 18 + len(cdata)
		crc := crc32.ChecksumIEEE(chunk)
		binary.LittleEndian.PutUint32(dst[trailerPos:trailerPos+4], crc)
		binary.LittleEndian.PutUint32(dst[trailerPos+4:trailerPos+8], uint32(len(chunk)))

		outPos += blockSize
		off = end
	}

	// Standard 28-byte BGZF EOF marker block
	eof := [28]byte{
		0x1f, 0x8b, 0x08, 0x04, 0x00, 0x00, 0x00, 0x00,
		0x00, 0xff, 0x06, 0x00, 0x42, 0x43, 0x02, 0x00,
		0x1b, 0x00, 0x03, 0x00, 0x00, 0x00, 0x00, 0x00,
		0x00, 0x00, 0x00, 0x00,
	}
	if outPos+len(eof) > len(dst) {
		return 0, errors.New("bgzf eof overflow")
	}
	copy(dst[outPos:outPos+len(eof)], eof[:])
	return outPos + len(eof), nil
}

// DecodeStream parses BGZF blocks, verifies BC subfield & CRC32/ISIZE, and
// returns (uncompressedLen, blockCount, err).
func (c *BgzfCodec) DecodeStream(src []byte, dst []byte) (int, int, error) {
	c.Init()
	pos := 0
	outPos := 0
	blocks := 0

	for pos < len(src) {
		if pos+18 > len(src) {
			return 0, 0, errors.New("truncated bgzf header")
		}
		if src[pos] != 0x1f || src[pos+1] != 0x8b || src[pos+2] != 0x08 || (src[pos+3]&0x04) == 0 {
			return 0, 0, errors.New("invalid bgzf magic")
		}
		xlen := int(binary.LittleEndian.Uint16(src[pos+10 : pos+12]))
		if pos+12+xlen+8 > len(src) {
			return 0, 0, errors.New("invalid xlen")
		}

		// Locate BC subfield inside extra field
		bsize := -1
		sub := pos + 12
		subEnd := sub + xlen
		for sub+4 <= subEnd {
			si1 := src[sub]
			si2 := src[sub+1]
			slen := int(binary.LittleEndian.Uint16(src[sub+2 : sub+4]))
			if si1 == 'B' && si2 == 'C' && slen == 2 && sub+6 <= subEnd {
				bsize = int(binary.LittleEndian.Uint16(src[sub+4 : sub+6]))
				break
			}
			sub += 4 + slen
		}
		if bsize < 0 {
			return 0, 0, errors.New("missing BC subfield")
		}

		blockLen := bsize + 1
		if pos+blockLen > len(src) || blockLen < 12+xlen+8 {
			return 0, 0, errors.New("invalid bsize")
		}

		cdataStart := pos + 12 + xlen
		cdataEnd := pos + blockLen - 8
		wantCRC := binary.LittleEndian.Uint32(src[cdataEnd : cdataEnd+4])
		wantISize := binary.LittleEndian.Uint32(src[cdataEnd+4 : cdataEnd+8])

		c.srcReader.Reset(src[cdataStart:cdataEnd])
		if r, ok := c.reader.(flate.Resetter); ok {
			if err := r.Reset(&c.srcReader, nil); err != nil {
				return 0, 0, err
			}
		} else {
			c.reader = flate.NewReader(&c.srcReader)
		}

		nTotal := 0
		for {
			n, err := c.reader.Read(c.scratch[nTotal:])
			nTotal += n
			if err == io.EOF {
				break
			}
			if err != nil {
				return 0, 0, err
			}
			if nTotal == len(c.scratch) {
				break
			}
		}
		_ = c.reader.Close()

		if uint32(nTotal) != wantISize {
			return 0, 0, errors.New("isize mismatch")
		}
		gotCRC := crc32.ChecksumIEEE(c.scratch[:nTotal])
		if gotCRC != wantCRC {
			return 0, 0, errors.New("crc mismatch")
		}
		if outPos+nTotal > len(dst) {
			return 0, 0, errors.New("dst overflow")
		}
		copy(dst[outPos:outPos+nTotal], c.scratch[:nTotal])
		outPos += nTotal
		pos += blockLen
		blocks++
	}

	return outPos, blocks, nil
}
