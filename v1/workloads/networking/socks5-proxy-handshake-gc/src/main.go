package main

import (
	"encoding/binary"
	"hash/fnv"
)

var (
	gSocks      SocksSession
	gWireBuf    [256]byte
	gReplyBuf   [128]byte
	gUdpPktBuf  [256]byte
)

func runKnownAnswerTests() bool {
	// 1. Auth + FQDN CONNECT handshake fed in fragmented 3-byte chunks
	gSocks.Reset(true)
	// Client greeting: VER=5, NMETHODS=2, [0x00, 0x02]
	// Auth subneg: VER=1, ULEN=9, "proxyuser", PLEN=9, "glorp2026"
	// CONNECT FQDN: VER=5, CMD=1, RSV=0, ATYP=3, len=11, "example.org", PORT=443
	pos := 0
	gWireBuf[pos+0] = 0x05
	gWireBuf[pos+1] = 0x02
	gWireBuf[pos+2] = 0x00
	gWireBuf[pos+3] = 0x02
	pos += 4

	gWireBuf[pos+0] = 0x01
	gWireBuf[pos+1] = 9
	pos += 2
	pos += copy(gWireBuf[pos:], "proxyuser")
	gWireBuf[pos] = 9
	pos++
	pos += copy(gWireBuf[pos:], "glorp2026")

	gWireBuf[pos+0] = 0x05
	gWireBuf[pos+1] = CmdConnect
	gWireBuf[pos+2] = 0x00
	gWireBuf[pos+3] = AtypDomain
	gWireBuf[pos+4] = 11
	pos += 5
	pos += copy(gWireBuf[pos:], "example.org")
	binary.BigEndian.PutUint16(gWireBuf[pos:pos+2], 443)
	pos += 2

	replyLen := 0
	for off := 0; off < pos; off += 3 {
		end := off + 3
		if end > pos {
			end = pos
		}
		replyLen += gSocks.FeedHandshakeBytes(gWireBuf[off:end], gReplyBuf[replyLen:])
	}
	if gSocks.State != HsEstablished || gSocks.SelectedMethod != MethodUserPass {
		return false
	}
	if gSocks.Dst.Atyp != AtypDomain || gSocks.Dst.FQDNLen != 11 || gSocks.Dst.Port != 443 {
		return false
	}
	// Expected replies: [5,2] + [1,0] + [5,0,0,1, 10,0,0,1, 0x04,0x38] => 14 bytes
	if replyLen != 14 || gReplyBuf[0] != 5 || gReplyBuf[1] != 2 || gReplyBuf[2] != 1 || gReplyBuf[3] != 0 || gReplyBuf[5] != 0 {
		return false
	}

	// 2. IPv6 CONNECT without auth
	gSocks.Reset(false)
	p := 0
	gWireBuf[p+0], gWireBuf[p+1], gWireBuf[p+2] = 0x05, 0x01, 0x00
	p += 3
	gWireBuf[p+0], gWireBuf[p+1], gWireBuf[p+2], gWireBuf[p+3] = 0x05, CmdConnect, 0x00, AtypIPv6
	p += 4
	for i := 0; i < 16; i++ {
		gWireBuf[p+i] = byte(0x20 + i)
	}
	p += 16
	binary.BigEndian.PutUint16(gWireBuf[p:p+2], 8443)
	p += 2
	rlen := gSocks.FeedHandshakeBytes(gWireBuf[:p], gReplyBuf[:])
	if gSocks.State != HsEstablished || gSocks.Dst.Atyp != AtypIPv6 || gSocks.Dst.Port != 8443 || rlen != 12 {
		return false
	}

	// 3. No acceptable auth method -> 0xFF and HsClosedError
	gSocks.Reset(true)
	gWireBuf[0], gWireBuf[1], gWireBuf[2] = 0x05, 0x01, MethodNoAuth
	rlen = gSocks.FeedHandshakeBytes(gWireBuf[:3], gReplyBuf[:])
	if gSocks.State != HsClosedError || rlen != 2 || gReplyBuf[1] != MethodNoAcceptable {
		return false
	}

	return true
}

func splitMix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !runKnownAnswerTests() {
		return 0xDEAD0001
	}

	h := fnv.New64a()
	var rng uint64 = 0x1928192950C550C5
	var scratch [8]byte

	domains := [4]string{
		"api.glorp.internal",
		"cdn-edge-04.example.net",
		"db.prod.cluster.local",
		"relay.v6.tunnel",
	}

	for sessIdx := 0; sessIdx < 48; sessIdx++ {
		r := splitMix64(&rng)
		requireAuth := (sessIdx % 3) != 0
		gSocks.Reset(requireAuth)

		pos := 0
		gWireBuf[pos] = SocksVersion5
		gWireBuf[pos+1] = 2
		gWireBuf[pos+2] = MethodNoAuth
		gWireBuf[pos+3] = MethodUserPass
		pos += 4

		if requireAuth {
			gWireBuf[pos] = AuthSubVer1
			gWireBuf[pos+1] = 9
			pos += 2
			pos += copy(gWireBuf[pos:], "proxyuser")
			// Inject 1 bad password every 12th session
			if sessIdx%12 == 11 {
				gWireBuf[pos] = 8
				pos++
				pos += copy(gWireBuf[pos:], "wrongpwd")
			} else {
				gWireBuf[pos] = 9
				pos++
				pos += copy(gWireBuf[pos:], "glorp2026")
			}
		}

		cmd := CmdConnect
		if sessIdx%7 == 5 {
			cmd = CmdUdpAssociate
		} else if sessIdx%11 == 9 {
			cmd = CmdBind
		}
		atypChoices := [3]uint8{AtypIPv4, AtypDomain, AtypIPv6}
		atyp := atypChoices[sessIdx%3]

		gWireBuf[pos] = SocksVersion5
		gWireBuf[pos+1] = cmd
		gWireBuf[pos+2] = 0x00
		gWireBuf[pos+3] = atyp
		pos += 4

		switch atyp {
		case AtypIPv4:
			binary.BigEndian.PutUint32(gWireBuf[pos:pos+4], uint32(r))
			pos += 4
		case AtypDomain:
			d := domains[sessIdx%len(domains)]
			gWireBuf[pos] = uint8(len(d))
			pos++
			pos += copy(gWireBuf[pos:], d)
		case AtypIPv6:
			binary.LittleEndian.PutUint64(gWireBuf[pos:pos+8], r)
			binary.LittleEndian.PutUint64(gWireBuf[pos+8:pos+16], splitMix64(&rng))
			pos += 16
		}
		port := uint16(80 + (r%60000))
		binary.BigEndian.PutUint16(gWireBuf[pos:pos+2], port)
		pos += 2

		// Feed with deterministic chunk sizes (1..7 bytes)
		chunkSz := 1 + (sessIdx % 7)
		replyLen := 0
		for off := 0; off < pos; off += chunkSz {
			end := off + chunkSz
			if end > pos {
				end = pos
			}
			replyLen += gSocks.FeedHandshakeBytes(gWireBuf[off:end], gReplyBuf[replyLen:])
		}

		if gSocks.State == HsEstablished {
			if gSocks.Cmd == CmdUdpAssociate {
				for u := 0; u < 4; u++ {
					gUdpPktBuf[0], gUdpPktBuf[1], gUdpPktBuf[2] = 0, 0, 0
					gUdpPktBuf[3] = AtypIPv4
					binary.BigEndian.PutUint32(gUdpPktBuf[4:8], uint32(0x0A000001+u))
					binary.BigEndian.PutUint16(gUdpPktBuf[8:10], uint16(5000+u))
					for k := 0; k < 24; k++ {
						gUdpPktBuf[10+k] = byte((sessIdx + u + k) & 0xFF)
					}
					gSocks.ParseUdpRelayPacket(gUdpPktBuf[:34])
				}
			} else {
				gSocks.RecordRelay(1024+uint64(r&4095), 2048+uint64((r>>12)&8191))
			}
		}

		_, _ = h.Write(gReplyBuf[:replyLen])
		binary.LittleEndian.PutUint64(scratch[:], uint64(gSocks.State)|
			(uint64(gSocks.Dst.Atyp)<<8)|
			(uint64(gSocks.Dst.Port)<<16)|
			(uint64(gSocks.LastReplyCode)<<32))
		_, _ = h.Write(scratch[:])
		binary.LittleEndian.PutUint64(scratch[:], gSocks.BytesTx^gSocks.BytesRx^gSocks.UdpPayloadHash)
		_, _ = h.Write(scratch[:])
	}

	return h.Sum64()
}
