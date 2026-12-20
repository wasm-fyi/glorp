package main

import "encoding/binary"

// MQTT 5.0 Property Identifiers (§2.2.2.2)
const (
	PropPayloadFormatIndicator  byte = 0x01
	PropMessageExpiryInterval   byte = 0x02
	PropContentType             byte = 0x03
	PropResponseTopic           byte = 0x08
	PropCorrelationData         byte = 0x09
	PropSubscriptionIdentifier  byte = 0x0B
	PropSessionExpiryInterval   byte = 0x11
	PropAssignedClientID        byte = 0x12
	PropServerKeepAlive         byte = 0x13
	PropAuthMethod              byte = 0x15
	PropAuthData                byte = 0x16
	PropRequestProblemInfo      byte = 0x17
	PropWillDelayInterval       byte = 0x18
	PropRequestResponseInfo     byte = 0x19
	PropResponseInfo            byte = 0x1A
	PropServerReference         byte = 0x1C
	PropReasonString            byte = 0x1F
	PropReceiveMaximum          byte = 0x21
	PropTopicAliasMaximum       byte = 0x22
	PropTopicAlias              byte = 0x23
	PropMaximumQoS              byte = 0x24
	PropRetainAvailable         byte = 0x25
	PropUserProperty            byte = 0x26
	PropMaximumPacketSize       byte = 0x27
	PropWildcardSubAvailable    byte = 0x28
	PropSubIDAvailable          byte = 0x29
	PropSharedSubAvailable      byte = 0x2A
)

type UserProp struct {
	Key string
	Val string
}

type Properties struct {
	HasPayloadFormat     bool
	PayloadFormat        byte
	HasMessageExpiry     bool
	MessageExpiry        uint32
	HasContentType       bool
	ContentType          string
	HasResponseTopic     bool
	ResponseTopic        string
	HasCorrelationData   bool
	CorrelationData      []byte
	SubIDs               [4]uint32
	SubIDCount           int
	HasSessionExpiry     bool
	SessionExpiry        uint32
	HasAssignedClientID  bool
	AssignedClientID     string
	HasServerKeepAlive   bool
	ServerKeepAlive      uint16
	HasAuthMethod        bool
	AuthMethod           string
	HasAuthData          bool
	AuthData             []byte
	HasRequestProblem    bool
	RequestProblem       byte
	HasWillDelay         bool
	WillDelay            uint32
	HasRequestResponse   bool
	RequestResponse      byte
	HasResponseInfo      bool
	ResponseInfo         string
	HasServerReference   bool
	ServerReference      string
	HasReasonString      bool
	ReasonString         string
	HasReceiveMaximum    bool
	ReceiveMaximum       uint16
	HasTopicAliasMax     bool
	TopicAliasMax        uint16
	HasTopicAlias        bool
	TopicAlias           uint16
	HasMaximumQoS        bool
	MaximumQoS           byte
	HasRetainAvailable   bool
	RetainAvailable      byte
	HasMaxPacketSize     bool
	MaxPacketSize        uint32
	HasWildcardSubAvail  bool
	WildcardSubAvail     byte
	HasSubIDAvail        bool
	SubIDAvail           byte
	HasSharedSubAvail    bool
	SharedSubAvail       byte
	UserProps            [8]UserProp
	UserPropCount        int
}

func appendU16BE(dst []byte, v uint16) []byte {
	return append(dst, byte(v>>8), byte(v))
}

func appendU32BE(dst []byte, v uint32) []byte {
	return append(dst, byte(v>>24), byte(v>>16), byte(v>>8), byte(v))
}

func EncodeProperties(dst []byte, p *Properties, scratch *[]byte) ([]byte, bool) {
	buf := (*scratch)[:0]
	var ok bool

	if p.HasPayloadFormat {
		buf = append(buf, PropPayloadFormatIndicator, p.PayloadFormat)
	}
	if p.HasMessageExpiry {
		buf = append(buf, PropMessageExpiryInterval)
		buf = appendU32BE(buf, p.MessageExpiry)
	}
	if p.HasContentType {
		buf = append(buf, PropContentType)
		if buf, ok = AppendMQTTString(buf, p.ContentType); !ok {
			return dst, false
		}
	}
	if p.HasResponseTopic {
		buf = append(buf, PropResponseTopic)
		if buf, ok = AppendMQTTString(buf, p.ResponseTopic); !ok {
			return dst, false
		}
	}
	if p.HasCorrelationData {
		buf = append(buf, PropCorrelationData)
		if buf, ok = AppendMQTTBinary(buf, p.CorrelationData); !ok {
			return dst, false
		}
	}
	for i := 0; i < p.SubIDCount; i++ {
		buf = append(buf, PropSubscriptionIdentifier)
		if buf, ok = EncodeVarInt(buf, p.SubIDs[i]); !ok {
			return dst, false
		}
	}
	if p.HasSessionExpiry {
		buf = append(buf, PropSessionExpiryInterval)
		buf = appendU32BE(buf, p.SessionExpiry)
	}
	if p.HasAssignedClientID {
		buf = append(buf, PropAssignedClientID)
		if buf, ok = AppendMQTTString(buf, p.AssignedClientID); !ok {
			return dst, false
		}
	}
	if p.HasServerKeepAlive {
		buf = append(buf, PropServerKeepAlive)
		buf = appendU16BE(buf, p.ServerKeepAlive)
	}
	if p.HasAuthMethod {
		buf = append(buf, PropAuthMethod)
		if buf, ok = AppendMQTTString(buf, p.AuthMethod); !ok {
			return dst, false
		}
	}
	if p.HasAuthData {
		buf = append(buf, PropAuthData)
		if buf, ok = AppendMQTTBinary(buf, p.AuthData); !ok {
			return dst, false
		}
	}
	if p.HasRequestProblem {
		buf = append(buf, PropRequestProblemInfo, p.RequestProblem)
	}
	if p.HasWillDelay {
		buf = append(buf, PropWillDelayInterval)
		buf = appendU32BE(buf, p.WillDelay)
	}
	if p.HasRequestResponse {
		buf = append(buf, PropRequestResponseInfo, p.RequestResponse)
	}
	if p.HasResponseInfo {
		buf = append(buf, PropResponseInfo)
		if buf, ok = AppendMQTTString(buf, p.ResponseInfo); !ok {
			return dst, false
		}
	}
	if p.HasServerReference {
		buf = append(buf, PropServerReference)
		if buf, ok = AppendMQTTString(buf, p.ServerReference); !ok {
			return dst, false
		}
	}
	if p.HasReasonString {
		buf = append(buf, PropReasonString)
		if buf, ok = AppendMQTTString(buf, p.ReasonString); !ok {
			return dst, false
		}
	}
	if p.HasReceiveMaximum {
		buf = append(buf, PropReceiveMaximum)
		buf = appendU16BE(buf, p.ReceiveMaximum)
	}
	if p.HasTopicAliasMax {
		buf = append(buf, PropTopicAliasMaximum)
		buf = appendU16BE(buf, p.TopicAliasMax)
	}
	if p.HasTopicAlias {
		buf = append(buf, PropTopicAlias)
		buf = appendU16BE(buf, p.TopicAlias)
	}
	if p.HasMaximumQoS {
		buf = append(buf, PropMaximumQoS, p.MaximumQoS)
	}
	if p.HasRetainAvailable {
		buf = append(buf, PropRetainAvailable, p.RetainAvailable)
	}
	for i := 0; i < p.UserPropCount; i++ {
		buf = append(buf, PropUserProperty)
		if buf, ok = AppendMQTTString(buf, p.UserProps[i].Key); !ok {
			return dst, false
		}
		if buf, ok = AppendMQTTString(buf, p.UserProps[i].Val); !ok {
			return dst, false
		}
	}
	if p.HasMaxPacketSize {
		buf = append(buf, PropMaximumPacketSize)
		buf = appendU32BE(buf, p.MaxPacketSize)
	}
	if p.HasWildcardSubAvail {
		buf = append(buf, PropWildcardSubAvailable, p.WildcardSubAvail)
	}
	if p.HasSubIDAvail {
		buf = append(buf, PropSubIDAvailable, p.SubIDAvail)
	}
	if p.HasSharedSubAvail {
		buf = append(buf, PropSharedSubAvailable, p.SharedSubAvail)
	}

	*scratch = buf
	if dst, ok = EncodeVarInt(dst, uint32(len(buf))); !ok {
		return dst, false
	}
	dst = append(dst, buf...)
	return dst, true
}

func DecodeProperties(src []byte, p *Properties) (int, bool) {
	*p = Properties{}
	propLen, hdrBytes, ok := DecodeVarInt(src)
	if !ok || hdrBytes+int(propLen) > len(src) {
		return 0, false
	}
	end := hdrBytes + int(propLen)
	off := hdrBytes

	for off < end {
		id := src[off]
		off++
		switch id {
		case PropPayloadFormatIndicator:
			if p.HasPayloadFormat || off >= end {
				return 0, false
			}
			p.HasPayloadFormat = true
			p.PayloadFormat = src[off]
			off++
		case PropMessageExpiryInterval:
			if p.HasMessageExpiry || off+4 > end {
				return 0, false
			}
			p.HasMessageExpiry = true
			p.MessageExpiry = binary.BigEndian.Uint32(src[off : off+4])
			off += 4
		case PropContentType:
			if p.HasContentType {
				return 0, false
			}
			s, n, sok := ReadMQTTString(src[off:end])
			if !sok {
				return 0, false
			}
			p.HasContentType = true
			p.ContentType = s
			off += n
		case PropResponseTopic:
			if p.HasResponseTopic {
				return 0, false
			}
			s, n, sok := ReadMQTTString(src[off:end])
			if !sok {
				return 0, false
			}
			p.HasResponseTopic = true
			p.ResponseTopic = s
			off += n
		case PropCorrelationData:
			if p.HasCorrelationData {
				return 0, false
			}
			b, n, bok := ReadMQTTBinary(src[off:end])
			if !bok {
				return 0, false
			}
			p.HasCorrelationData = true
			p.CorrelationData = b
			off += n
		case PropSubscriptionIdentifier:
			v, n, vok := DecodeVarInt(src[off:end])
			if !vok || v == 0 {
				return 0, false
			}
			if p.SubIDCount < len(p.SubIDs) {
				p.SubIDs[p.SubIDCount] = v
				p.SubIDCount++
			}
			off += n
		case PropSessionExpiryInterval:
			if p.HasSessionExpiry || off+4 > end {
				return 0, false
			}
			p.HasSessionExpiry = true
			p.SessionExpiry = binary.BigEndian.Uint32(src[off : off+4])
			off += 4
		case PropAssignedClientID:
			if p.HasAssignedClientID {
				return 0, false
			}
			s, n, sok := ReadMQTTString(src[off:end])
			if !sok {
				return 0, false
			}
			p.HasAssignedClientID = true
			p.AssignedClientID = s
			off += n
		case PropServerKeepAlive:
			if p.HasServerKeepAlive || off+2 > end {
				return 0, false
			}
			p.HasServerKeepAlive = true
			p.ServerKeepAlive = binary.BigEndian.Uint16(src[off : off+2])
			off += 2
		case PropAuthMethod:
			if p.HasAuthMethod {
				return 0, false
			}
			s, n, sok := ReadMQTTString(src[off:end])
			if !sok {
				return 0, false
			}
			p.HasAuthMethod = true
			p.AuthMethod = s
			off += n
		case PropAuthData:
			if p.HasAuthData {
				return 0, false
			}
			b, n, bok := ReadMQTTBinary(src[off:end])
			if !bok {
				return 0, false
			}
			p.HasAuthData = true
			p.AuthData = b
			off += n
		case PropRequestProblemInfo:
			if p.HasRequestProblem || off >= end {
				return 0, false
			}
			p.HasRequestProblem = true
			p.RequestProblem = src[off]
			off++
		case PropWillDelayInterval:
			if p.HasWillDelay || off+4 > end {
				return 0, false
			}
			p.HasWillDelay = true
			p.WillDelay = binary.BigEndian.Uint32(src[off : off+4])
			off += 4
		case PropRequestResponseInfo:
			if p.HasRequestResponse || off >= end {
				return 0, false
			}
			p.HasRequestResponse = true
			p.RequestResponse = src[off]
			off++
		case PropResponseInfo:
			if p.HasResponseInfo {
				return 0, false
			}
			s, n, sok := ReadMQTTString(src[off:end])
			if !sok {
				return 0, false
			}
			p.HasResponseInfo = true
			p.ResponseInfo = s
			off += n
		case PropServerReference:
			if p.HasServerReference {
				return 0, false
			}
			s, n, sok := ReadMQTTString(src[off:end])
			if !sok {
				return 0, false
			}
			p.HasServerReference = true
			p.ServerReference = s
			off += n
		case PropReasonString:
			if p.HasReasonString {
				return 0, false
			}
			s, n, sok := ReadMQTTString(src[off:end])
			if !sok {
				return 0, false
			}
			p.HasReasonString = true
			p.ReasonString = s
			off += n
		case PropReceiveMaximum:
			if p.HasReceiveMaximum || off+2 > end {
				return 0, false
			}
			v := binary.BigEndian.Uint16(src[off : off+2])
			if v == 0 {
				return 0, false
			}
			p.HasReceiveMaximum = true
			p.ReceiveMaximum = v
			off += 2
		case PropTopicAliasMaximum:
			if p.HasTopicAliasMax || off+2 > end {
				return 0, false
			}
			p.HasTopicAliasMax = true
			p.TopicAliasMax = binary.BigEndian.Uint16(src[off : off+2])
			off += 2
		case PropTopicAlias:
			if p.HasTopicAlias || off+2 > end {
				return 0, false
			}
			v := binary.BigEndian.Uint16(src[off : off+2])
			if v == 0 {
				return 0, false
			}
			p.HasTopicAlias = true
			p.TopicAlias = v
			off += 2
		case PropMaximumQoS:
			if p.HasMaximumQoS || off >= end || src[off] > 1 {
				return 0, false
			}
			p.HasMaximumQoS = true
			p.MaximumQoS = src[off]
			off++
		case PropRetainAvailable:
			if p.HasRetainAvailable || off >= end {
				return 0, false
			}
			p.HasRetainAvailable = true
			p.RetainAvailable = src[off]
			off++
		case PropUserProperty:
			k, n1, kOk := ReadMQTTString(src[off:end])
			if !kOk {
				return 0, false
			}
			off += n1
			v, n2, vOk := ReadMQTTString(src[off:end])
			if !vOk {
				return 0, false
			}
			off += n2
			if p.UserPropCount < len(p.UserProps) {
				p.UserProps[p.UserPropCount] = UserProp{Key: k, Val: v}
				p.UserPropCount++
			}
		case PropMaximumPacketSize:
			if p.HasMaxPacketSize || off+4 > end {
				return 0, false
			}
			v := binary.BigEndian.Uint32(src[off : off+4])
			if v == 0 {
				return 0, false
			}
			p.HasMaxPacketSize = true
			p.MaxPacketSize = v
			off += 4
		case PropWildcardSubAvailable:
			if p.HasWildcardSubAvail || off >= end {
				return 0, false
			}
			p.HasWildcardSubAvail = true
			p.WildcardSubAvail = src[off]
			off++
		case PropSubIDAvailable:
			if p.HasSubIDAvail || off >= end {
				return 0, false
			}
			p.HasSubIDAvail = true
			p.SubIDAvail = src[off]
			off++
		case PropSharedSubAvailable:
			if p.HasSharedSubAvail || off >= end {
				return 0, false
			}
			p.HasSharedSubAvail = true
			p.SharedSubAvail = src[off]
			off++
		default:
			return 0, false
		}
	}
	return end, true
}
