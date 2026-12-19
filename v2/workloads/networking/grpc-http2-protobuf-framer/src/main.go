package main

import (
	"bytes"
	"encoding/binary"
	_ "unsafe"
)

//go:linkname tinygoInit _initialize
func tinygoInit()

var (
	gInitialized bool
	gRing        FrameRing
	gProtoBuf    [512]byte
	gLpmBuf      [512]byte
	gWireChunk   [512]byte
	gReasm       [8][1024]byte
	gReasmLen    [8]int
	gTimeout     [24]byte
	gTrailer     [64]byte
	gDecompOut   bytes.Buffer
	gGzip        GzipPool
)

func fnv1a64(h uint64, v uint64) uint64 {
	return (h ^ v) * 1099511628211
}

//export benchmark
func benchmark() uint64 {
	if !gInitialized {
		tinygoInit()
		gInitialized = true
	}
	gRing.Reset()
	for i := 0; i < 8; i++ {
		gReasmLen[i] = 0
	}

	var h uint64 = 14695981039346656037

	// 1. Validate grpc-timeout unit parsing and formatting
	timeouts := [6]string{"250m", "15S", "500u", "2M", "1H", "95000n"}
	for i := 0; i < 6; i++ {
		ns, ok := parseGrpcTimeout([]byte(timeouts[i]))
		if !ok {
			return 0xDEAD0001
		}
		n := formatGrpcTimeout(ns, gTimeout[:])
		h = fnv1a64(h, uint64(ns)^uint64(n))
	}

	// 2. Pack 48 gRPC streams across compressed/uncompressed LPMs split into HTTP/2 DATA chunks
	statuses := [6]uint32{
		grpcStatusOK,
		grpcStatusOK,
		grpcStatusOK,
		grpcStatusDeadlineExceeded,
		grpcStatusResourceExhausted,
		grpcStatusUnavailable,
	}
	trailerMsgs := [6]string{
		"ok",
		"ok",
		"ok",
		"context%20deadline%20exceeded",
		"quota%20exhausted%3A%20100%25",
		"upstream%20reset",
	}

	for rpc := 0; rpc < 48; rpc++ {
		streamSlot := rpc & 7
		streamID := uint32(1 + rpc*2)
		useGzip := (rpc & 1) == 0

		var msg RpcMessage
		msg.Seq = uint64(1000 + rpc*7)
		if (rpc & 1) == 0 {
			msg.Delta = int64(256 + rpc*13)
		} else {
			msg.Delta = -int64(128 + rpc*9)
		}
		msg.ServiceID = uint32(0x4100 + (rpc % 12))
		route := "/grpc.mesh.Router/ForwardBatch"
		msg.RouteLen = copy(msg.RouteTag[:], route)
		msg.PayLen = 64 + ((rpc * 11) % 64)
		for b := 0; b < msg.PayLen; b++ {
			// Repeatable structured pattern so gzip compresses meaningfully
			msg.Payload[b] = byte(((rpc + b) & 7) + 'a')
		}

		rawLen := encodeProtobuf(&msg, gProtoBuf[:])
		body := gProtoBuf[:rawLen]
		compFlag := byte(0)
		if useGzip {
			compBytes, ok := gGzip.Compress(body)
			if !ok {
				return 0xDEAD0002
			}
			body = compBytes
			compFlag = 1
		}

		// Write 5-byte gRPC Length-Prefixed Message header
		gLpmBuf[0] = compFlag
		binary.BigEndian.PutUint32(gLpmBuf[1:5], uint32(len(body)))
		lpmLen := 5 + copy(gLpmBuf[5:], body)

		// Split LPM across 2 HTTP/2 DATA frames and push into ring
		split := lpmLen / 2
		for chunkIdx := 0; chunkIdx < 2; chunkIdx++ {
			start := 0
			end := split
			flags := byte(0)
			if chunkIdx == 1 {
				start = split
				end = lpmLen
			}
			var f H2Frame
			wlen := writeH2Frame(gWireChunk[:], h2FrameData, flags, streamID, gLpmBuf[start:end])
			ln, ft, fl, sid, ok := parseH2FrameHeader(gWireChunk[:wlen])
			if !ok {
				return 0xDEAD0003
			}
			f.Length = ln
			f.Type = ft
			f.Flags = fl
			f.StreamID = sid
			copy(f.Payload[:], gWireChunk[9:wlen])
			if !gRing.Push(f) {
				return 0xDEAD0004
			}
		}

		// Push trailing HEADERS frame (END_STREAM | END_HEADERS) with grpc-status & grpc-message
		stCode := statuses[rpc%6]
		tMsg := trailerMsgs[rpc%6]
		tLen := 0
		gWireChunk[tLen] = byte(stCode)
		tLen++
		tLen += copy(gWireChunk[tLen:], tMsg)
		var tf H2Frame
		tf.Length = uint32(tLen)
		tf.Type = h2FrameHeaders
		tf.Flags = h2FlagEndStream | h2FlagEndHeaders
		tf.StreamID = streamID
		copy(tf.Payload[:], gWireChunk[:tLen])
		if !gRing.Push(tf) {
			return 0xDEAD0005
		}

		// Drain ring and reassemble frames for streamSlot
		for {
			fr, ok := gRing.Pop()
			if !ok {
				break
			}
			if fr.Type == h2FrameData {
				off := gReasmLen[streamSlot]
				n := copy(gReasm[streamSlot][off:], fr.Payload[:fr.Length])
				gReasmLen[streamSlot] += n
			} else if fr.Type == h2FrameHeaders && (fr.Flags&h2FlagEndStream) != 0 {
				// Parse complete LPM from reassembly buffer
				rLen := gReasmLen[streamSlot]
				gReasmLen[streamSlot] = 0
				if rLen < 5 {
					return 0xDEAD0006
				}
				cFlag := gReasm[streamSlot][0]
				msgLen := int(binary.BigEndian.Uint32(gReasm[streamSlot][1:5]))
				if 5+msgLen != rLen {
					return 0xDEAD0007
				}
				wireProto := gReasm[streamSlot][5 : 5+msgLen]
				if cFlag == 1 {
					if !gGzip.Decompress(wireProto, &gDecompOut) {
						return 0xDEAD0008
					}
					wireProto = gDecompOut.Bytes()
				}
				seq, delta, svc, csum, ok := decodeProtobuf(wireProto)
				if !ok || seq != msg.Seq || delta != msg.Delta || svc != msg.ServiceID {
					return 0xDEAD0009
				}

				rxStatus := uint32(fr.Payload[0])
				decLen := unescapeGrpcMessage(fr.Payload[1:fr.Length], gTrailer[:])

				h = fnv1a64(h, seq^uint64(svc)^uint64(csum))
				h = fnv1a64(h, uint64(rxStatus)|(uint64(decLen)<<16)|(uint64(msgLen)<<32))
			}
		}
	}

	return h
}

func main() {}
