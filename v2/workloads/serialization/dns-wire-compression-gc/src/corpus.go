package main

func copyNamePair(dst *[MaxNameLen]byte, prefix, suffix string) int {
	n := 0
	for i := 0; i < len(prefix) && n < MaxNameLen; i++ {
		dst[n] = prefix[i]
		n++
	}
	if len(prefix) > 0 && n < MaxNameLen {
		dst[n] = '.'
		n++
	}
	for i := 0; i < len(suffix) && n < MaxNameLen; i++ {
		dst[n] = suffix[i]
		n++
	}
	return n
}

func buildZoneResponse(pkt *DnsPacket, round int, rng *uint64) {
	zones := [4]string{"svc.cluster.local", "api.example.org", "edge.cdn.net", "db.internal.arpa"}
	hosts := [6]string{"auth", "ingest", "metrics", "shard-01", "shard-02", "gateway"}

	z := zones[round&3]
	pkt.Reset()
	pkt.Header = DnsHeader{
		ID:      uint16(0x1000 + round*19),
		Flags:   0x8180, // Standard query response, recursion desired & available
		QdCount: 2,
		AnCount: 6,
		NsCount: 3,
		ArCount: 5,
	}

	// Questions sharing suffix with answers & authority records
	q0 := &pkt.Questions[0]
	q0.NameN = copyNamePair(&q0.Name, hosts[round%6], z)
	q0.QType = TypeSRV
	q0.QClass = ClassIN

	q1 := &pkt.Questions[1]
	q1.NameN = copyNamePair(&q1.Name, "mail", z)
	q1.QType = TypeMX
	q1.QClass = ClassIN

	// Answers: SRV, MX, CNAME, A, AAAA, TXT
	a0 := &pkt.Answers[0]
	a0.NameN = copyNamePair(&a0.Name, hosts[round%6], z)
	a0.Type = TypeSRV
	a0.Class = ClassIN
	a0.TTL = 60
	a0.Pref = 10
	a0.Weight = 50
	a0.Port = uint16(8443 + (round & 7))
	a0.TargetN = copyNamePair(&a0.Target, "node-a", z)

	a1 := &pkt.Answers[1]
	a1.NameN = copyNamePair(&a1.Name, "mail", z)
	a1.Type = TypeMX
	a1.Class = ClassIN
	a1.TTL = 300
	a1.Pref = 10
	a1.TargetN = copyNamePair(&a1.Target, "mx1", z)

	a2 := &pkt.Answers[2]
	a2.NameN = copyNamePair(&a2.Name, "edge", z)
	a2.Type = TypeCNAME
	a2.Class = ClassIN
	a2.TTL = 120
	a2.TargetN = copyNamePair(&a2.Target, "node-a", z)

	a3 := &pkt.Answers[3]
	a3.NameN = copyNamePair(&a3.Name, "node-a", z)
	a3.Type = TypeA
	a3.Class = ClassIN
	a3.TTL = 120
	v4 := splitmix64(rng)
	a3.IPv4 = [4]byte{10, byte((v4 >> 16) & 0xFF), byte((v4 >> 8) & 0xFF), byte((v4 & 0xFE) | 1)}

	a4 := &pkt.Answers[4]
	a4.NameN = copyNamePair(&a4.Name, "node-a", z)
	a4.Type = TypeAAAA
	a4.Class = ClassIN
	a4.TTL = 120
	v6a := splitmix64(rng)
	v6b := splitmix64(rng)
	for k := 0; k < 8; k++ {
		a4.IPv6[k] = byte(v6a >> uint(k*8))
		a4.IPv6[8+k] = byte(v6b >> uint(k*8))
	}
	a4.IPv6[0] = 0xFD
	a4.IPv6[1] = 0x00

	a5 := &pkt.Answers[5]
	a5.NameN = copyNamePair(&a5.Name, hosts[round%6], z)
	a5.Type = TypeTXT
	a5.Class = ClassIN
	a5.TTL = 60
	txtPre := "v=spf1 include:"
	txtSuf := " ~all"
	posTxt := 1
	for k := 0; k < len(txtPre); k++ {
		a5.TxtData[posTxt] = txtPre[k]
		posTxt++
	}
	for k := 0; k < len(z); k++ {
		a5.TxtData[posTxt] = z[k]
		posTxt++
	}
	for k := 0; k < len(txtSuf); k++ {
		a5.TxtData[posTxt] = txtSuf[k]
		posTxt++
	}
	a5.TxtData[0] = byte(posTxt - 1)
	a5.TxtN = posTxt

	// Authority: 2 NS + 1 SOA
	for i := 0; i < 2; i++ {
		ns := &pkt.Auth[i]
		ns.NameN = copyNameFromStr(&ns.Name, z)
		ns.Type = TypeNS
		ns.Class = ClassIN
		ns.TTL = 3600
		if i == 0 {
			ns.TargetN = copyNamePair(&ns.Target, "ns1", z)
		} else {
			ns.TargetN = copyNamePair(&ns.Target, "ns2", z)
		}
	}
	soa := &pkt.Auth[2]
	soa.NameN = copyNameFromStr(&soa.Name, z)
	soa.Type = TypeSOA
	soa.Class = ClassIN
	soa.TTL = 3600
	soa.MNameN = copyNamePair(&soa.MName, "ns1", z)
	soa.RNameN = copyNamePair(&soa.RName, "hostmaster", z)
	soa.Serial = uint32(2026121800 + round)
	soa.Refresh = 7200
	soa.Retry = 900
	soa.Expire = 1209600
	soa.MinTTL = 300

	// Additional: glue A/AAAA for ns1/ns2/mx1 + PTR + EDNS0 OPT
	gluePrefixes := [3]string{"ns1", "ns2", "mx1"}
	for i := 0; i < 3; i++ {
		g := &pkt.Addl[i]
		g.NameN = copyNamePair(&g.Name, gluePrefixes[i], z)
		g.Type = TypeA
		g.Class = ClassIN
		g.TTL = 3600
		g.IPv4 = [4]byte{192, 0, 2, byte(10 + i + (round & 31))}
	}

	ptr := &pkt.Addl[3]
	ptr.NameN = copyNameFromStr(&ptr.Name, "1.2.0.192.in-addr.arpa")
	ptr.Type = TypePTR
	ptr.Class = ClassIN
	ptr.TTL = 600
	ptr.TargetN = copyNamePair(&ptr.Target, "mx1", z)

	opt := &pkt.Addl[4]
	opt.NameN = 0 // root "."
	opt.Type = TypeOPT
	opt.Class = 4096 // UDP payload size
	opt.TTL = 0
	opt.TxtN = 4
	opt.TxtData[0] = 0x00
	opt.TxtData[1] = 0x0A // EDNS Cookie option
	opt.TxtData[2] = 0x00
	opt.TxtData[3] = 0x00
}
