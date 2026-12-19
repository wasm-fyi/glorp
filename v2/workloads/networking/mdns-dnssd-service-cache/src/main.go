package main

import (
	"encoding/binary"
	"hash/fnv"
	_ "unsafe"
)

//go:linkname tinygoInit _initialize
func tinygoInit()

var (
	gInitialized bool
	gWireBuf     [4096]byte
	gRespBuf     [4096]byte
)

func encodeQueryWithKnownAnswers(serviceType string, known []DnsRR, out []byte) int {
	binary.BigEndian.PutUint16(out[0:2], 0)
	binary.BigEndian.PutUint16(out[2:4], 0)
	binary.BigEndian.PutUint16(out[4:6], 1)
	binary.BigEndian.PutUint16(out[6:8], uint16(len(known)))
	binary.BigEndian.PutUint16(out[8:10], 0)
	binary.BigEndian.PutUint16(out[10:12], 0)

	pos := 12
	ck := make([]string, 0, 16)
	co := make([]int, 0, 16)
	pos, ck, co = encodeDnsName(out, pos, serviceType, ck, co)
	binary.BigEndian.PutUint16(out[pos:pos+2], rrTypePTR)
	binary.BigEndian.PutUint16(out[pos+2:pos+4], rrClassIN)
	pos += 4

	for _, k := range known {
		pos, ck, co = encodeDnsName(out, pos, k.Name, ck, co)
		binary.BigEndian.PutUint16(out[pos:pos+2], k.Type)
		binary.BigEndian.PutUint16(out[pos+2:pos+4], k.Class)
		binary.BigEndian.PutUint32(out[pos+4:pos+8], k.TTL)
		rdLenPos := pos + 8
		pos += 10
		rdStart := pos
		pos, ck, co = encodeDnsName(out, pos, k.Target, ck, co)
		binary.BigEndian.PutUint16(out[rdLenPos:rdLenPos+2], uint16(pos-rdStart))
	}
	return pos
}

func seedServiceCorpus(cache *MdnsCache, nowMs uint64) {
	serviceTypes := []string{
		"_http._tcp.local",
		"_ipp._tcp.local",
		"_hap._tcp.local",
		"_mqtt._tcp.local",
		"_ssh._tcp.local",
		"_airplay._tcp.local",
	}
	nodes := []string{"alpha", "bravo", "charlie", "delta"}

	for si, st := range serviceTypes {
		for ni, node := range nodes {
			idx := si*4 + ni
			inst := node + "-" + string(byte('0'+si)) + "." + st
			host := node + "-" + string(byte('0'+si)) + ".local"
			ttl := uint32(120 + (idx%5)*60)

			cache.Upsert(DnsRR{
				Name:   st,
				Type:   rrTypePTR,
				Class:  rrClassIN,
				TTL:    4500,
				Target: inst,
			}, nowMs)

			cache.Upsert(DnsRR{
				Name:       inst,
				Type:       rrTypeSRV,
				Class:      rrClassIN,
				CacheFlush: true,
				TTL:        ttl,
				Priority:   uint16(idx % 3),
				Weight:     uint16(100 - (idx%4)*15),
				Port:       uint16(8000 + idx*17),
				Target:     host,
			}, nowMs)

			txt := buildTxtRData([]string{
				"txtvers=1",
				"node=" + node,
				"path=/v2/rpc",
				"proto=tls",
			})
			cache.Upsert(DnsRR{
				Name:       inst,
				Type:       rrTypeTXT,
				Class:      rrClassIN,
				CacheFlush: true,
				TTL:        4500,
				RData:      txt,
				TxtSummary: parseTxtRData(txt),
			}, nowMs)

			cache.Upsert(DnsRR{
				Name:       host,
				Type:       rrTypeA,
				Class:      rrClassIN,
				CacheFlush: true,
				TTL:        ttl,
				RData:      []byte{10, 42, byte(si + 1), byte(10 + ni)},
			}, nowMs)

			v6 := []byte{0xfe, 0x80, 0, 0, 0, 0, 0, 0, 0x02, 0x11, 0x22, 0xff, 0xfe, byte(si), byte(ni), 0x01}
			cache.Upsert(DnsRR{
				Name:       host,
				Type:       rrTypeAAAA,
				Class:      rrClassIN,
				CacheFlush: true,
				TTL:        ttl,
				RData:      v6,
			}, nowMs)
		}
	}
}

//export benchmark
func benchmark() uint64 {
	if !gInitialized {
		tinygoInit()
		gInitialized = true
	}

	h := fnv.New64a()
	serviceTypes := []string{
		"_http._tcp.local",
		"_ipp._tcp.local",
		"_hap._tcp.local",
		"_mqtt._tcp.local",
		"_ssh._tcp.local",
		"_airplay._tcp.local",
	}

	for round := 0; round < 6; round++ {
		cache := NewMdnsCache()
		var nowMs uint64 = 1_000_000
		seedServiceCorpus(cache, nowMs)

		for step := 0; step < 12; step++ {
			nowMs += 25_000
			due := cache.AdvanceTime(nowMs)
			var buf4 [4]byte
			binary.LittleEndian.PutUint32(buf4[:], due)
			h.Write(buf4[:])

			st := serviceTypes[(step+round)%len(serviceTypes)]
			// First query has 1 known answer with fresh TTL -> suppressed; others returned
			ptrs := cache.Lookup(st, rrTypePTR, nowMs)
			var known []DnsRR
			if len(ptrs) > 0 {
				known = ptrs[:1]
			}
			qlen := encodeQueryWithKnownAnswers(st, known, gWireBuf[:])
			_, qds, ans, ok := decodeDnsPacket(gWireBuf[:qlen])
			if !ok {
				return 0xDEAD0001
			}

			rlen := BuildMdnsResponse(cache, qds, ans, nowMs, gRespBuf[:])
			if rlen > 0 {
				_, _, rrs, ok2 := decodeDnsPacket(gRespBuf[:rlen])
				if !ok2 {
					return 0xDEAD0002
				}
				h.Write(gRespBuf[:rlen])
				for _, rr := range rrs {
					if rr.Type == rrTypeSRV || rr.Type == rrTypeA {
						cache.Upsert(rr, nowMs)
					}
				}
			}

			// Send a goodbye packet (TTL=0) on step 5 for one instance
			if step == 5 && len(ptrs) > 1 {
				gb := ptrs[1]
				gb.TTL = 0
				cache.Upsert(gb, nowMs)
			}

			resolved := ResolveServiceChain(cache, st, nowMs)
			for _, rs := range resolved {
				h.Write([]byte(rs.Instance))
				h.Write([]byte(rs.Host))
				h.Write([]byte(rs.Txt))
				var pb [6]byte
				binary.BigEndian.PutUint16(pb[0:2], rs.Port)
				copy(pb[2:6], rs.IPv4[:])
				h.Write(pb[:])
			}
		}

		var stats [12]byte
		binary.LittleEndian.PutUint32(stats[0:4], cache.evicted)
		binary.LittleEndian.PutUint32(stats[4:8], cache.refreshed)
		binary.LittleEndian.PutUint32(stats[8:12], cache.suppressed)
		h.Write(stats[:])
	}

	return h.Sum64()
}

func main() {}
