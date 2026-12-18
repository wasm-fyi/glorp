package main

Parse_State :: enum u8 {
	Read_Prefix,
	Read_Line,
	Read_Line_LF,
	Read_Bulk_Data,
	Read_Bulk_CR,
	Read_Bulk_LF,
	Done,
	Error,
}

Parse_Status :: enum u8 {
	Need_More,
	Complete,
	Failed,
}

Container_Frame :: struct {
	node_idx:  u32,
	total:     u32, // total child slots expected
	filled:    u32,
	is_attr:   bool,
}

MAX_LINE_BUF :: 2048

Resp_Parser :: struct {
	arena:        ^Resp_Arena,
	state:        Parse_State,
	prefix:       u8,
	line_buf:     [MAX_LINE_BUF]u8,
	line_len:     u32,
	bulk_kind:    Resp_Kind,
	bulk_rem:     u32,
	bulk_off:     u32,
	bulk_total:   u32,
	stack:        [MAX_DEPTH]Container_Frame,
	depth:        u32,
	pending_attr: i32,
	root_idx:     i32,
}

parser_init :: proc "contextless" (p: ^Resp_Parser, a: ^Resp_Arena) {
	p.arena = a
	p.state = .Read_Prefix
	p.prefix = 0
	p.line_len = 0
	p.bulk_rem = 0
	p.bulk_off = 0
	p.bulk_total = 0
	p.depth = 0
	p.pending_attr = -1
	p.root_idx = -1
}

parse_decimal_i64 :: proc "contextless" (s: []u8) -> (i64, bool) {
	if len(s) == 0 do return 0, false
	idx := 0
	neg := false
	if s[0] == '-' {
		neg = true
		idx = 1
	} else if s[0] == '+' {
		idx = 1
	}
	if idx >= len(s) do return 0, false
	acc: u64 = 0
	for i in idx..<len(s) {
		c := s[i]
		if c < '0' || c > '9' do return 0, false
		d := u64(c - '0')
		if acc > (0x7fffffffffffffff - d) / 10 do return 0, false
		acc = acc * 10 + d
	}
	if neg {
		return -i64(acc), true
	}
	return i64(acc), true
}

validate_bignum :: proc "contextless" (s: []u8) -> bool {
	if len(s) == 0 do return false
	idx := 0
	if s[0] == '-' || s[0] == '+' {
		idx = 1
	}
	if idx >= len(s) do return false
	for i in idx..<len(s) {
		if s[i] < '0' || s[i] > '9' do return false
	}
	return true
}

validate_double :: proc "contextless" (s: []u8) -> bool {
	if len(s) == 0 do return false
	if len(s) == 3 && s[0] == 'i' && s[1] == 'n' && s[2] == 'f' do return true
	if len(s) == 3 && s[0] == 'n' && s[1] == 'a' && s[2] == 'n' do return true
	if len(s) == 4 && s[0] == '-' && s[1] == 'i' && s[2] == 'n' && s[3] == 'f' do return true
	if len(s) == 4 && s[0] == '+' && s[1] == 'i' && s[2] == 'n' && s[3] == 'f' do return true

	has_digit := false
	has_dot := false
	has_exp := false
	i := 0
	if s[i] == '+' || s[i] == '-' {
		i += 1
	}
	for i < len(s) {
		c := s[i]
		if c >= '0' && c <= '9' {
			has_digit = true
		} else if c == '.' && !has_dot && !has_exp {
			has_dot = true
		} else if (c == 'e' || c == 'E') && has_digit && !has_exp {
			has_exp = true
			has_digit = false
			if i + 1 < len(s) && (s[i + 1] == '+' || s[i + 1] == '-') {
				i += 1
			}
		} else {
			return false
		}
		i += 1
	}
	return has_digit
}

attach_value :: proc "contextless" (p: ^Resp_Parser, node_idx: u32) -> bool {
	if p.pending_attr >= 0 {
		p.arena.nodes[node_idx].attr_node = p.pending_attr
		p.pending_attr = -1
	}

	cur := node_idx
	for {
		if p.depth == 0 {
			p.root_idx = i32(cur)
			p.state = .Done
			return true
		}
		top := &p.stack[p.depth - 1]
		parent := &p.arena.nodes[top.node_idx]
		p.arena.children[parent.child_off + top.filled] = cur
		top.filled += 1
		if top.filled < top.total {
			p.state = .Read_Prefix
			return true
		}
		// Completed top container
		completed_idx := top.node_idx
		was_attr := top.is_attr
		p.depth -= 1
		if was_attr {
			if p.pending_attr >= 0 do return false
			p.pending_attr = i32(completed_idx)
			p.state = .Read_Prefix
			return true
		}
		cur = completed_idx
	}
}

push_container :: proc "contextless" (p: ^Resp_Parser, kind: Resp_Kind, count: i64) -> bool {
	if count == -1 && kind == .Array {
		// RESP2 null array *-1
		idx, ok := make_null(p.arena)
		if !ok do return false
		return attach_value(p, idx)
	}
	if count < 0 || count > 2048 do return false
	if p.depth >= MAX_DEPTH do return false
	is_attr := (kind == .Attribute)
	if is_attr && p.pending_attr >= 0 do return false

	idx, ok := make_container(p.arena, kind, u32(count))
	if !ok do return false

	if !is_attr && p.pending_attr >= 0 {
		p.arena.nodes[idx].attr_node = p.pending_attr
		p.pending_attr = -1
	}

	total := u32(count)
	if kind == .Map || kind == .Attribute {
		total = u32(count) * 2
	}
	if total == 0 {
		if is_attr {
			p.pending_attr = i32(idx)
			p.state = .Read_Prefix
			return true
		}
		return attach_value(p, idx)
	}

	p.stack[p.depth] = Container_Frame{
		node_idx = idx,
		total    = total,
		filled   = 0,
		is_attr  = is_attr,
	}
	p.depth += 1
	p.state = .Read_Prefix
	return true
}

finish_line :: proc "contextless" (p: ^Resp_Parser) -> bool {
	line := p.line_buf[:p.line_len]
	switch p.prefix {
	case '+':
		idx, ok := make_simple(p.arena, .Simple_String, line)
		if !ok do return false
		return attach_value(p, idx)
	case '-':
		idx, ok := make_simple(p.arena, .Simple_Error, line)
		if !ok do return false
		return attach_value(p, idx)
	case ':':
		v, ok := parse_decimal_i64(line)
		if !ok do return false
		idx, ok2 := make_int(p.arena, v)
		if !ok2 do return false
		return attach_value(p, idx)
	case '_':
		if len(line) != 0 do return false
		idx, ok := make_null(p.arena)
		if !ok do return false
		return attach_value(p, idx)
	case '#':
		if len(line) != 1 do return false
		if line[0] != 't' && line[0] != 'f' do return false
		idx, ok := make_bool(p.arena, line[0] == 't')
		if !ok do return false
		return attach_value(p, idx)
	case ',':
		if !validate_double(line) do return false
		idx, ok := make_simple(p.arena, .Double, line)
		if !ok do return false
		return attach_value(p, idx)
	case '(':
		if !validate_bignum(line) do return false
		idx, ok := make_simple(p.arena, .Big_Number, line)
		if !ok do return false
		return attach_value(p, idx)
	case '$', '!', '=':
		blen, ok := parse_decimal_i64(line)
		if !ok do return false
		if blen == -1 && p.prefix == '$' {
			// RESP2 null bulk string $-1
			idx, ok2 := make_null(p.arena)
			if !ok2 do return false
			return attach_value(p, idx)
		}
		if blen < 0 || blen > 16384 do return false
		if p.prefix == '=' && blen < 4 do return false
		kind: Resp_Kind = .Bulk_String
		if p.prefix == '!' do kind = .Bulk_Error
		if p.prefix == '=' do kind = .Verbatim_String
		p.bulk_kind = kind
		p.bulk_total = u32(blen)
		p.bulk_rem = u32(blen)
		if p.arena.str_used + p.bulk_total > MAX_STR_BYTES do return false
		p.bulk_off = p.arena.str_used
		p.arena.str_used += p.bulk_total
		p.state = .Read_Bulk_CR if p.bulk_rem == 0 else .Read_Bulk_Data
		return true
	case '*':
		c, ok := parse_decimal_i64(line)
		if !ok do return false
		return push_container(p, .Array, c)
	case '%':
		c, ok := parse_decimal_i64(line)
		if !ok do return false
		return push_container(p, .Map, c)
	case '~':
		c, ok := parse_decimal_i64(line)
		if !ok do return false
		return push_container(p, .Set, c)
	case '|':
		c, ok := parse_decimal_i64(line)
		if !ok do return false
		return push_container(p, .Attribute, c)
	case '>':
		c, ok := parse_decimal_i64(line)
		if !ok do return false
		return push_container(p, .Push, c)
	}
	return false
}

finish_bulk :: proc "contextless" (p: ^Resp_Parser) -> bool {
	if p.bulk_kind == .Verbatim_String {
		if p.bulk_total < 4 do return false
		if p.arena.str_buf[p.bulk_off + 3] != ':' do return false
		idx, ok := arena_alloc_node(p.arena, .Verbatim_String)
		if !ok do return false
		n := &p.arena.nodes[idx]
		n.verb_enc[0] = p.arena.str_buf[p.bulk_off + 0]
		n.verb_enc[1] = p.arena.str_buf[p.bulk_off + 1]
		n.verb_enc[2] = p.arena.str_buf[p.bulk_off + 2]
		n.str_off = p.bulk_off + 4
		n.str_len = p.bulk_total - 4
		return attach_value(p, idx)
	}
	idx, ok := arena_alloc_node(p.arena, p.bulk_kind)
	if !ok do return false
	p.arena.nodes[idx].str_off = p.bulk_off
	p.arena.nodes[idx].str_len = p.bulk_total
	return attach_value(p, idx)
}

parser_feed :: proc "contextless" (p: ^Resp_Parser, chunk: []u8) -> (Parse_Status, int) {
	if p.state == .Done do return .Complete, 0
	if p.state == .Error do return .Failed, 0

	i := 0
	for i < len(chunk) {
		switch p.state {
		case .Read_Prefix:
			b := chunk[i]
			i += 1
			switch b {
			case '+', '-', ':', '$', '*', '_', '#', ',', '(', '!', '=', '%', '~', '|', '>':
				p.prefix = b
				p.line_len = 0
				p.state = .Read_Line
			case:
				p.state = .Error
				return .Failed, i
			}
		case .Read_Line:
			b := chunk[i]
			i += 1
			if b == '\r' {
				p.state = .Read_Line_LF
			} else if b == '\n' {
				p.state = .Error
				return .Failed, i
			} else {
				if p.line_len >= MAX_LINE_BUF {
					p.state = .Error
					return .Failed, i
				}
				p.line_buf[p.line_len] = b
				p.line_len += 1
			}
		case .Read_Line_LF:
			b := chunk[i]
			i += 1
			if b != '\n' {
				p.state = .Error
				return .Failed, i
			}
			if !finish_line(p) {
				p.state = .Error
				return .Failed, i
			}
			if p.state == .Done {
				return .Complete, i
			}
		case .Read_Bulk_Data:
			avail := u32(len(chunk) - i)
			take := avail if avail < p.bulk_rem else p.bulk_rem
			dst := p.bulk_off + (p.bulk_total - p.bulk_rem)
			for k in 0..<take {
				p.arena.str_buf[dst + k] = chunk[i + int(k)]
			}
			i += int(take)
			p.bulk_rem -= take
			if p.bulk_rem == 0 {
				p.state = .Read_Bulk_CR
			}
		case .Read_Bulk_CR:
			b := chunk[i]
			i += 1
			if b != '\r' {
				p.state = .Error
				return .Failed, i
			}
			p.state = .Read_Bulk_LF
		case .Read_Bulk_LF:
			b := chunk[i]
			i += 1
			if b != '\n' {
				p.state = .Error
				return .Failed, i
			}
			if !finish_bulk(p) {
				p.state = .Error
				return .Failed, i
			}
			if p.state == .Done {
				return .Complete, i
			}
		case .Done:
			return .Complete, i
		case .Error:
			return .Failed, i
		}
	}
	return .Need_More, i
}
