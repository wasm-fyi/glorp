package main

g_msg: SyslogMsg
g_router: SyslogRouter

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 1099511628211
	}
	return acc
}

fnv1a64_bytes :: proc "contextless" (h: u64, s: string, sl: StrSlice) -> u64 {
	acc := h
	start := int(sl.off)
	end := start + int(sl.len)
	for i := start; i < end; i += 1 {
		acc ~= u64(s[i])
		acc *= 1099511628211
	}
	return acc
}

str_eq_unescaped :: proc "contextless" (m: ^SyslogMsg, sl: StrSlice, expected: string) -> bool {
	if int(sl.len) != len(expected) do return false
	for i := 0; i < len(expected); i += 1 {
		if m.unescaped_buf[int(sl.off) + i] != expected[i] do return false
	}
	return true
}

verify_syslog_kat :: proc "contextless" () -> bool {
	// 1. RFC 5424 Section 6.5 canonical example with BOM
	s1 := "<34>1 2003-10-11T22:14:15.003Z mymachine.example.com su - ID47 - \xEF\xBB\xBF'su root' failed for lonvick"
	if !parse_syslog_rfc5424(s1, &g_msg) do return false
	if g_msg.pri != 34 || g_msg.facility != 4 || g_msg.severity != 2 do return false
	if g_msg.ts.year != 2003 || g_msg.ts.month != 10 || g_msg.ts.day != 11 do return false
	if g_msg.ts.microsec != 3000 || g_msg.ts.tz_offset_min != 0 do return false
	if !g_msg.has_bom || g_msg.sd_elem_count != 0 do return false

	// 2. Escaped SD-PARAMs (\", \\, \]) and negative timezone offset (-04:00)
	s2 := "<165>1 2003-08-24T05:14:15.000003-04:00 192.0.2.1 myproc 8710 - [exampleSDID@32473 iut=\"3\" eventSource=\"App\\\"1\\\\2\\]\" eventID=\"1011\"][meta sequenceId=\"1\"] An application event"
	if !parse_syslog_rfc5424(s2, &g_msg) do return false
	if g_msg.facility != 20 || g_msg.severity != 5 do return false
	if g_msg.ts.tz_offset_min != -240 || g_msg.ts.microsec != 3 do return false
	if g_msg.sd_elem_count != 2 || g_msg.sd_param_count != 4 do return false
	if !str_eq_unescaped(&g_msg, g_msg.sd_params[1].value, "App\"1\\2]") do return false

	// 3. Reject out-of-range PRI (>191) and unsupported version
	if parse_syslog_rfc5424("<192>1 - - - - - - hi", &g_msg) do return false
	if parse_syslog_rfc5424("<13>2 - - - - - - hi", &g_msg) do return false

	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_syslog_kat() do return 0xDEAD0001

	corpus := [12]string{
		"<0>1 2026-12-18T00:00:01.125Z kern01 kernel - KERN01 [hw@32473 slot=\"0\" temp=\"89C\"] Thermal trip emergency",
		"<11>1 2026-12-18T00:01:02Z app02 nginx 4412 REQ88 [http@32473 method=\"GET\" path=\"/api/v1?q=\\\"a\\\"\"] 502 Bad Gateway",
		"<34>1 2026-12-18T00:02:03.500+02:00 bastion sshd 901 AUTH1 [auth@32473 user=\"admin\" src=\"10.0.0.5\"][geo country=\"DE\"] Failed publickey",
		"<86>1 2026-12-18T00:03:04-05:00 auth01 sudo 1209 - [origin ip=\"192.168.1.4\"][cmd arg=\"rm \\\\tmp\\\\a\\]\"] session opened",
		"<134>1 2026-12-18T00:04:05.000420Z edge03 envoy 7721 ACCESS - \xEF\xBB\xBFupstream reset",
		"<142>1 - edge03 envoy 7721 TRACE [trace@999 id=\"abc-123\" sampled=\"1\"] span closed",
		"<165>1 2026-12-18T01:00:00Z db01 postgres 3310 TXN9 [db@32473 query=\"SELECT 1\" rows=\"42\"][pool size=\"16\"] slow query",
		"<171>1 2026-12-18T01:05:00.999999+09:00 cache01 redis 881 ERR2 [mem used=\"98%\"] OOM command not allowed",
		"<27>1 2026-12-18T01:10:00Z mail01 postfix 5502 SMTP [queue id=\"Q991\" host=\"mx1.glorp.net\"] deferred",
		"<190>1 2026-12-18T01:15:00Z dev01 worker 104 DBG0 [ctx step=\"4\" note=\"ok\\]\"] heartbeat",
		"<13>1 2026-12-18T01:20:00Z node09 cron - CRON7 - job finished",
		"<199>1 2026-12-18T01:25:00Z badpri app - - - invalid priority test",
	}

	router_init(&g_router)
	router_add_rule(&g_router, 255, 3, 0) // *.err (severity <= 3) -> bucket 0 (pager)
	router_add_rule(&g_router, 0, 4, 1)   // kern.warning -> bucket 1
	router_add_rule(&g_router, 4, 6, 2)   // auth.info -> bucket 2
	router_add_rule(&g_router, 10, 6, 2)  // authpriv.info -> bucket 2
	router_add_rule(&g_router, 20, 5, 3)  // local4.notice -> bucket 3
	router_add_rule(&g_router, 21, 5, 3)  // local5.notice -> bucket 3
	router_add_rule(&g_router, 255, 7, 4) // *.* -> bucket 4 (archive)

	h: u64 = 14695981039346656037
	for pass := 0; pass < 16; pass += 1 {
		for idx := 0; idx < len(corpus); idx += 1 {
			raw := corpus[idx]
			ok := parse_syslog_rfc5424(raw, &g_msg)
			mask := router_process(&g_router, &g_msg)

			h = fnv1a64_u64(h, u64(1 if ok else 0))
			h = fnv1a64_u64(h, u64(mask))
			if ok {
				h = fnv1a64_u64(h, u64(g_msg.pri) | (u64(g_msg.sd_elem_count) << 16) | (u64(g_msg.sd_param_count) << 32))
				h = fnv1a64_u64(h, u64(g_msg.ts.year) | (u64(g_msg.ts.microsec) << 16) | (u64(i64(g_msg.ts.tz_offset_min)) << 48))
				h = fnv1a64_bytes(h, raw, g_msg.hostname)
				h = fnv1a64_bytes(h, raw, g_msg.app_name)
				h = fnv1a64_bytes(h, raw, g_msg.msg)
				for p: u16 = 0; p < g_msg.sd_param_count; p += 1 {
					pr := g_msg.sd_params[p]
					h = fnv1a64_bytes(h, raw, pr.name)
					for k := 0; k < int(pr.value.len); k += 1 {
						h ~= u64(g_msg.unescaped_buf[int(pr.value.off) + k])
						h *= 1099511628211
					}
				}
			}
		}
	}

	for f := 0; f < NUM_FACILITIES; f += 1 {
		h = fnv1a64_u64(h, u64(g_router.facility_counts[f]))
	}
	for s := 0; s < NUM_SEVERITIES; s += 1 {
		h = fnv1a64_u64(h, u64(g_router.severity_counts[s]))
	}
	for b := 0; b < 8; b += 1 {
		h = fnv1a64_u64(h, u64(g_router.bucket_counts[b]))
	}
	h = fnv1a64_u64(h, u64(g_router.invalid_count))

	return h
}
