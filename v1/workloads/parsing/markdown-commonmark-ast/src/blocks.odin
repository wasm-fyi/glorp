package main

// CommonMark Phase 1: Line-by-line Block Container & Leaf Parser.

BlockParser :: struct {
	arena: ^DocArena,
	doc_id: i32,
	tip: i32,
	old_tip: i32,
	last_matched: i32,
	blank: bool,
	offset: i32,
	column: i32,
	first_nonspace: i32,
	first_nonspace_col: i32,
	indent: i32,
	indented: bool,
}

can_contain :: proc "contextless" (parent_kind, child_kind: NodeKind) -> bool {
	if parent_kind == .Document || parent_kind == .BlockQuote || parent_kind == .ListItem {
		return child_kind != .ListItem
	}
	if parent_kind == .List {
		return child_kind == .ListItem
	}
	return false
}

accepts_lines :: proc "contextless" (k: NodeKind) -> bool {
	return k == .Paragraph || k == .CodeBlock
}

find_next_nonspace :: proc "contextless" (bp: ^BlockParser, line: []u8) {
	i := bp.offset
	col := bp.column
	n := i32(len(line))
	for i < n {
		c := line[i]
		if c == ' ' {
			i += 1
			col += 1
		} else if c == '\t' {
			i += 1
			col += 4 - (col % 4)
		} else {
			break
		}
	}
	bp.blank = (i >= n) || (line[i] == '\n') || (line[i] == '\r')
	bp.first_nonspace = i
	bp.first_nonspace_col = col
	bp.indent = col - bp.column
	bp.indented = bp.indent >= 4
}

advance_offset :: proc "contextless" (bp: ^BlockParser, line: []u8, count: i32, columns: bool) {
	i := bp.offset
	col := bp.column
	rem := count
	n := i32(len(line))
	for rem > 0 && i < n {
		c := line[i]
		if c == '\t' {
			chars_to_tab := 4 - (col % 4)
			if columns {
				if rem < chars_to_tab {
					col += rem
					rem = 0
					break
				}
				rem -= chars_to_tab
			} else {
				rem -= 1
			}
			col += chars_to_tab
			i += 1
		} else {
			i += 1
			col += 1
			rem -= 1
		}
	}
	bp.offset = i
	bp.column = col
}

finalize_block :: proc "contextless" (bp: ^BlockParser, b_id: i32) {
	b := &bp.arena.nodes[b_id]
	if !b.open {
		return
	}
	b.open = false
	if b.kind == .List {
		// CommonMark: list is loose if any direct item has blank line between items or inside item
		loose := false
		item := b.first_child
		for item >= 0 {
			if bp.arena.nodes[item].flags != 0 {
				loose = true
			}
			sub := bp.arena.nodes[item].first_child
			for sub >= 0 {
				nxt := bp.arena.nodes[sub].next_sibling
				if nxt >= 0 && ends_with_blank_line(bp.arena, sub) {
					loose = true
				}
				sub = nxt
			}
			item = bp.arena.nodes[item].next_sibling
		}
		b.flags = loose ? 0 : 1 // 1 = tight
	}
	if b_id == bp.tip {
		bp.tip = b.parent
	}
}

ends_with_blank_line :: proc "contextless" (a: ^DocArena, n_id: i32) -> bool {
	cur := n_id
	for cur >= 0 {
		if a.nodes[cur].is_last_line_blank {
			return true
		}
		k := a.nodes[cur].kind
		if k == .List || k == .ListItem {
			cur = a.nodes[cur].last_child
		} else {
			break
		}
	}
	return false
}

close_unmatched_blocks :: proc "contextless" (bp: ^BlockParser) {
	if bp.old_tip == bp.last_matched {
		return
	}
	cur := bp.old_tip
	for cur != bp.last_matched && cur >= 0 {
		parent := bp.arena.nodes[cur].parent
		finalize_block(bp, cur)
		cur = parent
	}
	bp.old_tip = bp.last_matched
	bp.tip = bp.last_matched
}

add_child_block :: proc "contextless" (bp: ^BlockParser, kind: NodeKind, offset: i32) -> i32 {
	for !can_contain(bp.arena.nodes[bp.tip].kind, kind) {
		finalize_block(bp, bp.tip)
	}
	c := new_node(bp.arena, kind)
	if c < 0 {
		return -1
	}
	append_child(bp.arena, bp.tip, c)
	bp.tip = c
	return c
}

is_thematic_break :: proc "contextless" (line: []u8, pos: i32) -> bool {
	n := i32(len(line))
	if pos >= n {
		return false
	}
	ch := line[pos]
	if ch != '*' && ch != '-' && ch != '_' {
		return false
	}
	cnt := 0
	for i := pos; i < n; i += 1 {
		c := line[i]
		if c == ch {
			cnt += 1
		} else if c != ' ' && c != '\t' && c != '\r' && c != '\n' {
			return false
		}
	}
	return cnt >= 3
}

parse_atx_heading :: proc "contextless" (line: []u8, pos: i32) -> (level: u16, content_start: i32, content_end: i32, ok: bool) {
	n := i32(len(line))
	i := pos
	lvl: u16 = 0
	for i < n && line[i] == '#' && lvl < 7 {
		lvl += 1
		i += 1
	}
	if lvl == 0 || lvl > 6 {
		return 0, 0, 0, false
	}
	if i < n && line[i] != ' ' && line[i] != '\t' && line[i] != '\r' && line[i] != '\n' {
		return 0, 0, 0, false
	}
	for i < n && (line[i] == ' ' || line[i] == '\t') {
		i += 1
	}
	end := n
	for end > i && (line[end - 1] == '\n' || line[end - 1] == '\r' || line[end - 1] == ' ' || line[end - 1] == '\t') {
		end -= 1
	}
	// Optional closing sequence of #s preceded by space/tab
	k := end
	for k > i && line[k - 1] == '#' {
		k -= 1
	}
	if k < end && (k == i || line[k - 1] == ' ' || line[k - 1] == '\t') {
		end = k
		for end > i && (line[end - 1] == ' ' || line[end - 1] == '\t') {
			end -= 1
		}
	}
	return lvl, i, end, true
}

parse_setext_underline :: proc "contextless" (line: []u8, pos: i32) -> u16 {
	n := i32(len(line))
	if pos >= n {
		return 0
	}
	ch := line[pos]
	if ch != '=' && ch != '-' {
		return 0
	}
	i := pos
	for i < n && line[i] == ch {
		i += 1
	}
	for i < n {
		c := line[i]
		if c != ' ' && c != '\t' && c != '\r' && c != '\n' {
			return 0
		}
		i += 1
	}
	return ch == '=' ? 1 : 2
}

parse_code_fence_open :: proc "contextless" (line: []u8, pos: i32) -> (fence_ch: u8, fence_len: u16, info_start: i32, info_end: i32, ok: bool) {
	n := i32(len(line))
	if pos >= n {
		return 0, 0, 0, 0, false
	}
	ch := line[pos]
	if ch != '`' && ch != '~' {
		return 0, 0, 0, 0, false
	}
	i := pos
	flen: u16 = 0
	for i < n && line[i] == ch {
		flen += 1
		i += 1
	}
	if flen < 3 {
		return 0, 0, 0, 0, false
	}
	istart := i
	iend := n
	for iend > istart && (line[iend - 1] == '\n' || line[iend - 1] == '\r' || line[iend - 1] == ' ' || line[iend - 1] == '\t') {
		iend -= 1
	}
	for istart < iend && (line[istart] == ' ' || line[istart] == '\t') {
		istart += 1
	}
	if ch == '`' {
		for k := istart; k < iend; k += 1 {
			if line[k] == '`' {
				return 0, 0, 0, 0, false
			}
		}
	}
	return ch, flen, istart, iend, true
}

parse_list_marker :: proc "contextless" (bp: ^BlockParser, line: []u8) -> (ordered: bool, start: u16, delim: u8, pad: i32, ok: bool) {
	pos := bp.first_nonspace
	n := i32(len(line))
	if pos >= n {
		return false, 0, 0, 0, false
	}
	c := line[pos]
	marker_len: i32 = 0
	if c == '-' || c == '+' || c == '*' {
		marker_len = 1
		delim = c
		ordered = false
	} else if c >= '0' && c <= '9' {
		k := pos
		val: u32 = 0
		digits := 0
		for k < n && line[k] >= '0' && line[k] <= '9' && digits < 9 {
			val = val * 10 + u32(line[k] - '0')
			k += 1
			digits += 1
		}
		if k < n && (line[k] == '.' || line[k] == ')') {
			delim = line[k]
			marker_len = k - pos + 1
			ordered = true
			start = u16(val & 0xFFFF)
		} else {
			return false, 0, 0, 0, false
		}
	} else {
		return false, 0, 0, 0, false
	}

	after := pos + marker_len
	if after < n && line[after] != ' ' && line[after] != '\t' && line[after] != '\r' && line[after] != '\n' {
		return false, 0, 0, 0, false
	}

	// Count spaces after marker
	spaces: i32 = 0
	col := bp.first_nonspace_col + marker_len
	k := after
	for k < n {
		if line[k] == ' ' {
			spaces += 1
			col += 1
			k += 1
		} else if line[k] == '\t' {
			sp := 4 - (col % 4)
			spaces += sp
			col += sp
			k += 1
		} else {
			break
		}
	}
	blank_after := (k >= n) || (line[k] == '\r') || (line[k] == '\n')
	if blank_after {
		pad = marker_len + 1
	} else if spaces >= 5 {
		pad = marker_len + 1
	} else {
		pad = marker_len + spaces
	}
	return ordered, start, delim, pad, true
}

incorporate_line :: proc "contextless" (bp: ^BlockParser, line: []u8) {
	all_matched := true
	bp.offset = 0
	bp.column = 0
	bp.blank = false
	bp.old_tip = bp.tip

	// Walk open container chain from document root downward
	// Gather chain from tip up to doc_id
	chain: [MAX_OPEN]i32
	clen := 0
	cur := bp.tip
	for cur >= 0 && clen < MAX_OPEN {
		chain[clen] = cur
		clen += 1
		cur = bp.arena.nodes[cur].parent
	}

	container := bp.doc_id
	for idx := clen - 2; idx >= 0; idx -= 1 {
		b_id := chain[idx]
		b := &bp.arena.nodes[b_id]
		find_next_nonspace(bp, line)
		if b.kind == .BlockQuote {
			if !bp.indented && bp.first_nonspace < i32(len(line)) && line[bp.first_nonspace] == '>' {
				advance_offset(bp, line, bp.indent + 1, true)
				if bp.offset < i32(len(line)) && (line[bp.offset] == ' ' || line[bp.offset] == '\t') {
					advance_offset(bp, line, 1, true)
				}
			} else {
				all_matched = false
				break
			}
		} else if b.kind == .ListItem {
			if bp.indent >= b.list_padding {
				advance_offset(bp, line, b.list_padding, true)
			} else if bp.blank {
				advance_offset(bp, line, bp.first_nonspace - bp.offset, false)
			} else {
				all_matched = false
				break
			}
		} else if b.kind == .CodeBlock {
			if b.flags == 0 {
				// Indented code block
				if bp.indent >= 4 {
					advance_offset(bp, line, 4, true)
				} else if bp.blank {
					advance_offset(bp, line, bp.first_nonspace - bp.offset, false)
				} else {
					all_matched = false
					break
				}
			} else {
				// Fenced code block: check closing fence
				if !bp.indented && bp.first_nonspace < i32(len(line)) && line[bp.first_nonspace] == b.fence_char {
					k := bp.first_nonspace
					flen: u16 = 0
					for k < i32(len(line)) && line[k] == b.fence_char {
						flen += 1
						k += 1
					}
					only_ws := true
					for k < i32(len(line)) {
						if line[k] != ' ' && line[k] != '\t' && line[k] != '\r' && line[k] != '\n' {
							only_ws = false
							break
						}
						k += 1
					}
					if flen >= b.level && only_ws {
						finalize_block(bp, b_id)
						return
					}
				}
				// Strip up to fence_offset leading spaces
				to_skip := b.fence_offset
				for to_skip > 0 && bp.offset < i32(len(line)) && (line[bp.offset] == ' ' || line[bp.offset] == '\t') {
					advance_offset(bp, line, 1, true)
					to_skip -= 1
				}
			}
		} else if b.kind == .Heading {
			all_matched = false
			break
		} else if b.kind == .Paragraph {
			if bp.blank {
				all_matched = false
				break
			}
		}
		container = b_id
	}

	bp.last_matched = container
	if !all_matched {
		// Step back; tip remains old_tip until close_unmatched_blocks runs
	}

	// Phase 1b: open new blocks
	for {
		ckind := bp.arena.nodes[container].kind
		if ckind == .CodeBlock || ckind == .Heading || ckind == .ThematicBreak {
			break
		}
		find_next_nonspace(bp, line)
		if bp.blank {
			break
		}
		if !bp.indented && bp.first_nonspace < i32(len(line)) {
			ch := line[bp.first_nonspace]
			if ch == '>' {
				advance_offset(bp, line, bp.indent + 1, true)
				if bp.offset < i32(len(line)) && (line[bp.offset] == ' ' || line[bp.offset] == '\t') {
					advance_offset(bp, line, 1, true)
				}
				close_unmatched_blocks(bp)
				container = add_child_block(bp, .BlockQuote, bp.offset)
				continue
			}
			if lvl, cs, ce, ok := parse_atx_heading(line, bp.first_nonspace); ok {
				close_unmatched_blocks(bp)
				container = add_child_block(bp, .Heading, bp.offset)
				bp.arena.nodes[container].level = lvl
				bp.arena.nodes[container].flags = 1 // ATX
				if ce > cs {
					append_text_bytes(bp.arena, container, line[cs:ce])
				}
				finalize_block(bp, container)
				return
			}
			if fch, flen, is_, ie, ok := parse_code_fence_open(line, bp.first_nonspace); ok {
				close_unmatched_blocks(bp)
				container = add_child_block(bp, .CodeBlock, bp.offset)
				bp.arena.nodes[container].flags = 1 // fenced
				bp.arena.nodes[container].fence_char = fch
				bp.arena.nodes[container].level = flen
				bp.arena.nodes[container].fence_offset = bp.indent
				if ie > is_ {
					bp.arena.nodes[container].aux_hash = fnv32_bytes(line[is_:ie])
				}
				return
			}
			// Setext heading underline (only when an open paragraph matches)
			if bp.arena.nodes[bp.tip].kind == .Paragraph && all_matched {
				slvl := parse_setext_underline(line, bp.first_nonspace)
				if slvl > 0 {
					bp.arena.nodes[bp.tip].kind = .Heading
					bp.arena.nodes[bp.tip].level = slvl
					bp.arena.nodes[bp.tip].flags = 2 // Setext
					finalize_block(bp, bp.tip)
					return
				}
			}
			if is_thematic_break(line, bp.first_nonspace) {
				close_unmatched_blocks(bp)
				tb := add_child_block(bp, .ThematicBreak, bp.offset)
				finalize_block(bp, tb)
				return
			}
			if ord, start, delim, pad, ok := parse_list_marker(bp, line); ok {
				// Cannot interrupt paragraph with non-1 ordered list or empty list item
				if bp.arena.nodes[bp.tip].kind == .Paragraph && (ord && start != 1) {
					break
				}
				close_unmatched_blocks(bp)
				advance_offset(bp, line, bp.first_nonspace - bp.offset, false)
				advance_offset(bp, line, pad, true)
				if bp.arena.nodes[container].kind != .List ||
				   (bp.arena.nodes[container].flags == 2) != ord ||
				   bp.arena.nodes[container].list_delim != delim {
					container = add_child_block(bp, .List, bp.offset)
					bp.arena.nodes[container].flags = ord ? 2 : 0
					bp.arena.nodes[container].level = start
					bp.arena.nodes[container].list_delim = delim
				}
				item := add_child_block(bp, .ListItem, bp.offset)
				bp.arena.nodes[item].list_padding = bp.indent + pad
				container = item
				continue
			}
		}

		if bp.indented && bp.arena.nodes[bp.tip].kind != .Paragraph && !bp.blank {
			advance_offset(bp, line, 4, true)
			close_unmatched_blocks(bp)
			container = add_child_block(bp, .CodeBlock, bp.offset)
			bp.arena.nodes[container].flags = 0 // indented
			break
		}
		break
	}

	// Phase 1c: add line content to tip or start new paragraph
	find_next_nonspace(bp, line)
	if all_matched && !bp.blank && bp.arena.nodes[bp.tip].kind == .Paragraph {
		// Lazy or normal paragraph continuation
		append_text_byte(bp.arena, bp.tip, '\n')
		append_text_bytes(bp.arena, bp.tip, line[bp.first_nonspace:])
		return
	}

	close_unmatched_blocks(bp)

	if bp.blank {
		if bp.tip >= 0 {
			bp.arena.nodes[bp.tip].is_last_line_blank = true
			if bp.arena.nodes[bp.tip].kind == .ListItem && bp.arena.nodes[bp.tip].first_child >= 0 {
				bp.arena.nodes[bp.tip].flags = 1 // mark blank line inside item
			}
		}
		if accepts_lines(bp.arena.nodes[bp.tip].kind) {
			if bp.arena.nodes[bp.tip].kind == .CodeBlock {
				append_text_byte(bp.arena, bp.tip, '\n')
			}
		}
		return
	}

	if bp.arena.nodes[bp.tip].kind == .CodeBlock {
		if bp.arena.nodes[bp.tip].text_len > 0 {
			append_text_byte(bp.arena, bp.tip, '\n')
		}
		if bp.offset < i32(len(line)) {
			append_text_bytes(bp.arena, bp.tip, line[bp.offset:])
		}
		return
	}

	// Start new paragraph
	p := add_child_block(bp, .Paragraph, bp.offset)
	if p >= 0 && bp.first_nonspace < i32(len(line)) {
		append_text_bytes(bp.arena, p, line[bp.first_nonspace:])
	}
}

parse_blocks :: proc "contextless" (a: ^DocArena, src: []u8) -> i32 {
	arena_reset(a)
	doc := new_node(a, .Document)
	bp := BlockParser{
		arena = a,
		doc_id = doc,
		tip = doc,
		old_tip = doc,
	}

	n := i32(len(src))
	line_start: i32 = 0
	for i: i32 = 0; i <= n; i += 1 {
		if i == n || src[i] == '\n' {
			line_end := i
			if line_end > line_start && src[line_end - 1] == '\r' {
				line_end -= 1
			}
			incorporate_line(&bp, src[line_start:line_end])
			line_start = i + 1
		}
	}

	for bp.tip >= 0 {
		finalize_block(&bp, bp.tip)
	}
	return doc
}
