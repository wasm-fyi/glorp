package main

import (
	"bytes"
	"encoding/binary"
)

const (
	SocksVersion5 uint8 = 0x05
	AuthSubVer1   uint8 = 0x01

	MethodNoAuth       uint8 = 0x00
	MethodGssapi       uint8 = 0x01
	MethodUserPass     uint8 = 0x02
	MethodNoAcceptable uint8 = 0xFF

	CmdConnect      uint8 = 0x01
	CmdBind         uint8 = 0x02
	CmdUdpAssociate uint8 = 0x03

	AtypIPv4   uint8 = 0x01
	AtypDomain uint8 = 0x03
	AtypIPv6   uint8 = 0x04

	RepSucceeded       uint8 = 0x00
	RepGeneralFailure  uint8 = 0x01
	RepCmdNotSupported uint8 = 0x07
	RepAtypNotSupp     uint8 = 0x08
)

type HandshakeState uint8

const (
	HsInit HandshakeState = iota
	HsAuthSubneg
	HsRequest
	HsEstablished
	HsClosedError
)

// SocksAddr acts as a tagged union for IPv4 / IPv6 / FQDN destination addresses.
type SocksAddr struct {
	Atyp    uint8
	IPv4    [4]byte
	IPv6    [16]byte
	FQDN    [256]byte
	FQDNLen uint8
	Port    uint16
}

type SocksSession struct {
	State          HandshakeState
	RequireAuth    bool
	SelectedMethod uint8
	AuthUser       [64]byte
	AuthUserLen    uint8
	Cmd            uint8
	Dst            SocksAddr
	BindAddr       SocksAddr
	LastReplyCode  uint8
	BytesTx        uint64
	BytesRx        uint64
	UdpPackets     uint32
	UdpPayloadHash uint64
	rxBuf          [512]byte
	rxLen          int
}

func (s *SocksSession) Reset(requireAuth bool) {
	*s = SocksSession{
		State:          HsInit,
		RequireAuth:    requireAuth,
		SelectedMethod: MethodNoAcceptable,
		UdpPayloadHash: 14695981039346656037,
	}
	// Default bound address 10.0.0.1:1080
	s.BindAddr.Atyp = AtypIPv4
	s.BindAddr.IPv4 = [4]byte{10, 0, 0, 1}
	s.BindAddr.Port = 1080
}

func encodeAddrWire(addr *SocksAddr, out []byte) int {
	if len(out) < 4 {
		return 0
	}
	out[0] = addr.Atyp
	off := 1
	switch addr.Atyp {
	case AtypIPv4:
		if off+6 > len(out) {
			return 0
		}
		copy(out[off:off+4], addr.IPv4[:])
		off += 4
	case AtypDomain:
		if off+1+int(addr.FQDNLen)+2 > len(out) {
			return 0
		}
		out[off] = addr.FQDNLen
		off++
		copy(out[off:off+int(addr.FQDNLen)], addr.FQDN[:addr.FQDNLen])
		off += int(addr.FQDNLen)
	case AtypIPv6:
		if off+18 > len(out) {
			return 0
		}
		copy(out[off:off+16], addr.IPv6[:])
		off += 16
	default:
		return 0
	}
	binary.BigEndian.PutUint16(out[off:off+2], addr.Port)
	return off + 2
}

func parseAddrWire(buf []byte, dst *SocksAddr) (consumed int, repCode uint8) {
	if len(buf) < 1 {
		return 0, RepGeneralFailure
	}
	atyp := buf[0]
	*dst = SocksAddr{Atyp: atyp}
	off := 1
	switch atyp {
	case AtypIPv4:
		if len(buf) < off+4+2 {
			return 0, RepGeneralFailure
		}
		copy(dst.IPv4[:], buf[off:off+4])
		off += 4
	case AtypDomain:
		if len(buf) < off+1 {
			return 0, RepGeneralFailure
		}
		dlen := int(buf[off])
		off++
		if dlen == 0 || len(buf) < off+dlen+2 {
			return 0, RepGeneralFailure
		}
		dst.FQDNLen = uint8(dlen)
		copy(dst.FQDN[:dlen], buf[off:off+dlen])
		off += dlen
	case AtypIPv6:
		if len(buf) < off+16+2 {
			return 0, RepGeneralFailure
		}
		copy(dst.IPv6[:], buf[off:off+16])
		off += 16
	default:
		return 0, RepAtypNotSupp
	}
	dst.Port = binary.BigEndian.Uint16(buf[off : off+2])
	return off + 2, RepSucceeded
}

var (
	validUser = []byte("proxyuser")
	validPass = []byte("glorp2026")
)

// FeedHandshakeBytes parses incoming client handshake bytes (even if fragmented) and writes
// server reply bytes to replyOut, returning bytes written to replyOut.
func (s *SocksSession) FeedHandshakeBytes(chunk []byte, replyOut []byte) int {
	if s.State == HsClosedError || s.State == HsEstablished {
		return 0
	}
	if s.rxLen+len(chunk) > len(s.rxBuf) {
		s.State = HsClosedError
		return 0
	}
	copy(s.rxBuf[s.rxLen:], chunk)
	s.rxLen += len(chunk)

	written := 0
	for s.rxLen > 0 && s.State != HsEstablished && s.State != HsClosedError {
		buf := s.rxBuf[:s.rxLen]
		switch s.State {
		case HsInit:
			if len(buf) < 2 {
				return written
			}
			if buf[0] != SocksVersion5 {
				s.State = HsClosedError
				return written
			}
			nmethods := int(buf[1])
			if nmethods == 0 || len(buf) < 2+nmethods {
				return written
			}
			methods := buf[2 : 2+nmethods]
			chosen := MethodNoAcceptable
			if s.RequireAuth {
				if bytes.IndexByte(methods, MethodUserPass) >= 0 {
					chosen = MethodUserPass
				}
			} else {
				if bytes.IndexByte(methods, MethodNoAuth) >= 0 {
					chosen = MethodNoAuth
				} else if bytes.IndexByte(methods, MethodUserPass) >= 0 {
					chosen = MethodUserPass
				}
			}
			s.SelectedMethod = chosen
			if written+2 <= len(replyOut) {
				replyOut[written] = SocksVersion5
				replyOut[written+1] = chosen
				written += 2
			}
			consumed := 2 + nmethods
			copy(s.rxBuf[:], s.rxBuf[consumed:s.rxLen])
			s.rxLen -= consumed
			if chosen == MethodNoAcceptable {
				s.State = HsClosedError
			} else if chosen == MethodUserPass {
				s.State = HsAuthSubneg
			} else {
				s.State = HsRequest
			}

		case HsAuthSubneg:
			if len(buf) < 2 {
				return written
			}
			if buf[0] != AuthSubVer1 {
				s.State = HsClosedError
				return written
			}
			ulen := int(buf[1])
			if len(buf) < 2+ulen+1 {
				return written
			}
			plen := int(buf[2+ulen])
			total := 2 + ulen + 1 + plen
			if len(buf) < total {
				return written
			}
			user := buf[2 : 2+ulen]
			pass := buf[2+ulen+1 : total]
			authOk := bytes.Equal(user, validUser) && bytes.Equal(pass, validPass)
			status := uint8(0x01)
			if authOk {
				status = 0x00
				if ulen <= len(s.AuthUser) {
					copy(s.AuthUser[:], user)
					s.AuthUserLen = uint8(ulen)
				}
				s.State = HsRequest
			} else {
				s.State = HsClosedError
			}
			if written+2 <= len(replyOut) {
				replyOut[written] = AuthSubVer1
				replyOut[written+1] = status
				written += 2
			}
			copy(s.rxBuf[:], s.rxBuf[total:s.rxLen])
			s.rxLen -= total

		case HsRequest:
			if len(buf) < 4 {
				return written
			}
			if buf[0] != SocksVersion5 || buf[2] != 0x00 {
				s.State = HsClosedError
				return written
			}
			cmd := buf[1]
			if cmd != CmdConnect && cmd != CmdBind && cmd != CmdUdpAssociate {
				s.LastReplyCode = RepCmdNotSupported
				s.State = HsClosedError
				return written + s.writeReply(RepCmdNotSupported, replyOut[written:])
			}
			// Ensure complete address is present before consuming
			atyp := buf[3]
			need := 4
			switch atyp {
			case AtypIPv4:
				need += 4 + 2
			case AtypDomain:
				if len(buf) < 5 {
					return written
				}
				need += 1 + int(buf[4]) + 2
			case AtypIPv6:
				need += 16 + 2
			default:
				s.LastReplyCode = RepAtypNotSupp
				s.State = HsClosedError
				return written + s.writeReply(RepAtypNotSupp, replyOut[written:])
			}
			if len(buf) < need {
				return written
			}
			addrConsumed, rep := parseAddrWire(buf[3:], &s.Dst)
			if rep != RepSucceeded {
				s.LastReplyCode = rep
				s.State = HsClosedError
				return written + s.writeReply(rep, replyOut[written:])
			}
			s.Cmd = cmd
			s.LastReplyCode = RepSucceeded
			s.State = HsEstablished
			total := 3 + addrConsumed
			copy(s.rxBuf[:], s.rxBuf[total:s.rxLen])
			s.rxLen -= total
			written += s.writeReply(RepSucceeded, replyOut[written:])
		}
	}
	return written
}

func (s *SocksSession) writeReply(rep uint8, out []byte) int {
	if len(out) < 4 {
		return 0
	}
	out[0] = SocksVersion5
	out[1] = rep
	out[2] = 0x00
	n := encodeAddrWire(&s.BindAddr, out[3:])
	if n == 0 {
		return 0
	}
	return 3 + n
}

func (s *SocksSession) RecordRelay(txBytes, rxBytes uint64) {
	if s.State == HsEstablished {
		s.BytesTx += txBytes
		s.BytesRx += rxBytes
	}
}

// ParseUdpRelayPacket parses RFC 1928 Section 7 UDP request header (RSV(2)|FRAG(1)|ATYP|DST|PORT|DATA).
func (s *SocksSession) ParseUdpRelayPacket(pkt []byte) bool {
	if s.State != HsEstablished || s.Cmd != CmdUdpAssociate || len(pkt) < 4 {
		return false
	}
	if pkt[0] != 0x00 || pkt[1] != 0x00 {
		return false
	}
	// FRAG = pkt[2]
	var udpDst SocksAddr
	consumed, rep := parseAddrWire(pkt[3:], &udpDst)
	if rep != RepSucceeded {
		return false
	}
	payload := pkt[3+consumed:]
	s.UdpPackets++
	s.BytesTx += uint64(len(payload))
	s.UdpPayloadHash ^= uint64(udpDst.Port) << 16
	s.UdpPayloadHash *= 1099511628211
	for i := 0; i < len(payload); i++ {
		s.UdpPayloadHash ^= uint64(payload[i])
		s.UdpPayloadHash *= 1099511628211
	}
	return true
}
