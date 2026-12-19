package main

import (
	"bytes"
	"compress/flate"
	"encoding/binary"
	"hash/crc32"
	"io"
)

const (
	h2FrameData         byte = 0x0
	h2FrameHeaders      byte = 0x1
	h2FrameWindowUpdate byte = 0x8

	h2FlagEndStream  byte = 0x1
	h2FlagEndHeaders byte = 0x4
	h2FlagPadded     byte = 0x8

	grpcStatusOK                uint32 = 0
	grpcStatusCancelled         uint32 = 1
	grpcStatusInvalidArgument   uint32 = 3
	grpcStatusDeadlineExceeded  uint32 = 4
	grpcStatusResourceExhausted uint32 = 8
	grpcStatusUnavailable       uint32 = 14

	ringCap = 32
)

type H2Frame struct {
	Length   uint32
	Type     byte
	Flags    byte
	StreamID uint32
	Payload  [256]byte
}

type FrameRing struct {
	items [ringCap]H2Frame
	head  int
	tail  int
	count int
}

func (r *FrameRing) Reset() {
	r.head = 0
	r.tail = 0
	r.count = 0
}

func (r *FrameRing) Push(f H2Frame) bool {
	if r.count >= ringCap {
		return false
	}
	r.items[r.tail] = f
	r.tail = (r.tail + 1) % ringCap
	r.count++
	return true
}

func (r *FrameRing) Pop() (H2Frame, bool) {
	if r.count == 0 {
		return H2Frame{}, false
	}
	f := r.items[r.head]
	r.head = (r.head + 1) % ringCap
	r.count--
	return f, true
}

// Parse gRPC-Timeout header value (<1..8 digits><H|M|S|m|u|n>) into nanoseconds.
func parseGrpcTimeout(s []byte) (int64, bool) {
	n := len(s)
	if n < 2 || n > 9 {
		return 0, false
	}
	unit := s[n-1]
	var mult int64
	switch unit {
	case 'H':
		mult = 3600_000_000_000
	case 'M':
		mult = 60_000_000_000
	case 'S':
		mult = 1_000_000_000
	case 'm':
		mult = 1_000_000
	case 'u':
		mult = 1_000
	case 'n':
		mult = 1
	default:
		return 0, false
	}
	var val int64
	for i := 0; i < n-1; i++ {
		c := s[i]
		if c < '0' || c > '9' {
			return 0, false
		}
		val = val*10 + int64(c-'0')
	}
	return val * mult, true
}

// Format nanoseconds into compact grpc-timeout string in dst.
func formatGrpcTimeout(ns int64, dst []byte) int {
	var unit byte = 'n'
	v := ns
	if v >= 1_000_000_000 && v%1_000_000_000 == 0 {
		unit = 'S'
		v /= 1_000_000_000
	} else if v >= 1_000_000 && v%1_000_000 == 0 {
		unit = 'm'
		v /= 1_000_000
	} else if v >= 1_000 && v%1_000 == 0 {
		unit = 'u'
		v /= 1_000
	}
	var tmp [16]byte
	pos := len(tmp)
	if v == 0 {
		pos--
		tmp[pos] = '0'
	} else {
		for v > 0 {
			pos--
			tmp[pos] = byte('0' + (v % 10))
			v /= 10
		}
	}
	n := copy(dst, tmp[pos:])
	if n < len(dst) {
		dst[n] = unit
		n++
	}
	return n
}

// Protobuf varint cursor helpers
type ProtoCursor struct {
	buf []byte
	pos int
}

func putUvarint(dst []byte, pos int, v uint64) int {
	for v >= 0x80 {
		dst[pos] = byte(v) | 0x80
		pos++
		v >>= 7
	}
	dst[pos] = byte(v)
	return pos + 1
}

func (c *ProtoCursor) readUvarint() (uint64, bool) {
	var x uint64
	var s uint
	for i := 0; i < 10; i++ {
		if c.pos >= len(c.buf) {
			return 0, false
		}
		b := c.buf[c.pos]
		c.pos++
		if b < 0x80 {
			if i == 9 && b > 1 {
				return 0, false
			}
			return x | (uint64(b) << s), true
		}
		x |= uint64(b&0x7F) << s
		s += 7
	}
	return 0, false
}

func zigzagEncode64(v int64) uint64 {
	return uint64((v << 1) ^ (v >> 63))
}

func zigzagDecode64(u uint64) int64 {
	return int64(u>>1) ^ -int64(u&1)
}

type RpcMessage struct {
	Seq       uint64
	Delta     int64
	ServiceID uint32
	RouteTag  [32]byte
	RouteLen  int
	Payload   [128]byte
	PayLen    int
}

func encodeProtobuf(msg *RpcMessage, dst []byte) int {
	p := 0
	// Field 1 (varint): Seq
	p = putUvarint(dst, p, (1<<3)|0)
	p = putUvarint(dst, p, msg.Seq)
	// Field 2 (zigzag varint): Delta
	p = putUvarint(dst, p, (2<<3)|0)
	p = putUvarint(dst, p, zigzagEncode64(msg.Delta))
	// Field 3 (fixed32): ServiceID
	p = putUvarint(dst, p, (3<<3)|5)
	binary.LittleEndian.PutUint32(dst[p:p+4], msg.ServiceID)
	p += 4
	// Field 4 (bytes): RouteTag
	p = putUvarint(dst, p, (4<<3)|2)
	p = putUvarint(dst, p, uint64(msg.RouteLen))
	p += copy(dst[p:], msg.RouteTag[:msg.RouteLen])
	// Field 5 (bytes): Payload
	p = putUvarint(dst, p, (5<<3)|2)
	p = putUvarint(dst, p, uint64(msg.PayLen))
	p += copy(dst[p:], msg.Payload[:msg.PayLen])
	return p
}

func decodeProtobuf(src []byte) (uint64, int64, uint32, uint32, bool) {
	cur := ProtoCursor{buf: src, pos: 0}
	var seq uint64
	var delta int64
	var svc uint32
	var csum uint32

	for cur.pos < len(cur.buf) {
		tag, ok := cur.readUvarint()
		if !ok {
			return 0, 0, 0, 0, false
		}
		field := tag >> 3
		wire := tag & 7
		switch wire {
		case 0: // varint
			v, ok2 := cur.readUvarint()
			if !ok2 {
				return 0, 0, 0, 0, false
			}
			if field == 1 {
				seq = v
			} else if field == 2 {
				delta = zigzagDecode64(v)
			}
		case 5: // fixed32
			if cur.pos+4 > len(cur.buf) {
				return 0, 0, 0, 0, false
			}
			v := binary.LittleEndian.Uint32(cur.buf[cur.pos : cur.pos+4])
			cur.pos += 4
			if field == 3 {
				svc = v
			}
		case 2: // length-delimited
			ln, ok2 := cur.readUvarint()
			if !ok2 || cur.pos+int(ln) > len(cur.buf) {
				return 0, 0, 0, 0, false
			}
			slice := cur.buf[cur.pos : cur.pos+int(ln)]
			cur.pos += int(ln)
			csum ^= crc32.ChecksumIEEE(slice)
		default:
			return 0, 0, 0, 0, false
		}
	}
	return seq, delta, svc, csum, true
}

// Pack HTTP/2 9-byte frame header + payload into wire buffer
func writeH2Frame(dst []byte, ftype byte, flags byte, streamID uint32, payload []byte) int {
	n := len(payload)
	dst[0] = byte(n >> 16)
	dst[1] = byte(n >> 8)
	dst[2] = byte(n)
	dst[3] = ftype
	dst[4] = flags
	binary.BigEndian.PutUint32(dst[5:9], streamID&0x7FFFFFFF)
	copy(dst[9:], payload)
	return 9 + n
}

func parseH2FrameHeader(src []byte) (uint32, byte, byte, uint32, bool) {
	if len(src) < 9 {
		return 0, 0, 0, 0, false
	}
	ln := (uint32(src[0]) << 16) | (uint32(src[1]) << 8) | uint32(src[2])
	ft := src[3]
	fl := src[4]
	sid := binary.BigEndian.Uint32(src[5:9]) & 0x7FFFFFFF
	return ln, ft, fl, sid, true
}

// Percent-decode grpc-message trailer text
func unescapeGrpcMessage(src []byte, dst []byte) int {
	out := 0
	for i := 0; i < len(src) && out < len(dst); i++ {
		if src[i] == '%' && i+2 < len(src) {
			hi := hexVal(src[i+1])
			lo := hexVal(src[i+2])
			if hi <= 15 && lo <= 15 {
				dst[out] = (hi << 4) | lo
				out++
				i += 2
				continue
			}
		}
		dst[out] = src[i]
		out++
	}
	return out
}

func hexVal(c byte) byte {
	if c >= '0' && c <= '9' {
		return c - '0'
	}
	if c >= 'A' && c <= 'F' {
		return c - 'A' + 10
	}
	if c >= 'a' && c <= 'f' {
		return c - 'a' + 10
	}
	return 255
}

// Reusable RFC 1952 gzip/deflate codec backed by Go stdlib compress/flate + hash/crc32
// so repeated benchmark() invocations under -gc=leaking do not accumulate heap allocations.
type GzipPool struct {
	compBuf bytes.Buffer
	outBuf  bytes.Buffer
	srcRd   bytes.Reader
	fw      *flate.Writer
	fr      io.ReadCloser
}

func (g *GzipPool) Compress(src []byte) ([]byte, bool) {
	g.compBuf.Reset()
	// RFC 1952 10-byte gzip header (ID1, ID2, CM=8 deflate, FLG=0, MTIME=0, XFL=0, OS=255)
	var hdr [10]byte
	hdr[0] = 0x1F
	hdr[1] = 0x8B
	hdr[2] = 0x08
	hdr[9] = 0xFF
	g.compBuf.Write(hdr[:])

	if g.fw == nil {
		var err error
		g.fw, err = flate.NewWriter(&g.compBuf, flate.DefaultCompression)
		if err != nil {
			return nil, false
		}
	} else {
		g.fw.Reset(&g.compBuf)
	}
	if _, err := g.fw.Write(src); err != nil {
		return nil, false
	}
	if err := g.fw.Close(); err != nil {
		return nil, false
	}

	// RFC 1952 8-byte trailer: CRC32 + ISIZE (LE)
	var tr [8]byte
	binary.LittleEndian.PutUint32(tr[0:4], crc32.ChecksumIEEE(src))
	binary.LittleEndian.PutUint32(tr[4:8], uint32(len(src)))
	g.compBuf.Write(tr[:])
	return g.compBuf.Bytes(), true
}

func (g *GzipPool) Decompress(src []byte, out *bytes.Buffer) bool {
	if len(src) < 18 || src[0] != 0x1F || src[1] != 0x8B || src[2] != 0x08 {
		return false
	}
	deflateData := src[10 : len(src)-8]
	expCrc := binary.LittleEndian.Uint32(src[len(src)-8 : len(src)-4])
	expSize := binary.LittleEndian.Uint32(src[len(src)-4:])

	out.Reset()
	g.srcRd.Reset(deflateData)
	if g.fr == nil {
		g.fr = flate.NewReader(&g.srcRd)
	} else {
		if err := g.fr.(flate.Resetter).Reset(&g.srcRd, nil); err != nil {
			return false
		}
	}
	var chunk [128]byte
	for {
		n, err := g.fr.Read(chunk[:])
		if n > 0 {
			out.Write(chunk[:n])
		}
		if err != nil {
			break
		}
	}
	_ = g.fr.Close()
	if uint32(out.Len()) != expSize {
		return false
	}
	return crc32.ChecksumIEEE(out.Bytes()) == expCrc
}
