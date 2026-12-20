package main

import "unsafe"

const (
	MaxClients  = 32
	MaxAliases  = 16
	MaxInflight = 32
	MaxRetained = 64
	MaxArena    = 65536
)

const (
	QoSStateIdle byte = 0
	QoSStatePubAck byte = 1
	QoSStatePubRec byte = 2
	QoSStatePubComp byte = 3
)

type OutboundMsg struct {
	PacketID uint16
	QoS      byte
	State    byte
	Topic    string
	Payload  []byte
}

type ClientSession struct {
	Active       bool
	Connected    bool
	ClientID     string
	SessionExp   uint32
	NextPacketID uint16
	Aliases      [MaxAliases]string
	HasWill      bool
	WillTopic    string
	WillPayload  []byte
	WillQoS      byte
	WillRetain   bool
	InQoS2       [MaxInflight]uint16
	Out          [MaxInflight]OutboundMsg
	DeliveredCnt uint32
	AckedCnt     uint32
}

type RetainedMsg struct {
	Active  bool
	Topic   string
	Payload []byte
	QoS     byte
}

type Broker struct {
	Trie           TopicTrie
	Clients        [MaxClients]ClientSession
	Retained       [MaxRetained]RetainedMsg
	Scratch        CodecScratch
	ScratchBodyArr [2048]byte
	ScratchPropArr [1024]byte
	WireArr        [4096]byte
	MatchArr       [128]RouteMatch
	Arena          [MaxArena]byte
	ArenaOff       int
	InPkt          Packet
	AckPkt         Packet
	OutPkt         Packet
	WireOut        []byte
	Matches        []RouteMatch
	Digest         uint64
	PacketsIn      uint32
	PacketsOut     uint32
	QoS2Done       uint32
	RetainedHit    uint32
}

func (b *Broker) internBytes(src []byte) []byte {
	if len(src) == 0 {
		return nil
	}
	if b.ArenaOff+len(src) > MaxArena {
		return src
	}
	off := b.ArenaOff
	copy(b.Arena[off:off+len(src)], src)
	b.ArenaOff += len(src)
	return b.Arena[off : off+len(src)]
}

func (b *Broker) internString(s string) string {
	if len(s) == 0 {
		return ""
	}
	if b.ArenaOff+len(s) > MaxArena {
		return s
	}
	off := b.ArenaOff
	copy(b.Arena[off:off+len(s)], s)
	b.ArenaOff += len(s)
	return unsafe.String(&b.Arena[off], len(s))
}

func fnv64Bytes(h uint64, b []byte) uint64 {
	for i := 0; i < len(b); i++ {
		h ^= uint64(b[i])
		h *= 1099511628211
	}
	return h
}

func (c *ClientSession) Reset(active bool, clientID string) {
	c.Active = active
	c.Connected = false
	c.ClientID = clientID
	c.SessionExp = 0
	c.NextPacketID = 1
	for i := 0; i < MaxAliases; i++ {
		c.Aliases[i] = ""
	}
	c.HasWill = false
	c.WillTopic = ""
	c.WillPayload = nil
	c.WillQoS = 0
	c.WillRetain = false
	for i := 0; i < MaxInflight; i++ {
		c.InQoS2[i] = 0
		c.Out[i].PacketID = 0
		c.Out[i].QoS = 0
		c.Out[i].State = QoSStateIdle
		c.Out[i].Topic = ""
		c.Out[i].Payload = nil
	}
	c.DeliveredCnt = 0
	c.AckedCnt = 0
}

func (b *Broker) Reset() {
	b.Trie.Reset()
	for i := 0; i < MaxClients; i++ {
		b.Clients[i].Reset(false, "")
	}
	for i := 0; i < MaxRetained; i++ {
		b.Retained[i].Active = false
		b.Retained[i].Topic = ""
		b.Retained[i].Payload = nil
		b.Retained[i].QoS = 0
	}
	b.ArenaOff = 0
	b.Scratch.Body = b.ScratchBodyArr[:0]
	b.Scratch.Props = b.ScratchPropArr[:0]
	b.WireOut = b.WireArr[:0]
	b.Matches = b.MatchArr[:0]
	b.Digest = 14695981039346656037
	b.PacketsIn = 0
	b.PacketsOut = 0
	b.QoS2Done = 0
	b.RetainedHit = 0
}

func (b *Broker) emitPacket(pkt *Packet) {
	b.WireOut = b.WireOut[:0]
	var ok bool
	b.WireOut, ok = EncodePacket(b.WireOut, pkt, &b.Scratch)
	if ok {
		b.PacketsOut++
		b.Digest = fnv64Bytes(b.Digest, b.WireOut)
	}
}

func (b *Broker) findOrAllocClient(clientID string, cleanStart bool) (int, bool) {
	freeIdx := -1
	for i := 0; i < MaxClients; i++ {
		if b.Clients[i].Active && b.Clients[i].ClientID == clientID {
			sp := !cleanStart
			if cleanStart {
				b.Clients[i].Reset(true, b.internString(clientID))
			}
			return i, sp
		}
		if !b.Clients[i].Active && freeIdx < 0 {
			freeIdx = i
		}
	}
	if freeIdx < 0 {
		return -1, false
	}
	b.Clients[freeIdx].Reset(true, b.internString(clientID))
	return freeIdx, false
}

func (b *Broker) storeRetained(topic string, payload []byte, qos byte) {
	freeIdx := -1
	for i := 0; i < MaxRetained; i++ {
		if b.Retained[i].Active && b.Retained[i].Topic == topic {
			if len(payload) == 0 {
				b.Retained[i].Active = false
			} else {
				b.Retained[i].Payload = b.internBytes(payload)
				b.Retained[i].QoS = qos
			}
			return
		}
		if !b.Retained[i].Active && freeIdx < 0 {
			freeIdx = i
		}
	}
	if len(payload) > 0 && freeIdx >= 0 {
		b.Retained[freeIdx] = RetainedMsg{
			Active:  true,
			Topic:   b.internString(topic),
			Payload: b.internBytes(payload),
			QoS:     qos,
		}
	}
}

func (b *Broker) ProcessWire(clientHint int, raw []byte) (int, bool) {
	pkt := &b.InPkt
	n, ok := DecodePacket(raw, pkt)
	if !ok || n != len(raw) {
		return clientHint, false
	}
	b.PacketsIn++

	switch pkt.Type {
	case PktConnect:
		cleanStart := (pkt.ConnectFlags & 0x02) != 0
		idx, sp := b.findOrAllocClient(pkt.ClientID, cleanStart)
		if idx < 0 {
			return -1, false
		}
		c := &b.Clients[idx]
		c.Connected = true
		if pkt.Props.HasSessionExpiry {
			c.SessionExp = pkt.Props.SessionExpiry
		}
		if (pkt.ConnectFlags & 0x04) != 0 {
			c.HasWill = true
			c.WillTopic = b.internString(pkt.WillTopic)
			c.WillPayload = b.internBytes(pkt.WillPayload)
			c.WillQoS = (pkt.ConnectFlags >> 3) & 0x03
			c.WillRetain = (pkt.ConnectFlags & 0x20) != 0
		} else {
			c.HasWill = false
		}
		ack := &b.AckPkt
		*ack = Packet{}
		ack.Type = PktConnAck
		ack.SessionPresent = sp
		ack.ReasonCode = 0
		ack.Props.HasTopicAliasMax = true
		ack.Props.TopicAliasMax = MaxAliases
		ack.Props.HasReceiveMaximum = true
		ack.Props.ReceiveMaximum = MaxInflight
		ack.Props.HasWildcardSubAvail = true
		ack.Props.WildcardSubAvail = 1
		ack.Props.HasSharedSubAvail = true
		ack.Props.SharedSubAvail = 1
		b.emitPacket(ack)
		return idx, true

	case PktPublish:
		if clientHint < 0 || clientHint >= MaxClients || !b.Clients[clientHint].Connected {
			return clientHint, false
		}
		c := &b.Clients[clientHint]
		topic := pkt.TopicName
		if pkt.Props.HasTopicAlias {
			alias := int(pkt.Props.TopicAlias)
			if alias <= 0 || alias > MaxAliases {
				return clientHint, false
			}
			if topic != "" {
				c.Aliases[alias-1] = b.internString(topic)
			} else {
				topic = c.Aliases[alias-1]
				if topic == "" {
					return clientHint, false
				}
			}
		}
		if !ValidPublishTopic(topic) {
			return clientHint, false
		}

		// Inbound QoS handling
		duplicateQoS2 := false
		if pkt.QoS == 1 {
			ack := &b.AckPkt
			*ack = Packet{}
			ack.Type = PktPubAck
			ack.PacketID = pkt.PacketID
			ack.ReasonCode = 0
			b.emitPacket(ack)
		} else if pkt.QoS == 2 {
			// Record PacketID for QoS 2 exactly-once deduplication
			already := false
			free := -1
			for i := 0; i < MaxInflight; i++ {
				if c.InQoS2[i] == pkt.PacketID {
					already = true
					break
				}
				if c.InQoS2[i] == 0 && free < 0 {
					free = i
				}
			}
			if !already && free >= 0 {
				c.InQoS2[free] = pkt.PacketID
			} else if already {
				duplicateQoS2 = true
			}
			rec := &b.AckPkt
			*rec = Packet{}
			rec.Type = PktPubRec
			rec.PacketID = pkt.PacketID
			rec.ReasonCode = 0
			b.emitPacket(rec)
		}

		if !duplicateQoS2 {
			if pkt.Retain {
				b.storeRetained(topic, pkt.Payload, pkt.QoS)
			}
			b.routePublish(uint16(clientHint), topic, pkt.Payload, pkt.QoS, false, &pkt.Props)
		}
		return clientHint, true

	case PktPubRel:
		if clientHint < 0 || clientHint >= MaxClients {
			return clientHint, false
		}
		c := &b.Clients[clientHint]
		for i := 0; i < MaxInflight; i++ {
			if c.InQoS2[i] == pkt.PacketID {
				c.InQoS2[i] = 0
				break
			}
		}
		comp := &b.AckPkt
		*comp = Packet{}
		comp.Type = PktPubComp
		comp.PacketID = pkt.PacketID
		b.emitPacket(comp)
		b.QoS2Done++
		return clientHint, true

	case PktPubAck:
		if clientHint < 0 || clientHint >= MaxClients {
			return clientHint, false
		}
		c := &b.Clients[clientHint]
		for i := 0; i < MaxInflight; i++ {
			if c.Out[i].State == QoSStatePubAck && c.Out[i].PacketID == pkt.PacketID {
				c.Out[i].State = QoSStateIdle
				c.AckedCnt++
				break
			}
		}
		return clientHint, true

	case PktPubRec:
		if clientHint < 0 || clientHint >= MaxClients {
			return clientHint, false
		}
		c := &b.Clients[clientHint]
		for i := 0; i < MaxInflight; i++ {
			if c.Out[i].State == QoSStatePubRec && c.Out[i].PacketID == pkt.PacketID {
				c.Out[i].State = QoSStatePubComp
				rel := &b.AckPkt
				*rel = Packet{}
				rel.Type = PktPubRel
				rel.PacketID = pkt.PacketID
				b.emitPacket(rel)
				break
			}
		}
		return clientHint, true

	case PktPubComp:
		if clientHint < 0 || clientHint >= MaxClients {
			return clientHint, false
		}
		c := &b.Clients[clientHint]
		for i := 0; i < MaxInflight; i++ {
			if c.Out[i].State == QoSStatePubComp && c.Out[i].PacketID == pkt.PacketID {
				c.Out[i].State = QoSStateIdle
				c.AckedCnt++
				b.QoS2Done++
				break
			}
		}
		return clientHint, true

	case PktSubscribe:
		if clientHint < 0 || clientHint >= MaxClients {
			return clientHint, false
		}
		var subID uint32
		if pkt.Props.SubIDCount > 0 {
			subID = pkt.Props.SubIDs[0]
		}
		sack := &b.AckPkt
		*sack = Packet{}
		sack.Type = PktSubAck
		sack.PacketID = pkt.PacketID
		sack.ReasonCount = pkt.SubCount
		for i := 0; i < pkt.SubCount; i++ {
			sf := pkt.SubFilters[i]
			okSub := b.Trie.Subscribe(b.internString(sf.Filter), SubBinding{
				ClientIdx:   uint16(clientHint),
				MaxQoS:      sf.MaxQoS,
				NoLocal:     sf.NoLocal,
				RetainAsPub: sf.RetainAsPub,
				SubID:       subID,
			})
			if !okSub {
				sack.ReasonCodes[i] = 0x8F // Topic Filter invalid
				continue
			}
			sack.ReasonCodes[i] = sf.MaxQoS
			if sf.RetainHandler < 2 {
				// Deliver matching retained messages
				for r := 0; r < MaxRetained; r++ {
					if !b.Retained[r].Active {
						continue
					}
					b.Matches = b.Trie.Match(b.Retained[r].Topic, b.Matches)
					for m := 0; m < len(b.Matches); m++ {
						if b.Matches[m].ClientIdx == uint16(clientHint) {
							effQoS := b.Retained[r].QoS
							if sf.MaxQoS < effQoS {
								effQoS = sf.MaxQoS
							}
							b.deliverToClient(clientHint, b.Retained[r].Topic, b.Retained[r].Payload, effQoS, true, subID, nil)
							b.RetainedHit++
							break
						}
					}
				}
			}
		}
		b.emitPacket(sack)
		return clientHint, true

	case PktUnsubscribe:
		if clientHint < 0 || clientHint >= MaxClients {
			return clientHint, false
		}
		uack := &b.AckPkt
		*uack = Packet{}
		uack.Type = PktUnsubAck
		uack.PacketID = pkt.PacketID
		uack.ReasonCount = pkt.UnsubCount
		for i := 0; i < pkt.UnsubCount; i++ {
			if b.Trie.Unsubscribe(pkt.UnsubFilters[i], uint16(clientHint)) {
				uack.ReasonCodes[i] = 0x00
			} else {
				uack.ReasonCodes[i] = 0x11 // No subscription existed
			}
		}
		b.emitPacket(uack)
		return clientHint, true

	case PktPingReq:
		resp := &b.AckPkt
		*resp = Packet{}
		resp.Type = PktPingResp
		b.emitPacket(resp)
		return clientHint, true

	case PktDisconnect:
		if clientHint >= 0 && clientHint < MaxClients {
			c := &b.Clients[clientHint]
			c.Connected = false
			// ReasonCode 0x04 = Disconnect with Will Message
			if pkt.ReasonCode == 0x04 && c.HasWill {
				if c.WillRetain {
					b.storeRetained(c.WillTopic, c.WillPayload, c.WillQoS)
				}
				b.routePublish(uint16(clientHint), c.WillTopic, c.WillPayload, c.WillQoS, c.WillRetain, nil)
			}
		}
		return clientHint, true
	}
	return clientHint, false
}

func (b *Broker) routePublish(sender uint16, topic string, payload []byte, pubQoS byte, retain bool, srcProps *Properties) {
	b.Matches = b.Trie.Match(topic, b.Matches)
	for i := 0; i < len(b.Matches); i++ {
		m := b.Matches[i]
		if m.NoLocal && m.ClientIdx == sender {
			continue
		}
		effQoS := pubQoS
		if m.MaxQoS < effQoS {
			effQoS = m.MaxQoS
		}
		outRetain := false
		if m.RetainAsPub && retain {
			outRetain = true
		}
		b.deliverToClient(int(m.ClientIdx), topic, payload, effQoS, outRetain, m.SubID, srcProps)
	}
}

func (b *Broker) deliverToClient(clientIdx int, topic string, payload []byte, qos byte, retain bool, subID uint32, srcProps *Properties) {
	if clientIdx < 0 || clientIdx >= MaxClients || !b.Clients[clientIdx].Active {
		return
	}
	c := &b.Clients[clientIdx]
	out := &b.OutPkt
	*out = Packet{}
	out.Type = PktPublish
	out.TopicName = topic
	out.Payload = payload
	out.QoS = qos
	out.Retain = retain
	if srcProps != nil {
		if srcProps.HasPayloadFormat {
			out.Props.HasPayloadFormat = true
			out.Props.PayloadFormat = srcProps.PayloadFormat
		}
		if srcProps.HasContentType {
			out.Props.HasContentType = true
			out.Props.ContentType = srcProps.ContentType
		}
		if srcProps.HasResponseTopic {
			out.Props.HasResponseTopic = true
			out.Props.ResponseTopic = srcProps.ResponseTopic
		}
	}
	if subID > 0 {
		out.Props.SubIDs[0] = subID
		out.Props.SubIDCount = 1
	}
	if qos > 0 {
		pid := c.NextPacketID
		c.NextPacketID++
		if c.NextPacketID == 0 {
			c.NextPacketID = 1
		}
		out.PacketID = pid
		for slot := 0; slot < MaxInflight; slot++ {
			if c.Out[slot].State == QoSStateIdle {
				st := QoSStatePubAck
				if qos == 2 {
					st = QoSStatePubRec
				}
				c.Out[slot] = OutboundMsg{
					PacketID: pid,
					QoS:      qos,
					State:    st,
					Topic:    topic,
					Payload:  payload,
				}
				break
			}
		}
	}
	c.DeliveredCnt++
	b.emitPacket(out)
}
