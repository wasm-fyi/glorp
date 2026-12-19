package main

import (
	"encoding/binary"
	"sort"
)

type ResolvedService struct {
	Instance string
	Host     string
	Port     uint16
	Priority uint16
	Weight   uint16
	IPv4     [4]byte
	HasV4    bool
	IPv6     [16]byte
	HasV6    bool
	Txt      string
}

// ResolveServiceChain resolves PTR -> SRV -> TXT -> A/AAAA records for a DNS-SD service type.
func ResolveServiceChain(cache *MdnsCache, serviceType string, nowMs uint64) []ResolvedService {
	ptrs := cache.Lookup(serviceType, rrTypePTR, nowMs)
	services := make([]ResolvedService, 0, len(ptrs))

	for _, ptr := range ptrs {
		inst := ptr.Target
		srvs := cache.Lookup(inst, rrTypeSRV, nowMs)
		if len(srvs) == 0 {
			continue
		}
		srv := srvs[0]
		txts := cache.Lookup(inst, rrTypeTXT, nowMs)
		txtVal := ""
		if len(txts) > 0 {
			txtVal = txts[0].TxtSummary
		}

		rs := ResolvedService{
			Instance: inst,
			Host:     srv.Target,
			Port:     srv.Port,
			Priority: srv.Priority,
			Weight:   srv.Weight,
			Txt:      txtVal,
		}
		v4s := cache.Lookup(srv.Target, rrTypeA, nowMs)
		if len(v4s) > 0 && len(v4s[0].RData) == 4 {
			copy(rs.IPv4[:], v4s[0].RData)
			rs.HasV4 = true
		}
		v6s := cache.Lookup(srv.Target, rrTypeAAAA, nowMs)
		if len(v6s) > 0 && len(v6s[0].RData) == 16 {
			copy(rs.IPv6[:], v6s[0].RData)
			rs.HasV6 = true
		}
		services = append(services, rs)
	}

	sort.Slice(services, func(i, j int) bool {
		if services[i].Priority != services[j].Priority {
			return services[i].Priority < services[j].Priority
		}
		if services[i].Weight != services[j].Weight {
			return services[i].Weight > services[j].Weight
		}
		return services[i].Instance < services[j].Instance
	})
	return services
}

// BuildMdnsResponse encodes a DNS-SD query response with Known-Answer Suppression and compression.
func BuildMdnsResponse(
	cache *MdnsCache,
	questions []DnsQuestion,
	knownAnswers []DnsRR,
	nowMs uint64,
	outBuf []byte,
) int {
	answers := make([]DnsRR, 0, 16)
	additionals := make([]DnsRR, 0, 32)

	for _, q := range questions {
		hits := cache.Lookup(q.Name, q.QType, nowMs)
		for _, rr := range hits {
			if cache.KnownAnswerSuppressed(rr, knownAnswers) {
				continue
			}
			answers = append(answers, rr)
			if rr.Type == rrTypePTR {
				additionals = append(additionals, cache.Lookup(rr.Target, rrTypeSRV, nowMs)...)
				additionals = append(additionals, cache.Lookup(rr.Target, rrTypeTXT, nowMs)...)
			} else if rr.Type == rrTypeSRV {
				additionals = append(additionals, cache.Lookup(rr.Target, rrTypeA, nowMs)...)
				additionals = append(additionals, cache.Lookup(rr.Target, rrTypeAAAA, nowMs)...)
			}
		}
	}

	if len(answers) == 0 {
		return 0
	}

	binary.BigEndian.PutUint16(outBuf[0:2], 0)
	binary.BigEndian.PutUint16(outBuf[2:4], dnsFlagQR|dnsFlagAA)
	binary.BigEndian.PutUint16(outBuf[4:6], 0)
	binary.BigEndian.PutUint16(outBuf[6:8], uint16(len(answers)))
	binary.BigEndian.PutUint16(outBuf[8:10], 0)
	binary.BigEndian.PutUint16(outBuf[10:12], uint16(len(additionals)))

	pos := 12
	compKeys := make([]string, 0, 32)
	compOffs := make([]int, 0, 32)

	writeRR := func(rr DnsRR) {
		if pos+256 > len(outBuf) {
			return
		}
		pos, compKeys, compOffs = encodeDnsName(outBuf, pos, rr.Name, compKeys, compOffs)
		binary.BigEndian.PutUint16(outBuf[pos:pos+2], rr.Type)
		cls := rr.Class
		if rr.CacheFlush {
			cls |= rrCacheFlush
		}
		binary.BigEndian.PutUint16(outBuf[pos+2:pos+4], cls)
		binary.BigEndian.PutUint32(outBuf[pos+4:pos+8], rr.TTL)
		rdLenPos := pos + 8
		pos += 10
		rdStart := pos
		switch rr.Type {
		case rrTypePTR:
			pos, compKeys, compOffs = encodeDnsName(outBuf, pos, rr.Target, compKeys, compOffs)
		case rrTypeSRV:
			binary.BigEndian.PutUint16(outBuf[pos:pos+2], rr.Priority)
			binary.BigEndian.PutUint16(outBuf[pos+2:pos+4], rr.Weight)
			binary.BigEndian.PutUint16(outBuf[pos+4:pos+6], rr.Port)
			pos += 6
			pos, compKeys, compOffs = encodeDnsName(outBuf, pos, rr.Target, compKeys, compOffs)
		default:
			copy(outBuf[pos:pos+len(rr.RData)], rr.RData)
			pos += len(rr.RData)
		}
		binary.BigEndian.PutUint16(outBuf[rdLenPos:rdLenPos+2], uint16(pos-rdStart))
	}

	for _, rr := range answers {
		writeRR(rr)
	}
	for _, rr := range additionals {
		writeRR(rr)
	}
	return pos
}
