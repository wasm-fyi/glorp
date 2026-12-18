package main

// CommonMark Phase 2: Inline Parser with Doubly-Linked Emphasis Delimiter Stack
// and Bracket Stack for Links/Images.

DelimNode :: struct {
	ch: u8,
	count: u8,
	orig_count: u8,
	can_open: bool,
	can_close: bool,
	active: bool,
	text_node: i32,
	prev: i32,
	next: i32,
}

BracketNode :: struct {
	is_image: bool,
	active: bool,
	text_node: i32,
	delim_tail: i32,
	prev: i32,
}

InlineCtx :: struct {
	arena: ^DocArena,
	delims: [MAX_DELIMS]DelimNode,
	delim_count: i32,
	delim_head: i32,
	delim_tail: i32,
	brackets: [MAX_BRACKETS]BracketNode,
	bracket_count: i32,
	bracket_top: i32,
}

g_inline: InlineCtx

is_ascii_ws :: proc "contextless" (c: u8) -> bool {
	return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\f'
}

is_ascii_punct :: proc "contextless" (c: u8) -> bool {
	return (c >= '!' && c <= '/') || (c >= ':' && c <= '@') || (c >= '[' && c <= '`') || (c >= '{' && c <= '~')
}

push_delim :: proc "contextless" (ctx: ^InlineCtx, ch, cnt: u8, can_open, can_close: bool, text_node: i32) {
	if ctx.delim_count >= MAX_DELIMS {
		return
	}
	id := ctx.delim_count
	ctx.delim_count += 1
	ctx.delims[id] = DelimNode{
		ch = ch,
		count = cnt,
		orig_count = cnt,
		can_open = can_open,
		can_close = can_close,
		active = true,
		text_node = text_node,
		prev = ctx.delim_tail,
		next = -1,
	}
	if ctx.delim_tail >= 0 {
		ctx.delims[ctx.delim_tail].next = id
	} else {
		ctx.delim_head = id
	}
	ctx.delim_tail = id
}

remove_delim :: proc "contextless" (ctx: ^InlineCtx, id: i32) {
	d := &ctx.delims[id]
	if d.prev >= 0 {
		ctx.delims[d.prev].next = d.next
	} else {
		ctx.delim_head = d.next
	}
	if d.next >= 0 {
		ctx.delims[d.next].prev = d.prev
	} else {
		ctx.delim_tail = d.prev
	}
	d.active = false
}

// CommonMark §6.2 process_emphasis algorithm over doubly-linked delimiter stack
process_emphasis :: proc "contextless" (ctx: ^InlineCtx, stack_bottom: i32) {
	ob: [6]i32
	for i := 0; i < 6; i += 1 {
		ob[i] = stack_bottom
	}

	closer := stack_bottom >= 0 ? ctx.delims[stack_bottom].next : ctx.delim_head
	for closer >= 0 {
		if !ctx.delims[closer].can_close || !ctx.delims[closer].active {
			closer = ctx.delims[closer].next
			continue
		}

		// Search backward for matching opener
		c_ch := ctx.delims[closer].ch
		slot := (c_ch == '_' ? 3 : 0) + int(ctx.delims[closer].orig_count % 3)
		opener := ctx.delims[closer].prev
		found := false
		for opener >= 0 && opener != stack_bottom && opener != ob[slot] {
			od := &ctx.delims[opener]
			cd := &ctx.delims[closer]
			if od.active && od.can_open && od.ch == cd.ch {
				// Rule of 3 check (CommonMark §6.2 rule 9/10)
				if !(od.can_close || cd.can_open) ||
				   ((od.orig_count + cd.orig_count) % 3 != 0) ||
				   (od.orig_count % 3 == 0 && cd.orig_count % 3 == 0) {
					found = true
					break
				}
			}
			opener = od.prev
		}

		if !found {
			ob[slot] = ctx.delims[closer].prev
			if !ctx.delims[closer].can_open {
				nxt := ctx.delims[closer].next
				remove_delim(ctx, closer)
				closer = nxt
			} else {
				closer = ctx.delims[closer].next
			}
			continue
		}

		// Match found between opener and closer!
		od := &ctx.delims[opener]
		cd := &ctx.delims[closer]
		use_delims: u8 = (od.count >= 2 && cd.count >= 2) ? 2 : 1
		od.count -= use_delims
		cd.count -= use_delims

		o_txt := &ctx.arena.nodes[od.text_node]
		c_txt := &ctx.arena.nodes[cd.text_node]
		o_txt.text_len -= i32(use_delims)
		c_txt.text_start += i32(use_delims)
		c_txt.text_len -= i32(use_delims)

		// Remove delimiters strictly between opener and closer from stack
		mid := od.next
		for mid >= 0 && mid != closer {
			nxt_mid := ctx.delims[mid].next
			remove_delim(ctx, mid)
			mid = nxt_mid
		}

		// Wrap AST nodes strictly between o_txt and c_txt in Emph or Strong
		first_inner := o_txt.next_sibling
		last_inner := c_txt.prev_sibling
		if first_inner >= 0 && last_inner >= 0 && first_inner != cd.text_node {
			wrap_kind := use_delims == 2 ? NodeKind.Strong : NodeKind.Emph
			wrap_range(ctx.arena, first_inner, last_inner, wrap_kind)
		}

		if od.count == 0 {
			unlink_node(ctx.arena, od.text_node)
			remove_delim(ctx, opener)
		}
		if cd.count == 0 {
			nxt := cd.next
			unlink_node(ctx.arena, cd.text_node)
			remove_delim(ctx, closer)
			closer = nxt
		}
	}

	// Remove remaining delimiters above stack_bottom
	cur := stack_bottom >= 0 ? ctx.delims[stack_bottom].next : ctx.delim_head
	for cur >= 0 {
		nxt := ctx.delims[cur].next
		remove_delim(ctx, cur)
		cur = nxt
	}
}

add_inline_text :: proc "contextless" (ctx: ^InlineCtx, parent_id: i32, data: []u8) -> i32 {
	tn := new_node(ctx.arena, .Text)
	if tn < 0 {
		return -1
	}
	append_text_bytes(ctx.arena, tn, data)
	append_child(ctx.arena, parent_id, tn)
	return tn
}

parse_inlines_for_block :: proc "contextless" (ctx: ^InlineCtx, block_id: i32) {
	b := &ctx.arena.nodes[block_id]
	if b.text_len <= 0 {
		return
	}
	src_start := b.text_start
	src_len := b.text_len
	// Detach raw text range from block (children will hold parsed inline nodes)
	b.text_len = 0

	ctx.delim_count = 0
	ctx.delim_head = -1
	ctx.delim_tail = -1
	ctx.bracket_count = 0
	ctx.bracket_top = -1

	src := ctx.arena.text_buf[src_start : src_start + src_len]
	n := i32(len(src))
	i: i32 = 0
	txt_run_start: i32 = 0

	flush_text :: proc "contextless" (ctx: ^InlineCtx, block_id: i32, src: []u8, start, end: i32) {
		if end > start {
			add_inline_text(ctx, block_id, src[start:end])
		}
	}

	for i < n {
		c := src[i]
		switch c {
		case '\\':
			flush_text(ctx, block_id, src, txt_run_start, i)
			if i + 1 < n && src[i + 1] == '\n' {
				hb := new_node(ctx.arena, .HardBreak)
				append_child(ctx.arena, block_id, hb)
				i += 2
			} else if i + 1 < n && is_ascii_punct(src[i + 1]) {
				add_inline_text(ctx, block_id, src[i + 1 : i + 2])
				i += 2
			} else {
				add_inline_text(ctx, block_id, src[i : i + 1])
				i += 1
			}
			txt_run_start = i

		case '\n':
			// Check for 2+ trailing spaces -> HardBreak
			k := i
			sp := 0
			for k > txt_run_start && src[k - 1] == ' ' {
				sp += 1
				k -= 1
			}
			flush_text(ctx, block_id, src, txt_run_start, k)
			br := new_node(ctx.arena, sp >= 2 ? NodeKind.HardBreak : NodeKind.SoftBreak)
			append_child(ctx.arena, block_id, br)
			i += 1
			for i < n && (src[i] == ' ' || src[i] == '\t') {
				i += 1
			}
			txt_run_start = i

		case '`':
			flush_text(ctx, block_id, src, txt_run_start, i)
			tick_len := 0
			j := i
			for j < n && src[j] == '`' {
				tick_len += 1
				j += 1
			}
			// Find matching closing backtick run of exact length
			k := j
			matched := false
			close_start: i32 = 0
			for k < n {
				if src[k] == '`' {
					c_start := k
					clen := 0
					for k < n && src[k] == '`' {
						clen += 1
						k += 1
					}
					if clen == tick_len {
						matched = true
						close_start = c_start
						break
					}
				} else {
					k += 1
				}
			}
			if matched {
				cs := new_node(ctx.arena, .CodeSpan)
				if close_start > j {
					append_text_bytes(ctx.arena, cs, src[j:close_start])
				}
				append_child(ctx.arena, block_id, cs)
				i = k
			} else {
				add_inline_text(ctx, block_id, src[i:j])
				i = j
			}
			txt_run_start = i

		case '*', '_':
			flush_text(ctx, block_id, src, txt_run_start, i)
			before: u8 = i > 0 ? src[i - 1] : ' '
			j := i
			for j < n && src[j] == c {
				j += 1
			}
			after: u8 = j < n ? src[j] : ' '
			cnt := u8(min(j - i, 255))

			left_flanking := !is_ascii_ws(after) && (!is_ascii_punct(after) || is_ascii_ws(before) || is_ascii_punct(before))
			right_flanking := !is_ascii_ws(before) && (!is_ascii_punct(before) || is_ascii_ws(after) || is_ascii_punct(after))

			can_open := false
			can_close := false
			if c == '_' {
				can_open = left_flanking && (!right_flanking || is_ascii_punct(before))
				can_close = right_flanking && (!left_flanking || is_ascii_punct(after))
			} else {
				can_open = left_flanking
				can_close = right_flanking
			}

			tn := add_inline_text(ctx, block_id, src[i:j])
			if can_open || can_close {
				push_delim(ctx, c, cnt, can_open, can_close, tn)
			}
			i = j
			txt_run_start = i

		case '[':
			flush_text(ctx, block_id, src, txt_run_start, i)
			tn := add_inline_text(ctx, block_id, src[i : i + 1])
			if ctx.bracket_count < MAX_BRACKETS {
				bid := ctx.bracket_count
				ctx.bracket_count += 1
				ctx.brackets[bid] = BracketNode{
					is_image = false,
					active = true,
					text_node = tn,
					delim_tail = ctx.delim_tail,
					prev = ctx.bracket_top,
				}
				ctx.bracket_top = bid
			}
			i += 1
			txt_run_start = i

		case '!':
			if i + 1 < n && src[i + 1] == '[' {
				flush_text(ctx, block_id, src, txt_run_start, i)
				tn := add_inline_text(ctx, block_id, src[i : i + 2])
				if ctx.bracket_count < MAX_BRACKETS {
					bid := ctx.bracket_count
					ctx.bracket_count += 1
					ctx.brackets[bid] = BracketNode{
						is_image = true,
						active = true,
						text_node = tn,
						delim_tail = ctx.delim_tail,
						prev = ctx.bracket_top,
					}
					ctx.bracket_top = bid
				}
				i += 2
				txt_run_start = i
			} else {
				i += 1
			}

		case ']':
			flush_text(ctx, block_id, src, txt_run_start, i)
			if ctx.bracket_top >= 0 {
				opener_id := ctx.bracket_top
				br := &ctx.brackets[opener_id]
				ctx.bracket_top = br.prev
				if br.active && i + 1 < n && src[i + 1] == '(' {
					// Parse inline link destination `(url)`
					k := i + 2
					depth := 1
					for k < n && depth > 0 && src[k] != '\n' {
						if src[k] == '(' {
							depth += 1
						} else if src[k] == ')' {
							depth -= 1
							if depth == 0 {
								break
							}
						}
						k += 1
					}
					if depth == 0 {
						process_emphasis(ctx, br.delim_tail)
						o_tn := br.text_node
						first_in := ctx.arena.nodes[o_tn].next_sibling
						last_in := ctx.arena.nodes[block_id].last_child
						lkind := br.is_image ? NodeKind.Image : NodeKind.Link
						link_id: i32 = -1
						if first_in >= 0 && last_in >= 0 && o_tn != last_in {
							link_id = wrap_range(ctx.arena, first_in, last_in, lkind)
						} else {
							link_id = new_node(ctx.arena, lkind)
							append_child(ctx.arena, block_id, link_id)
						}
						if link_id >= 0 && k > i + 2 {
							ctx.arena.nodes[link_id].aux_hash = fnv32_bytes(src[i + 2 : k])
						}
						unlink_node(ctx.arena, o_tn)
						if !br.is_image {
							// Deactivate enclosing '[' brackets so links don't nest
							anc := ctx.bracket_top
							for anc >= 0 {
								if !ctx.brackets[anc].is_image {
									ctx.brackets[anc].active = false
								}
								anc = ctx.brackets[anc].prev
							}
						}
						i = k + 1
						txt_run_start = i
						continue
					}
				}
			}
			add_inline_text(ctx, block_id, src[i : i + 1])
			i += 1
			txt_run_start = i

		case:
			i += 1
		}
	}

	flush_text(ctx, block_id, src, txt_run_start, n)
	process_emphasis(ctx, -1)
}

parse_all_inlines :: proc "contextless" (a: ^DocArena) {
	g_inline.arena = a
	// Iterate over current node_count (inline parser appends new nodes after node_count)
	initial_count := a.node_count
	for id: i32 = 0; id < initial_count; id += 1 {
		k := a.nodes[id].kind
		if k == .Paragraph || k == .Heading {
			parse_inlines_for_block(&g_inline, id)
		}
	}
}
