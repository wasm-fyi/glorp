package main

import (
	"bytes"
	"hash/adler32"
	"hash/fnv"
)

var (
	gParser  MultipartParser
	gBodyBuf [32768]byte
)

func appendBytes(pos int, s []byte) int {
	copy(gBodyBuf[pos:], s)
	return pos + len(s)
}

func appendStr(pos int, s string) int {
	copy(gBodyBuf[pos:], s)
	return pos + len(s)
}

func appendDigits(pos int, v uint32) int {
	var tmp [12]byte
	n := 0
	if v == 0 {
		tmp[0] = '0'
		n = 1
	} else {
		for v > 0 {
			tmp[n] = byte('0' + v%10)
			n++
			v /= 10
		}
	}
	for n > 0 {
		n--
		gBodyBuf[pos] = tmp[n]
		pos++
	}
	return pos
}

func verifyKAT() bool {
	const boundary = "----GlorpBoundary7MA4YWxkTrZu0gW"
	payload := []byte(
		"This preamble should be ignored\r\n" +
			"------GlorpBoundary7MA4YWxkTrZu0gW\r\n" +
			"Content-Disposition: form-data; name=\"meta\"; filename=\"a\\\"b.txt\"; filename*=UTF-8''hello%20world.bin\r\n" +
			"Content-Type: application/octet-stream\r\n\r\n" +
			"hello\r\n--almost-boundary\r\nworld!" +
			"\r\n------GlorpBoundary7MA4YWxkTrZu0gW\r\n" +
			"Content-Disposition: form-data; name=\"empty\"\r\n\r\n" +
			"\r\n------GlorpBoundary7MA4YWxkTrZu0gW--\r\n" +
			"trailing epilogue")

	if !gParser.Reset(boundary) {
		return false
	}
	// Stream in 19-byte chunks to split boundary & headers across reads
	for off := 0; off < len(payload); off += 19 {
		end := off + 19
		if end > len(payload) {
			end = len(payload)
		}
		gParser.Feed(payload[off:end])
	}
	if gParser.HadError || gParser.state != stateDone || gParser.PartCount != 2 {
		return false
	}
	p0 := &gParser.Parts[0]
	if string(p0.Name[:p0.NameLen]) != "meta" {
		return false
	}
	if string(p0.Filename[:p0.FilenameLen]) != "hello world.bin" {
		return false
	}
	wantBody := []byte("hello\r\n--almost-boundary\r\nworld!")
	wantSum := sumSHA256(wantBody)
	if !bytes.Equal(p0.Digest[:], wantSum[:]) {
		return false
	}
	// Verify NIST SHA-256 KAT ("abc")
	abcSum := sumSHA256([]byte("abc"))
	if abcSum[0] != 0xba || abcSum[1] != 0x78 || abcSum[2] != 0x16 || abcSum[3] != 0xbf {
		return false
	}
	p1 := &gParser.Parts[1]
	if p1.BodyBytes != 0 || string(p1.Name[:p1.NameLen]) != "empty" {
		return false
	}
	return true
}

func buildSyntheticRequest(reqIdx uint32, boundary string) int {
	pos := 0
	pos = appendStr(pos, "preamble-")
	pos = appendDigits(pos, reqIdx)
	pos = appendStr(pos, "\r\n")

	seed := uint64(0x9e3779b97f4a7c15) ^ uint64(reqIdx*2654435761)
	numParts := int(4 + (reqIdx % 5))

	for p := 0; p < numParts; p++ {
		pos = appendStr(pos, "--")
		pos = appendStr(pos, boundary)
		pos = appendStr(pos, "\r\nContent-Disposition: form-data; name=\"field_")
		pos = appendDigits(pos, uint32(p))
		pos = appendStr(pos, "\"")
		if p%2 == 1 {
			pos = appendStr(pos, "; filename=\"upload_")
			pos = appendDigits(pos, reqIdx)
			pos = appendStr(pos, "_")
			pos = appendDigits(pos, uint32(p))
			pos = appendStr(pos, ".bin\"")
		}
		pos = appendStr(pos, "\r\nContent-Type: ")
		if p%2 == 1 {
			pos = appendStr(pos, "application/octet-stream\r\n\r\n")
		} else {
			pos = appendStr(pos, "application/json; charset=utf-8\r\n\r\n")
		}

		// Synthesize deterministic payload with embedded CR/LF and near-boundary decoys
		bodyLen := 180 + ((p * 271 + int(reqIdx)*97) % 1400)
		for k := 0; k < bodyLen; k++ {
			seed = seed*6364136223846793005 + 1442695040888963407
			if k == 40 && bodyLen > 70 {
				copy(gBodyBuf[pos:], "\r\n--decoy")
				pos += 9
				k += 8
				continue
			}
			b := byte(seed >> 56)
			if p%2 == 0 {
				b = 'a' + (b % 26)
			}
			gBodyBuf[pos] = b
			pos++
		}
		pos = appendStr(pos, "\r\n")
	}
	pos = appendStr(pos, "--")
	pos = appendStr(pos, boundary)
	pos = appendStr(pos, "--\r\n")
	return pos
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyKAT() {
		return 0xDEAD0001
	}

	boundaries := [4]string{
		"----WebKitFormBoundary7MA4YWxkTrZu0gW",
		"==glorp_multipart_stream_0123456789==",
		"__edge_upload_boundary_v1__",
		"---------------------------9051914041544843365972754266",
	}
	chunkSizes := [5]int{17, 43, 89, 137, 251}

	h := fnv.New64a()
	var u64buf [8]byte

	for req := uint32(0); req < 16; req++ {
		boundary := boundaries[req%4]
		totalLen := buildSyntheticRequest(req, boundary)
		if !gParser.Reset(boundary) {
			return 0xDEAD0002
		}

		chunkSz := chunkSizes[req%5]
		for off := 0; off < totalLen; off += chunkSz {
			end := off + chunkSz
			if end > totalLen {
				end = totalLen
			}
			gParser.Feed(gBodyBuf[off:end])
		}
		if gParser.HadError || gParser.state != stateDone {
			return 0xDEAD0003
		}

		for i := 0; i < gParser.PartCount; i++ {
			pt := &gParser.Parts[i]
			h.Write(pt.Name[:pt.NameLen])
			h.Write(pt.Filename[:pt.FilenameLen])
			h.Write(pt.ContentType[:pt.CTLen])
			b := pt.BodyBytes
			for k := 0; k < 8; k++ {
				u64buf[k] = byte(b >> (k * 8))
			}
			h.Write(u64buf[:])
			h.Write(pt.Digest[:])
			a32 := adler32.Checksum(pt.Digest[:])
			u64buf[0] = byte(a32)
			u64buf[1] = byte(a32 >> 8)
			u64buf[2] = byte(a32 >> 16)
			u64buf[3] = byte(a32 >> 24)
			h.Write(u64buf[:4])
		}
	}

	return h.Sum64()
}

func main() {}
