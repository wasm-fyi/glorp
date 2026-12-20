package main

var (
	gBroker         Broker
	gScratch        CodecScratch
	gScratchBodyArr [2048]byte
	gScratchPropArr [1024]byte
	gWireArr        [4096]byte
	gMatchArr       [128]RouteMatch
	gWireBuf        []byte
	gMatches        []RouteMatch
	gTxPkt          Packet
	gRxPkt          Packet
	gStepPkt        Packet
	gKatTmp         [8]byte
	gBad1           = [2]byte{0x80, 0x00}
	gBad2           = [4]byte{0xFF, 0xFF, 0xFF, 0x80}
	gKatPayload     = [15]byte{'{', '"', 'w', 'a', 't', 't', 's', '"', ':', '4', '1', '2', '.', '5', '}'}
	gKatCorr        = [4]byte{0xDE, 0xAD, 0xBE, 0xEF}
	gWillPayload    = [7]byte{'o', 'f', 'f', 'l', 'i', 'n', 'e'}
	gP0             = [23]byte{'{', '"', 'c', 'p', 'u', '"', ':', '4', '2', '.', '1', ',', '"', 'm', 'e', 'm', '"', ':', '6', '8', '.', '4', '}'}
	gP1             = [23]byte{'{', '"', 't', 'e', 'm', 'p', '"', ':', '2', '9', '.', '8', ',', '"', 'f', 'a', 'n', '"', ':', '3', '2', '0', '}'}
	gP2             = [31]byte{'{', '"', 'a', 'l', 'e', 'r', 't', '"', ':', '"', 'h', 'i', 'g', 'h', '-', 'l', 'a', 't', 'e', 'n', 'c', 'y', '"', ',', '"', 'm', 's', '"', ':', '8', '}'}
	gP3             = [32]byte{'{', '"', 'o', 'p', '"', ':', '"', 's', 'y', 'n', 'c', '"', ',', '"', 'e', 'p', 'o', 'c', 'h', '"', ':', '1', '7', '3', '4', '5', '6', '0', '0', '0', '0', '}'}
	gTail           [32]byte
)

func initScratch() {
	gScratch.Body = gScratchBodyArr[:0]
	gScratch.Props = gScratchPropArr[:0]
	gWireBuf = gWireArr[:0]
	gMatches = gMatchArr[:0]
}

func xorshift64(s *uint64) uint64 {
	x := *s
	x ^= x << 13
	x ^= x >> 7
	x ^= x << 17
	*s = x
	return x
}

func verifyKAT() uint64 {
	// 1. MQTT 5.0 VarInt boundary vectors (§1.5.5)
	cases := [8]struct {
		val uint32
		len int
	}{
		{0, 1},
		{127, 1},
		{128, 2},
		{16383, 2},
		{16384, 3},
		{2097151, 3},
		{2097152, 4},
		{268435455, 4},
	}
	for i := 0; i < len(cases); i++ {
		buf := gKatTmp[:0]
		var ok bool
		buf, ok = EncodeVarInt(buf, cases[i].val)
		if !ok || len(buf) != cases[i].len {
			return 0xDEAD0001
		}
		v, n, dok := DecodeVarInt(buf)
		if !dok || v != cases[i].val || n != cases[i].len {
			return 0xDEAD0002
		}
	}
	// Reject overlong varint (0x80 0x00) and >268435455 (0xFF 0xFF 0xFF 0x80)
	if _, _, ok := DecodeVarInt(gBad1[:]); ok {
		return 0xDEAD0003
	}
	if _, _, ok := DecodeVarInt(gBad2[:]); ok {
		return 0xDEAD0004
	}
	if _, ok := EncodeVarInt(gKatTmp[:0], MaxVarInt+1); ok {
		return 0xDEAD0005
	}

	// 2. Topic Trie wildcard & $SYS isolation KATs (§4.7.2)
	gBroker.Reset()
	if !gBroker.Trie.Subscribe("#", SubBinding{ClientIdx: 1, MaxQoS: 1}) {
		return 0xDEAD0006
	}
	if !gBroker.Trie.Subscribe("+/status", SubBinding{ClientIdx: 2, MaxQoS: 1}) {
		return 0xDEAD0007
	}
	if !gBroker.Trie.Subscribe("$SYS/#", SubBinding{ClientIdx: 3, MaxQoS: 0}) {
		return 0xDEAD0008
	}
	if !gBroker.Trie.Subscribe("sensors/+/temp/#", SubBinding{ClientIdx: 4, MaxQoS: 2, SubID: 42}) {
		return 0xDEAD0009
	}
	if !gBroker.Trie.Subscribe("$share/workers/jobs/+", SubBinding{ClientIdx: 5, MaxQoS: 1}) ||
		!gBroker.Trie.Subscribe("$share/workers/jobs/+", SubBinding{ClientIdx: 6, MaxQoS: 1}) {
		return 0xDEAD000A
	}

	// $SYS/broker/uptime must match ONLY Client 3 (NOT Client 1 '#'!)
	gMatches = gBroker.Trie.Match("$SYS/broker/uptime", gMatches)
	if len(gMatches) != 1 || gMatches[0].ClientIdx != 3 {
		return 0xDEAD000B
	}
	// $SYS/status must NOT match '+/status' (Client 2)
	gMatches = gBroker.Trie.Match("$SYS/status", gMatches)
	if len(gMatches) != 1 || gMatches[0].ClientIdx != 3 {
		return 0xDEAD000C
	}
	// sensors/room1/temp matches Client 1 ('#') and Client 4 ('sensors/+/temp/#')
	gMatches = gBroker.Trie.Match("sensors/room1/temp", gMatches)
	if len(gMatches) != 2 {
		return 0xDEAD000D
	}
	// Shared subscription round-robin alternates between Client 5 and Client 6
	gMatches = gBroker.Trie.Match("jobs/encode", gMatches)
	var pick1, pick2 uint16
	for i := 0; i < len(gMatches); i++ {
		if gMatches[i].ClientIdx == 5 || gMatches[i].ClientIdx == 6 {
			pick1 = gMatches[i].ClientIdx
		}
	}
	gMatches = gBroker.Trie.Match("jobs/encode", gMatches)
	for i := 0; i < len(gMatches); i++ {
		if gMatches[i].ClientIdx == 5 || gMatches[i].ClientIdx == 6 {
			pick2 = gMatches[i].ClientIdx
		}
	}
	if pick1 == 0 || pick2 == 0 || pick1 == pick2 {
		return 0xDEAD000E
	}

	// 3. Packet Encode -> Decode round-trip KAT with MQTT 5.0 Properties
	gTxPkt = Packet{}
	gTxPkt.Type = PktPublish
	gTxPkt.QoS = 2
	gTxPkt.Retain = true
	gTxPkt.PacketID = 0x1234
	gTxPkt.TopicName = "telemetry/rack01/power"
	gTxPkt.Payload = gKatPayload[:]
	gTxPkt.Props.HasPayloadFormat = true
	gTxPkt.Props.PayloadFormat = 1
	gTxPkt.Props.HasMessageExpiry = true
	gTxPkt.Props.MessageExpiry = 3600
	gTxPkt.Props.HasContentType = true
	gTxPkt.Props.ContentType = "application/json"
	gTxPkt.Props.HasResponseTopic = true
	gTxPkt.Props.ResponseTopic = "reply/rack01"
	gTxPkt.Props.HasCorrelationData = true
	gTxPkt.Props.CorrelationData = gKatCorr[:]
	gTxPkt.Props.HasTopicAlias = true
	gTxPkt.Props.TopicAlias = 3
	gTxPkt.Props.UserProps[0] = UserProp{Key: "dc", Val: "us-west"}
	gTxPkt.Props.UserPropCount = 1

	gWireBuf = gWireArr[:0]
	var ok bool
	gWireBuf, ok = EncodePacket(gWireBuf, &gTxPkt, &gScratch)
	if !ok {
		return 0xDEAD000F
	}
	n, dok := DecodePacket(gWireBuf, &gRxPkt)
	if !dok || n != len(gWireBuf) || gRxPkt.PacketID != 0x1234 || gRxPkt.QoS != 2 || !gRxPkt.Retain ||
		gRxPkt.TopicName != gTxPkt.TopicName || gRxPkt.Props.ContentType != "application/json" ||
		gRxPkt.Props.TopicAlias != 3 || gRxPkt.Props.UserProps[0].Val != "us-west" {
		return 0xDEAD0010
	}

	return 0
}

func runPacket(clientIdx int, pkt *Packet) (int, bool) {
	gWireBuf = gWireArr[:0]
	var ok bool
	gWireBuf, ok = EncodePacket(gWireBuf, pkt, &gScratch)
	if !ok {
		return clientIdx, false
	}
	return gBroker.ProcessWire(clientIdx, gWireBuf)
}

//go:wasmexport benchmark
func benchmark() uint64 {
	initScratch()
	if errCode := verifyKAT(); errCode != 0 {
		return errCode
	}

	gBroker.Reset()
	rng := uint64(0x9E3779B97F4A7C15)

	// 1. Connect 16 MQTT 5.0 clients (some with Will messages & UserProperties)
	var clientHandles [16]int
	clientNames := [16]string{
		"edge-gw-00", "edge-gw-01", "edge-gw-02", "edge-gw-03",
		"sensor-04", "sensor-05", "sensor-06", "sensor-07",
		"worker-08", "worker-09", "worker-10", "worker-11",
		"monitor-12", "monitor-13", "audit-14", "admin-15",
	}
	willTopics := [4]string{
		"status/edge-gw-00", "status/edge-gw-01", "status/edge-gw-02", "status/edge-gw-03",
	}

	for i := 0; i < 16; i++ {
		gStepPkt = Packet{}
		gStepPkt.Type = PktConnect
		gStepPkt.ConnectFlags = 0x02 // CleanStart
		gStepPkt.KeepAlive = 60
		gStepPkt.ClientID = clientNames[i]
		gStepPkt.Props.HasSessionExpiry = true
		gStepPkt.Props.SessionExpiry = 300
		gStepPkt.Props.HasReceiveMaximum = true
		gStepPkt.Props.ReceiveMaximum = 32
		gStepPkt.Props.HasTopicAliasMax = true
		gStepPkt.Props.TopicAliasMax = 16
		gStepPkt.Props.UserProps[0] = UserProp{Key: "role", Val: "iot"}
		gStepPkt.Props.UserPropCount = 1
		if i < 4 {
			gStepPkt.ConnectFlags |= 0x04 | 0x08 | 0x20 // Will flag + QoS 1 + Retain
			gStepPkt.WillTopic = willTopics[i]
			gStepPkt.WillPayload = gWillPayload[:]
		}
		cid, ok := runPacket(-1, &gStepPkt)
		if !ok {
			return 0xDEAD0020
		}
		clientHandles[i] = cid
	}

	// 2. Subscribe clients with wildcards, SubIDs, NoLocal, RetainAsPub, and $share groups
	subs := [10]struct {
		client int
		filter string
		qos    byte
		subID  uint32
		noLoc  bool
	}{
		{8, "$share/ingest/telemetry/+/+/metric", 1, 101, false},
		{9, "$share/ingest/telemetry/+/+/metric", 1, 102, false},
		{10, "$share/ingest/telemetry/+/+/metric", 2, 103, false},
		{11, "telemetry/dc1/#", 2, 201, false},
		{12, "+/+/alert", 1, 301, false},
		{13, "status/+", 1, 302, false},
		{14, "#", 1, 401, true},
		{15, "$SYS/#", 0, 501, false},
		{0, "cmd/edge-gw-00/+", 1, 601, true},
		{1, "cmd/edge-gw-01/+", 2, 602, true},
	}
	for i := 0; i < len(subs); i++ {
		gStepPkt = Packet{}
		gStepPkt.Type = PktSubscribe
		gStepPkt.PacketID = uint16(i + 1)
		gStepPkt.Props.SubIDs[0] = subs[i].subID
		gStepPkt.Props.SubIDCount = 1
		gStepPkt.SubFilters[0] = SubFilter{
			Filter:      subs[i].filter,
			MaxQoS:      subs[i].qos,
			NoLocal:     subs[i].noLoc,
			RetainAsPub: true,
		}
		gStepPkt.SubCount = 1
		if _, ok := runPacket(clientHandles[subs[i].client], &gStepPkt); !ok {
			return 0xDEAD0021
		}
	}

	// 3. Stream 900 MQTT 5.0 PUBLISH, Topic-Alias, QoS 1/2 ACK handshakes, PINGREQ, and Retained updates
	topics := [8]string{
		"telemetry/dc1/rack1/metric",
		"telemetry/dc1/rack2/metric",
		"telemetry/dc2/rack1/metric",
		"telemetry/dc2/rack2/metric",
		"dc1/rack1/alert",
		"cmd/edge-gw-00/reboot",
		"cmd/edge-gw-01/config",
		"$SYS/broker/load",
	}
	payloads := [4][]byte{gP0[:], gP1[:], gP2[:], gP3[:]}

	var pktID uint16 = 1
	for step := 0; step < 900; step++ {
		r := xorshift64(&rng)
		sender := int(r & 7)
		tIdx := int((r >> 4) & 7)
		qos := byte((r >> 8) % 3)
		retain := (step%19 == 0) && tIdx < 4

		gStepPkt = Packet{}
		gStepPkt.Type = PktPublish
		gStepPkt.QoS = qos
		gStepPkt.Retain = retain
		if qos > 0 {
			gStepPkt.PacketID = pktID
			pktID++
			if pktID == 0 {
				pktID = 1
			}
		}

		// Use Topic Alias after initial registration
		alias := uint16(tIdx + 1)
		gStepPkt.Props.HasTopicAlias = true
		gStepPkt.Props.TopicAlias = alias
		if step < 32 || (step&15) == 0 || gBroker.Clients[clientHandles[sender]].Aliases[alias-1] == "" {
			gStepPkt.TopicName = topics[tIdx]
		}
		gStepPkt.Props.HasPayloadFormat = true
		gStepPkt.Props.PayloadFormat = 1
		gStepPkt.Props.HasContentType = true
		gStepPkt.Props.ContentType = "application/json"
		gStepPkt.Props.HasMessageExpiry = true
		gStepPkt.Props.MessageExpiry = 120
		gStepPkt.Payload = payloads[step&3]

		curPktID := gStepPkt.PacketID
		if _, ok := runPacket(clientHandles[sender], &gStepPkt); !ok {
			return 0xDEAD0022
		}

		// Complete QoS 2 4-way handshake (PUBREL -> PUBCOMP)
		if qos == 2 {
			gStepPkt = Packet{}
			gStepPkt.Type = PktPubRel
			gStepPkt.PacketID = curPktID
			if _, ok := runPacket(clientHandles[sender], &gStepPkt); !ok {
				return 0xDEAD0023
			}
		}

		// Acknowledge outbound QoS 1/2 inflight packets on subscribers
		if step%5 == 0 {
			for ci := 8; ci < 16; ci++ {
				c := &gBroker.Clients[clientHandles[ci]]
				for slot := 0; slot < MaxInflight; slot++ {
					if c.Out[slot].State == QoSStatePubAck {
						gStepPkt = Packet{}
						gStepPkt.Type = PktPubAck
						gStepPkt.PacketID = c.Out[slot].PacketID
						runPacket(clientHandles[ci], &gStepPkt)
					} else if c.Out[slot].State == QoSStatePubRec {
						pid := c.Out[slot].PacketID
						gStepPkt = Packet{}
						gStepPkt.Type = PktPubRec
						gStepPkt.PacketID = pid
						runPacket(clientHandles[ci], &gStepPkt)
						gStepPkt = Packet{}
						gStepPkt.Type = PktPubComp
						gStepPkt.PacketID = pid
						runPacket(clientHandles[ci], &gStepPkt)
					}
				}
			}
		}

		if step%64 == 0 {
			gStepPkt = Packet{}
			gStepPkt.Type = PktPingReq
			runPacket(clientHandles[sender], &gStepPkt)
		}
	}

	// 4. Late-join subscriber receives retained messages, then client 0 disconnects with Will (0x04)
	gStepPkt = Packet{}
	gStepPkt.Type = PktSubscribe
	gStepPkt.PacketID = 9001
	gStepPkt.SubFilters[0] = SubFilter{Filter: "telemetry/#", MaxQoS: 1, RetainHandler: 0}
	gStepPkt.SubCount = 1
	runPacket(clientHandles[7], &gStepPkt)

	gStepPkt = Packet{}
	gStepPkt.Type = PktDisconnect
	gStepPkt.ReasonCode = 0x04 // Send Will Message
	runPacket(clientHandles[0], &gStepPkt)

	// 5. Unsubscribe one shared worker and verify continued routing
	gStepPkt = Packet{}
	gStepPkt.Type = PktUnsubscribe
	gStepPkt.PacketID = 9002
	gStepPkt.UnsubFilters[0] = "$share/ingest/telemetry/+/+/metric"
	gStepPkt.UnsubCount = 1
	runPacket(clientHandles[8], &gStepPkt)

	// Fold broker stats into final digest
	gTail[0] = byte(gBroker.PacketsIn)
	gTail[1] = byte(gBroker.PacketsIn >> 8)
	gTail[2] = byte(gBroker.PacketsOut)
	gTail[3] = byte(gBroker.PacketsOut >> 8)
	gTail[4] = byte(gBroker.QoS2Done)
	gTail[5] = byte(gBroker.QoS2Done >> 8)
	gTail[6] = byte(gBroker.RetainedHit)
	gTail[7] = byte(gBroker.RetainedHit >> 8)
	for i := 0; i < 16; i++ {
		gTail[8+i] = byte(gBroker.Clients[i].DeliveredCnt ^ gBroker.Clients[i].AckedCnt)
	}
	return fnv64Bytes(gBroker.Digest, gTail[:])
}

func main() {}
