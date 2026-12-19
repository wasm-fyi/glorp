package main

encode_header :: proc "contextless" (enc: ^Dns_Encoder, h: Dns_Header) -> bool {
	return write_u16_be(enc, h.id) &&
		write_u16_be(enc, h.flags) &&
		write_u16_be(enc, h.qdcount) &&
		write_u16_be(enc, h.ancount) &&
		write_u16_be(enc, h.nscount) &&
		write_u16_be(enc, h.arcount)
}

encode_question :: proc "contextless" (enc: ^Dns_Encoder, name: string, qtype: RR_Type, qclass: u16) -> bool {
	if !encode_name(enc, transmute([]u8)name) do return false
	return write_u16_be(enc, u16(qtype)) && write_u16_be(enc, qclass)
}

begin_rr :: proc "contextless" (enc: ^Dns_Encoder, name: string, rtype: RR_Type, rclass: u16, ttl: u32) -> (u16, bool) {
	if !encode_name(enc, transmute([]u8)name) do return 0, false
	if !write_u16_be(enc, u16(rtype)) do return 0, false
	if !write_u16_be(enc, rclass) do return 0, false
	if !write_u32_be(enc, ttl) do return 0, false
	rdlen_off := enc.pos
	if !write_u16_be(enc, 0) do return 0, false
	return rdlen_off, true
}

end_rr :: proc "contextless" (enc: ^Dns_Encoder, rdlen_off: u16) {
	rdlen := enc.pos - (rdlen_off + 2)
	enc.buf[rdlen_off]     = u8(rdlen >> 8)
	enc.buf[rdlen_off + 1] = u8(rdlen & 0xff)
}

encode_rr_a :: proc "contextless" (enc: ^Dns_Encoder, name: string, ttl: u32, ip: [4]u8) -> bool {
	off, ok := begin_rr(enc, name, .A, 1, ttl)
	if !ok do return false
	ip_local := ip
	if !write_bytes(enc, ip_local[:]) do return false
	end_rr(enc, off)
	return true
}

encode_rr_aaaa :: proc "contextless" (enc: ^Dns_Encoder, name: string, ttl: u32, ip: [16]u8) -> bool {
	off, ok := begin_rr(enc, name, .AAAA, 1, ttl)
	if !ok do return false
	ip_local := ip
	if !write_bytes(enc, ip_local[:]) do return false
	end_rr(enc, off)
	return true
}

encode_rr_name :: proc "contextless" (enc: ^Dns_Encoder, name: string, rtype: RR_Type, ttl: u32, target: string) -> bool {
	off, ok := begin_rr(enc, name, rtype, 1, ttl)
	if !ok do return false
	if !encode_name(enc, transmute([]u8)target) do return false
	end_rr(enc, off)
	return true
}

encode_rr_mx :: proc "contextless" (enc: ^Dns_Encoder, name: string, ttl: u32, pref: u16, exch: string) -> bool {
	off, ok := begin_rr(enc, name, .MX, 1, ttl)
	if !ok do return false
	if !write_u16_be(enc, pref) do return false
	if !encode_name(enc, transmute([]u8)exch) do return false
	end_rr(enc, off)
	return true
}

encode_rr_srv :: proc "contextless" (enc: ^Dns_Encoder, name: string, ttl: u32, prio: u16, weight: u16, port: u16, target: string) -> bool {
	off, ok := begin_rr(enc, name, .SRV, 1, ttl)
	if !ok do return false
	if !write_u16_be(enc, prio) do return false
	if !write_u16_be(enc, weight) do return false
	if !write_u16_be(enc, port) do return false
	if !encode_name(enc, transmute([]u8)target) do return false
	end_rr(enc, off)
	return true
}

encode_rr_soa :: proc "contextless" (
	enc: ^Dns_Encoder,
	name: string,
	ttl: u32,
	mname: string,
	rname: string,
	serial: u32,
	refresh: u32,
	retry: u32,
	expire: u32,
	minimum: u32,
) -> bool {
	off, ok := begin_rr(enc, name, .SOA, 1, ttl)
	if !ok do return false
	if !encode_name(enc, transmute([]u8)mname) do return false
	if !encode_name(enc, transmute([]u8)rname) do return false
	if !write_u32_be(enc, serial) do return false
	if !write_u32_be(enc, refresh) do return false
	if !write_u32_be(enc, retry) do return false
	if !write_u32_be(enc, expire) do return false
	if !write_u32_be(enc, minimum) do return false
	end_rr(enc, off)
	return true
}

encode_rr_txt2 :: proc "contextless" (enc: ^Dns_Encoder, name: string, ttl: u32, s1: string, s2: string) -> bool {
	off, ok := begin_rr(enc, name, .TXT, 1, ttl)
	if !ok do return false
	b1 := transmute([]u8)s1
	b2 := transmute([]u8)s2
	if int(enc.pos) + 1 + len(b1) + 1 + len(b2) > MAX_PACKET_BYTES do return false
	enc.buf[enc.pos] = u8(len(b1))
	enc.pos += 1
	write_bytes(enc, b1)
	enc.buf[enc.pos] = u8(len(b2))
	enc.pos += 1
	write_bytes(enc, b2)
	end_rr(enc, off)
	return true
}

encode_rr_opt :: proc "contextless" (enc: ^Dns_Encoder, udp_sz: u16, do_bit: bool, cookie: [8]u8) -> bool {
	ttl: u32 = do_bit ? 0x00008000 : 0
	off, ok := begin_rr(enc, ".", .OPT, udp_sz, ttl)
	if !ok do return false
	// EDNS Option 10 (COOKIE)
	if !write_u16_be(enc, 10) do return false
	if !write_u16_be(enc, 8) do return false
	ck := cookie
	if !write_bytes(enc, ck[:]) do return false
	end_rr(enc, off)
	return true
}

build_corpus_packet :: proc "contextless" (enc: ^Dns_Encoder, kind: int, round: int) -> bool {
	encoder_reset(enc)
	id := u16((round * 313 + kind * 79 + 0x1a2b) & 0xffff)
	cookie := [8]u8{
		u8(round & 0xff), u8((round >> 4) ~ 0x5a), 0x11, 0x22,
		0x33, 0x44, u8(kind), 0x99,
	}

	switch kind {
	case 0:
		// Dual-stack CNAME -> A + AAAA + NS authority + glue + EDNS0 OPT
		encode_header(enc, Dns_Header{id, 0x8180, 1, 3, 2, 3})
		encode_question(enc, "Api.Cloud.Example.COM", .A, 1)
		encode_rr_name(enc, "api.cloud.example.com", .CNAME, 300, "edge-us-west.cdn.example.com")
		encode_rr_a(enc, "edge-us-west.cdn.example.com", 60, [4]u8{198, 51, 100, u8(10 + (round & 63))})
		encode_rr_a(enc, "edge-us-west.cdn.example.com", 60, [4]u8{198, 51, 100, u8(74 + (round & 63))})
		encode_rr_name(enc, "example.com", .NS, 86400, "ns1.example.com")
		encode_rr_name(enc, "example.com", .NS, 86400, "ns2.example.com")
		encode_rr_a(enc, "ns1.example.com", 86400, [4]u8{192, 0, 2, 53})
		encode_rr_aaaa(enc, "ns2.example.com", 86400, [16]u8{0x20, 0x01, 0x0d, 0xb8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x53})
		encode_rr_opt(enc, 1232, true, cookie)
	case 1:
		// Mail routing: MX + A/AAAA additional + SPF/DKIM TXT
		encode_header(enc, Dns_Header{id, 0x8580, 1, 4, 1, 2})
		encode_question(enc, "mail.corp.example.org", .MX, 1)
		encode_rr_mx(enc, "mail.corp.example.org", 600, 10, "mx1.corp.example.org")
		encode_rr_mx(enc, "mail.corp.example.org", 600, 20, "mx2.corp.example.org")
		encode_rr_txt2(enc, "mail.corp.example.org", 300, "v=spf1 ip4:203.0.113.0/24 ", "-all")
		encode_rr_txt2(enc, "mail.corp.example.org", 300, "v=DKIM1; k=rsa; ", "p=MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQ")
		encode_rr_name(enc, "corp.example.org", .NS, 3600, "ns1.corp.example.org")
		encode_rr_a(enc, "mx1.corp.example.org", 600, [4]u8{203, 0, 113, u8(10 + (round & 15))})
		encode_rr_aaaa(enc, "mx2.corp.example.org", 600, [16]u8{0x20, 0x01, 0x0d, 0xb8, 0xca, 0xfe, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x20})
	case 2:
		// Service discovery: SRV + PTR + SOA negative authority + OPT
		encode_header(enc, Dns_Header{id, 0x8183, 1, 3, 1, 2})
		encode_question(enc, "_ldap._tcp.dc._msdcs.intra.example.net", .SRV, 1)
		encode_rr_srv(enc, "_ldap._tcp.dc._msdcs.intra.example.net", 120, 0, 100, 389, "dc01.intra.example.net")
		encode_rr_srv(enc, "_ldap._tcp.dc._msdcs.intra.example.net", 120, 10, 50, 389, "dc02.intra.example.net")
		encode_rr_name(enc, "53.2.0.192.in-addr.arpa", .PTR, 1800, "dc01.intra.example.net")
		encode_rr_soa(enc, "intra.example.net", 300, "dc01.intra.example.net", "hostmaster.intra.example.net", u32(2026121800 + round), 900, 600, 86400, 300)
		encode_rr_a(enc, "dc01.intra.example.net", 120, [4]u8{10, 20, 30, u8(1 + (round & 127))})
		encode_rr_opt(enc, 4096, false, cookie)
	case:
		// Deep subdomain compression chain
		encode_header(enc, Dns_Header{id, 0x8180, 1, 3, 0, 1})
		encode_question(enc, "a.b.c.d.e.f.g.h.example.com", .AAAA, 1)
		encode_rr_name(enc, "a.b.c.d.e.f.g.h.example.com", .CNAME, 45, "x.y.z.d.e.f.g.h.example.com")
		encode_rr_name(enc, "x.y.z.d.e.f.g.h.example.com", .CNAME, 45, "p.q.g.h.example.com")
		encode_rr_aaaa(enc, "p.q.g.h.example.com", 45, [16]u8{0x26, 0x06, 0x47, 0x00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, u8(round & 0xff)})
		encode_rr_opt(enc, 1400, true, cookie)
	}
	return true
}
