package main

MAX_OUT_BUF     :: 4096
MAX_HEADERS     :: 32
MAX_CONN_TOKENS :: 16
MAX_NAME_LEN    :: 64

Raw_Header :: struct {
	name:  string,
	value: string,
}

Header_Span :: struct {
	name_off: u16,
	name_len: u16,
	val_off:  u16,
	val_len:  u16,
}

Serialize_Error :: enum u8 {
	Ok = 0,
	Bad_Status,
	Invalid_Header_Name,
	Invalid_Header_Value,
	Too_Many_Headers,
	Buffer_Overflow,
}

Serialized_Response :: struct {
	buf:             [MAX_OUT_BUF]u8,
	len:             u16,
	status_line_len: u16,
	headers:         [MAX_HEADERS]Header_Span,
	header_count:    u16,
	body_off:        u16,
	body_len:        u16,
}

Norm_Header :: struct {
	norm_name: [MAX_NAME_LEN]u8,
	name_len:  u16,
	value:     string,
	orig_idx:  u16,
}

Conn_Token :: struct {
	lower: [MAX_NAME_LEN]u8,
	len:   u16,
}

ascii_lower :: proc "contextless" (c: u8) -> u8 {
	if c >= 'A' && c <= 'Z' do return c + 32
	return c
}

ascii_upper :: proc "contextless" (c: u8) -> u8 {
	if c >= 'a' && c <= 'z' do return c - 32
	return c
}

is_tchar :: proc "contextless" (c: u8) -> bool {
	if (c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') do return true
	switch c {
	case '!', '#', '$', '%', '&', '\'', '*', '+', '-', '.', '^', '_', '`', '|', '~':
		return true
	}
	return false
}

is_valid_header_val :: proc "contextless" (s: string) -> bool {
	b := transmute([]u8)s
	for c in b {
		if c == 0 || c == '\r' || c == '\n' do return false
		if c < 0x20 && c != '\t' do return false
		if c == 0x7f do return false
	}
	return true
}

eq_ci_bytes :: proc "contextless" (a: []u8, b: string) -> bool {
	bb := transmute([]u8)b
	if len(a) != len(bb) do return false
	for i in 0..<len(a) {
		if ascii_lower(a[i]) != ascii_lower(bb[i]) do return false
	}
	return true
}

status_reason :: proc "contextless" (code: u16) -> string {
	switch code {
	case 200: return "OK"
	case 201: return "Created"
	case 202: return "Accepted"
	case 204: return "No Content"
	case 301: return "Moved Permanently"
	case 302: return "Found"
	case 304: return "Not Modified"
	case 400: return "Bad Request"
	case 401: return "Unauthorized"
	case 403: return "Forbidden"
	case 404: return "Not Found"
	case 409: return "Conflict"
	case 429: return "Too Many Requests"
	case 500: return "Internal Server Error"
	case 502: return "Bad Gateway"
	case 503: return "Service Unavailable"
	}
	return "Unknown"
}

is_hop_by_hop_standard :: proc "contextless" (name: []u8) -> bool {
	return eq_ci_bytes(name, "connection") ||
		eq_ci_bytes(name, "keep-alive") ||
		eq_ci_bytes(name, "proxy-connection") ||
		eq_ci_bytes(name, "proxy-authenticate") ||
		eq_ci_bytes(name, "proxy-authorization") ||
		eq_ci_bytes(name, "te") ||
		eq_ci_bytes(name, "trailer") ||
		eq_ci_bytes(name, "transfer-encoding") ||
		eq_ci_bytes(name, "upgrade")
}

normalize_header_name :: proc "contextless" (raw: string, out: ^[MAX_NAME_LEN]u8) -> (u16, bool) {
	b := transmute([]u8)raw
	if len(b) == 0 || len(b) > MAX_NAME_LEN do return 0, false
	cap_next := true
	for i in 0..<len(b) {
		c := b[i]
		if !is_tchar(c) do return 0, false
		if cap_next {
			out[i] = ascii_upper(c)
			cap_next = false
		} else {
			out[i] = ascii_lower(c)
		}
		if c == '-' do cap_next = true
	}
	return u16(len(b)), true
}

append_bytes :: proc "contextless" (res: ^Serialized_Response, data: []u8) -> bool {
	if int(res.len) + len(data) > MAX_OUT_BUF do return false
	for i in 0..<len(data) {
		res.buf[int(res.len) + i] = data[i]
	}
	res.len += u16(len(data))
	return true
}

append_str :: proc "contextless" (res: ^Serialized_Response, s: string) -> bool {
	return append_bytes(res, transmute([]u8)s)
}

append_uint :: proc "contextless" (res: ^Serialized_Response, val: u32) -> bool {
	tmp: [16]u8
	v := val
	n := 0
	if v == 0 {
		tmp[0] = '0'
		n = 1
	} else {
		for v > 0 {
			tmp[n] = u8('0' + (v % 10))
			v /= 10
			n += 1
		}
	}
	if int(res.len) + n > MAX_OUT_BUF do return false
	for i in 0..<n {
		res.buf[res.len] = tmp[n - 1 - i]
		res.len += 1
	}
	return true
}

cmp_norm_headers :: proc "contextless" (a: ^Norm_Header, b: ^Norm_Header) -> int {
	min_len := int(a.name_len < b.name_len ? a.name_len : b.name_len)
	for i in 0..<min_len {
		if a.norm_name[i] < b.norm_name[i] do return -1
		if a.norm_name[i] > b.norm_name[i] do return 1
	}
	if a.name_len < b.name_len do return -1
	if a.name_len > b.name_len do return 1
	if a.orig_idx < b.orig_idx do return -1
	if a.orig_idx > b.orig_idx do return 1
	return 0
}

parse_conn_tokens :: proc "contextless" (val: string, tokens: ^[MAX_CONN_TOKENS]Conn_Token, count: ^int) {
	b := transmute([]u8)val
	i := 0
	for i < len(b) {
		for i < len(b) && (b[i] == ' ' || b[i] == '\t' || b[i] == ',') do i += 1
		if i >= len(b) do break
		start := i
		for i < len(b) && b[i] != ',' && b[i] != ' ' && b[i] != '\t' do i += 1
		tlen := i - start
		if tlen > 0 && tlen <= MAX_NAME_LEN && count^ < MAX_CONN_TOKENS {
			tok := &tokens[count^]
			tok.len = u16(tlen)
			for k in 0..<tlen do tok.lower[k] = ascii_lower(b[start + k])
			count^ += 1
		}
	}
}

matches_conn_token :: proc "contextless" (name: []u8, tokens: ^[MAX_CONN_TOKENS]Conn_Token, count: int) -> bool {
	for idx in 0..<count {
		t := &tokens[idx]
		if int(t.len) != len(name) do continue
		eq := true
		for j in 0..<len(name) {
			if ascii_lower(name[j]) != t.lower[j] {
				eq = false
				break
			}
		}
		if eq do return true
	}
	return false
}

serialize_http1_response :: proc "contextless" (
	status_code: u16,
	headers: []Raw_Header,
	body: []u8,
	is_head: bool,
	strip_hop_by_hop: bool,
	out: ^Serialized_Response,
) -> Serialize_Error {
	out^ = {}
	if status_code < 100 || status_code > 599 do return .Bad_Status
	if len(headers) + 1 > MAX_HEADERS do return .Too_Many_Headers

	// Pass 1: validate all headers and collect Connection tokens
	conn_tokens: [MAX_CONN_TOKENS]Conn_Token
	conn_count := 0
	for h in headers {
		tmp_name: [MAX_NAME_LEN]u8
		_, ok := normalize_header_name(h.name, &tmp_name)
		if !ok do return .Invalid_Header_Name
		if !is_valid_header_val(h.value) do return .Invalid_Header_Value
		if strip_hop_by_hop && eq_ci_bytes(transmute([]u8)h.name, "connection") {
			parse_conn_tokens(h.value, &conn_tokens, &conn_count)
		}
	}

	// Pass 2: collect normalized non-stripped headers
	kept: [MAX_HEADERS]Norm_Header
	kept_count := 0
	for h, idx in headers {
		raw_b := transmute([]u8)h.name
		if eq_ci_bytes(raw_b, "content-length") do continue
		if strip_hop_by_hop {
			if is_hop_by_hop_standard(raw_b) do continue
			if matches_conn_token(raw_b, &conn_tokens, conn_count) do continue
		}
		nh := &kept[kept_count]
		nlen, _ := normalize_header_name(h.name, &nh.norm_name)
		nh.name_len = nlen
		nh.value = h.value
		nh.orig_idx = u16(idx)
		kept_count += 1
	}

	// Framing rules (RFC 9112 Section 6.1): 1xx, 204, 304 have no body and no Content-Length
	no_body_status := (status_code >= 100 && status_code < 200) || status_code == 204 || status_code == 304
	emit_cl := !no_body_status

	// Insert canonical Content-Length entry placeholder (index 0xffff so we format integer cleanly)
	if emit_cl {
		if kept_count >= MAX_HEADERS do return .Too_Many_Headers
		nh := &kept[kept_count]
		cl_name := "Content-Length"
		cl_b := transmute([]u8)cl_name
		for i in 0..<len(cl_b) do nh.norm_name[i] = cl_b[i]
		nh.name_len = u16(len(cl_b))
		nh.value = ""
		nh.orig_idx = 0xffff
		kept_count += 1
	}

	// Insertion sort kept headers for deterministic canonical output
	for i in 1..<kept_count {
		key := kept[i]
		j := i - 1
		for j >= 0 && cmp_norm_headers(&kept[j], &key) > 0 {
			kept[j + 1] = kept[j]
			j -= 1
		}
		kept[j + 1] = key
	}

	// Emit status line: HTTP/1.1 <code> <reason>\r\n
	if !append_str(out, "HTTP/1.1 ") do return .Buffer_Overflow
	if !append_uint(out, u32(status_code)) do return .Buffer_Overflow
	if !append_str(out, " ") do return .Buffer_Overflow
	if !append_str(out, status_reason(status_code)) do return .Buffer_Overflow
	if !append_str(out, "\r\n") do return .Buffer_Overflow
	out.status_line_len = out.len

	// Emit headers and record offset table
	for i in 0..<kept_count {
		nh := &kept[i]
		span := &out.headers[out.header_count]
		span.name_off = out.len
		span.name_len = nh.name_len
		if !append_bytes(out, nh.norm_name[:nh.name_len]) do return .Buffer_Overflow
		if !append_str(out, ": ") do return .Buffer_Overflow

		span.val_off = out.len
		if nh.orig_idx == 0xffff {
			if !append_uint(out, u32(len(body))) do return .Buffer_Overflow
		} else {
			if !append_str(out, nh.value) do return .Buffer_Overflow
		}
		span.val_len = out.len - span.val_off
		out.header_count += 1
		if !append_str(out, "\r\n") do return .Buffer_Overflow
	}

	if !append_str(out, "\r\n") do return .Buffer_Overflow

	out.body_off = out.len
	if !no_body_status && !is_head && len(body) > 0 {
		if !append_bytes(out, body) do return .Buffer_Overflow
		out.body_len = u16(len(body))
	} else {
		out.body_len = 0
	}

	return .Ok
}
