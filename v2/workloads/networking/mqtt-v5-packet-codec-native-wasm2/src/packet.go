package main

import "encoding/binary"

// MQTT 5.0 Control Packet Types (§2.1.2)
const (
	PktConnect     byte = 1
	PktConnAck     byte = 2
	PktPublish     byte = 3
	PktPubAck      byte = 4
	PktPubRec      byte = 5
	PktPubRel      byte = 6
	PktPubComp     byte = 7
	PktSubscribe   byte = 8
	PktSubAck      byte = 9
	PktUnsubscribe byte = 10
	PktUnsubAck    byte = 11
	PktPingReq     byte = 12
	PktPingResp    byte = 13
	PktDisconnect  byte = 14
	PktAuth        byte = 15
)

type SubFilter struct {
	Filter        string
	MaxQoS        byte
	NoLocal       bool
	RetainAsPub   bool
	RetainHandler byte
}

type Packet struct {
	Type           byte
	Flags          byte
	DUP            bool
	QoS            byte
	Retain         bool
	PacketID       uint16
	ProtocolLevel  byte
	ConnectFlags   byte
	KeepAlive      uint16
	ClientID       string
	WillTopic      string
	WillPayload    []byte
	WillProps      Properties
	Username       string
	Password       []byte
	TopicName      string
	Payload        []byte
	ReasonCode     byte
	SessionPresent bool
	Props          Properties
	SubFilters     [8]SubFilter
	SubCount       int
	UnsubFilters   [8]string
	UnsubCount     int
	ReasonCodes    [8]byte
	ReasonCount    int
}

type CodecScratch struct {
	Body  []byte
	Props []byte
}

func (s *CodecScratch) Reset() {
	s.Body = s.Body[:0]
	s.Props = s.Props[:0]
}

func EncodePacket(dst []byte, pkt *Packet, sc *CodecScratch) ([]byte, bool) {
	sc.Reset()
	body := sc.Body
	var ok bool
	fixedFlags := pkt.Flags

	switch pkt.Type {
	case PktConnect:
		fixedFlags = 0
		if body, ok = AppendMQTTString(body, "MQTT"); !ok {
			return dst, false
		}
		body = append(body, 5, pkt.ConnectFlags)
		body = appendU16BE(body, pkt.KeepAlive)
		if body, ok = EncodeProperties(body, &pkt.Props, &sc.Props); !ok {
			return dst, false
		}
		if body, ok = AppendMQTTString(body, pkt.ClientID); !ok {
			return dst, false
		}
		if (pkt.ConnectFlags & 0x04) != 0 { // Will flag
			if body, ok = EncodeProperties(body, &pkt.WillProps, &sc.Props); !ok {
				return dst, false
			}
			if body, ok = AppendMQTTString(body, pkt.WillTopic); !ok {
				return dst, false
			}
			if body, ok = AppendMQTTBinary(body, pkt.WillPayload); !ok {
				return dst, false
			}
		}
		if (pkt.ConnectFlags & 0x80) != 0 {
			if body, ok = AppendMQTTString(body, pkt.Username); !ok {
				return dst, false
			}
		}
		if (pkt.ConnectFlags & 0x40) != 0 {
			if body, ok = AppendMQTTBinary(body, pkt.Password); !ok {
				return dst, false
			}
		}

	case PktConnAck:
		fixedFlags = 0
		var sp byte
		if pkt.SessionPresent {
			sp = 1
		}
		body = append(body, sp, pkt.ReasonCode)
		if body, ok = EncodeProperties(body, &pkt.Props, &sc.Props); !ok {
			return dst, false
		}

	case PktPublish:
		fixedFlags = (pkt.QoS & 0x03) << 1
		if pkt.DUP {
			fixedFlags |= 0x08
		}
		if pkt.Retain {
			fixedFlags |= 0x01
		}
		if body, ok = AppendMQTTString(body, pkt.TopicName); !ok {
			return dst, false
		}
		if pkt.QoS > 0 {
			body = appendU16BE(body, pkt.PacketID)
		}
		if body, ok = EncodeProperties(body, &pkt.Props, &sc.Props); !ok {
			return dst, false
		}
		body = append(body, pkt.Payload...)

	case PktPubAck, PktPubRec, PktPubRel, PktPubComp:
		if pkt.Type == PktPubRel {
			fixedFlags = 0x02
		} else {
			fixedFlags = 0
		}
		body = appendU16BE(body, pkt.PacketID)
		if pkt.ReasonCode != 0 || pkt.Props.HasReasonString || pkt.Props.UserPropCount > 0 {
			body = append(body, pkt.ReasonCode)
			if body, ok = EncodeProperties(body, &pkt.Props, &sc.Props); !ok {
				return dst, false
			}
		}

	case PktSubscribe:
		fixedFlags = 0x02
		body = appendU16BE(body, pkt.PacketID)
		if body, ok = EncodeProperties(body, &pkt.Props, &sc.Props); !ok {
			return dst, false
		}
		for i := 0; i < pkt.SubCount; i++ {
			sf := &pkt.SubFilters[i]
			if body, ok = AppendMQTTString(body, sf.Filter); !ok {
				return dst, false
			}
			opts := sf.MaxQoS & 0x03
			if sf.NoLocal {
				opts |= 0x04
			}
			if sf.RetainAsPub {
				opts |= 0x08
			}
			opts |= (sf.RetainHandler & 0x03) << 4
			body = append(body, opts)
		}

	case PktSubAck, PktUnsubAck:
		fixedFlags = 0
		body = appendU16BE(body, pkt.PacketID)
		if body, ok = EncodeProperties(body, &pkt.Props, &sc.Props); !ok {
			return dst, false
		}
		body = append(body, pkt.ReasonCodes[:pkt.ReasonCount]...)

	case PktUnsubscribe:
		fixedFlags = 0x02
		body = appendU16BE(body, pkt.PacketID)
		if body, ok = EncodeProperties(body, &pkt.Props, &sc.Props); !ok {
			return dst, false
		}
		for i := 0; i < pkt.UnsubCount; i++ {
			if body, ok = AppendMQTTString(body, pkt.UnsubFilters[i]); !ok {
				return dst, false
			}
		}

	case PktPingReq, PktPingResp:
		fixedFlags = 0

	case PktDisconnect, PktAuth:
		fixedFlags = 0
		if pkt.ReasonCode != 0 || pkt.Props.HasSessionExpiry || pkt.Props.HasReasonString || pkt.Props.HasAuthMethod {
			body = append(body, pkt.ReasonCode)
			if body, ok = EncodeProperties(body, &pkt.Props, &sc.Props); !ok {
				return dst, false
			}
		}

	default:
		return dst, false
	}

	sc.Body = body
	dst = append(dst, (pkt.Type<<4)|(fixedFlags&0x0F))
	if dst, ok = EncodeVarInt(dst, uint32(len(body))); !ok {
		return dst, false
	}
	dst = append(dst, body...)
	return dst, true
}

func DecodePacket(src []byte, pkt *Packet) (int, bool) {
	*pkt = Packet{}
	if len(src) < 2 {
		return 0, false
	}
	hdr := src[0]
	pkt.Type = hdr >> 4
	pkt.Flags = hdr & 0x0F

	remLen, hdrBytes, ok := DecodeVarInt(src[1:])
	if !ok {
		return 0, false
	}
	totalLen := 1 + hdrBytes + int(remLen)
	if totalLen > len(src) {
		return 0, false
	}
	body := src[1+hdrBytes : totalLen]
	off := 0

	switch pkt.Type {
	case PktConnect:
		if pkt.Flags != 0 {
			return 0, false
		}
		proto, n, sok := ReadMQTTString(body[off:])
		if !sok || proto != "MQTT" {
			return 0, false
		}
		off += n
		if off+4 > len(body) {
			return 0, false
		}
		pkt.ProtocolLevel = body[off]
		pkt.ConnectFlags = body[off+1]
		pkt.KeepAlive = binary.BigEndian.Uint16(body[off+2 : off+4])
		off += 4
		if pkt.ProtocolLevel != 5 || (pkt.ConnectFlags&0x01) != 0 {
			return 0, false
		}
		pn, pok := DecodeProperties(body[off:], &pkt.Props)
		if !pok {
			return 0, false
		}
		off += pn
		cid, cn, cok := ReadMQTTString(body[off:])
		if !cok {
			return 0, false
		}
		pkt.ClientID = cid
		off += cn
		if (pkt.ConnectFlags & 0x04) != 0 {
			wpn, wpok := DecodeProperties(body[off:], &pkt.WillProps)
			if !wpok {
				return 0, false
			}
			off += wpn
			wt, wtn, wtok := ReadMQTTString(body[off:])
			if !wtok {
				return 0, false
			}
			pkt.WillTopic = wt
			off += wtn
			wp, wpn2, wpok2 := ReadMQTTBinary(body[off:])
			if !wpok2 {
				return 0, false
			}
			pkt.WillPayload = wp
			off += wpn2
		}
		if (pkt.ConnectFlags & 0x80) != 0 {
			u, un, uok := ReadMQTTString(body[off:])
			if !uok {
				return 0, false
			}
			pkt.Username = u
			off += un
		}
		if (pkt.ConnectFlags & 0x40) != 0 {
			pw, pwn, pwok := ReadMQTTBinary(body[off:])
			if !pwok {
				return 0, false
			}
			pkt.Password = pw
			off += pwn
		}
		if off != len(body) {
			return 0, false
		}

	case PktConnAck:
		if pkt.Flags != 0 || len(body) < 2 {
			return 0, false
		}
		pkt.SessionPresent = (body[0] & 0x01) != 0
		pkt.ReasonCode = body[1]
		off = 2
		pn, pok := DecodeProperties(body[off:], &pkt.Props)
		if !pok || off+pn != len(body) {
			return 0, false
		}

	case PktPublish:
		pkt.DUP = (pkt.Flags & 0x08) != 0
		pkt.QoS = (pkt.Flags >> 1) & 0x03
		pkt.Retain = (pkt.Flags & 0x01) != 0
		if pkt.QoS == 3 {
			return 0, false
		}
		t, n, tok := ReadMQTTString(body[off:])
		if !tok {
			return 0, false
		}
		pkt.TopicName = t
		off += n
		if pkt.QoS > 0 {
			if off+2 > len(body) {
				return 0, false
			}
			pkt.PacketID = binary.BigEndian.Uint16(body[off : off+2])
			if pkt.PacketID == 0 {
				return 0, false
			}
			off += 2
		}
		pn, pok := DecodeProperties(body[off:], &pkt.Props)
		if !pok {
			return 0, false
		}
		off += pn
		pkt.Payload = body[off:]

	case PktPubAck, PktPubRec, PktPubRel, PktPubComp:
		expectedFlag := byte(0)
		if pkt.Type == PktPubRel {
			expectedFlag = 0x02
		}
		if pkt.Flags != expectedFlag || len(body) < 2 {
			return 0, false
		}
		pkt.PacketID = binary.BigEndian.Uint16(body[0:2])
		off = 2
		if off < len(body) {
			pkt.ReasonCode = body[off]
			off++
			if off < len(body) {
				pn, pok := DecodeProperties(body[off:], &pkt.Props)
				if !pok || off+pn != len(body) {
					return 0, false
				}
			}
		}

	case PktSubscribe:
		if pkt.Flags != 0x02 || len(body) < 3 {
			return 0, false
		}
		pkt.PacketID = binary.BigEndian.Uint16(body[0:2])
		off = 2
		pn, pok := DecodeProperties(body[off:], &pkt.Props)
		if !pok {
			return 0, false
		}
		off += pn
		for off < len(body) {
			f, fn, fok := ReadMQTTString(body[off:])
			if !fok || off+fn >= len(body) {
				return 0, false
			}
			off += fn
			opts := body[off]
			off++
			if (opts&0x03) == 3 || (opts&0xC0) != 0 {
				return 0, false
			}
			if pkt.SubCount < len(pkt.SubFilters) {
				pkt.SubFilters[pkt.SubCount] = SubFilter{
					Filter:        f,
					MaxQoS:        opts & 0x03,
					NoLocal:       (opts & 0x04) != 0,
					RetainAsPub:   (opts & 0x08) != 0,
					RetainHandler: (opts >> 4) & 0x03,
				}
				pkt.SubCount++
			}
		}
		if pkt.SubCount == 0 {
			return 0, false
		}

	case PktSubAck, PktUnsubAck:
		if pkt.Flags != 0 || len(body) < 3 {
			return 0, false
		}
		pkt.PacketID = binary.BigEndian.Uint16(body[0:2])
		off = 2
		pn, pok := DecodeProperties(body[off:], &pkt.Props)
		if !pok {
			return 0, false
		}
		off += pn
		for off < len(body) {
			if pkt.ReasonCount < len(pkt.ReasonCodes) {
				pkt.ReasonCodes[pkt.ReasonCount] = body[off]
				pkt.ReasonCount++
			}
			off++
		}

	case PktUnsubscribe:
		if pkt.Flags != 0x02 || len(body) < 3 {
			return 0, false
		}
		pkt.PacketID = binary.BigEndian.Uint16(body[0:2])
		off = 2
		pn, pok := DecodeProperties(body[off:], &pkt.Props)
		if !pok {
			return 0, false
		}
		off += pn
		for off < len(body) {
			f, fn, fok := ReadMQTTString(body[off:])
			if !fok {
				return 0, false
			}
			off += fn
			if pkt.UnsubCount < len(pkt.UnsubFilters) {
				pkt.UnsubFilters[pkt.UnsubCount] = f
				pkt.UnsubCount++
			}
		}
		if pkt.UnsubCount == 0 {
			return 0, false
		}

	case PktPingReq, PktPingResp:
		if pkt.Flags != 0 || len(body) != 0 {
			return 0, false
		}

	case PktDisconnect, PktAuth:
		if pkt.Flags != 0 {
			return 0, false
		}
		if len(body) > 0 {
			pkt.ReasonCode = body[0]
			off = 1
			if off < len(body) {
				pn, pok := DecodeProperties(body[off:], &pkt.Props)
				if !pok || off+pn != len(body) {
					return 0, false
				}
			}
		}

	default:
		return 0, false
	}

	return totalLen, true
}
