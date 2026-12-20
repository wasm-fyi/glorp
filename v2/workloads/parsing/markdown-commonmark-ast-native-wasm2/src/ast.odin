package main

MAX_NODES :: 4096
MAX_TEXT  :: 16384
MAX_OPEN  :: 64
MAX_DELIMS :: 512
MAX_BRACKETS :: 128

NodeKind :: enum u8 {
	Document = 1,
	BlockQuote,
	List,
	ListItem,
	CodeBlock,
	Heading,
	Paragraph,
	ThematicBreak,
	Text,
	CodeSpan,
	Emph,
	Strong,
	Link,
	Image,
	SoftBreak,
	HardBreak,
}

Node :: struct {
	kind: NodeKind,
	flags: u8,       // tight/ordered/fenced/etc.
	level: u16,      // heading level, list start, fence len, or delimiter char
	text_start: i32, // offset in g_text
	text_len: i32,
	aux_hash: u32,
	parent: i32,
	first_child: i32,
	last_child: i32,
	prev_sibling: i32,
	next_sibling: i32,
	// Block-phase state:
	open: bool,
	is_last_line_blank: bool,
	list_delim: u8,
	list_padding: i32,
	fence_char: u8,
	fence_offset: i32,
}

DocArena :: struct {
	nodes: [MAX_NODES]Node,
	node_count: i32,
	text_buf: [MAX_TEXT]u8,
	text_len: i32,
}

g_arena: DocArena

arena_reset :: proc "contextless" (a: ^DocArena) {
	a.node_count = 0
	a.text_len = 0
}

new_node :: proc "contextless" (a: ^DocArena, kind: NodeKind) -> i32 {
	if a.node_count >= MAX_NODES {
		return -1
	}
	id := a.node_count
	a.node_count += 1
	a.nodes[id] = Node{
		kind = kind,
		parent = -1,
		first_child = -1,
		last_child = -1,
		prev_sibling = -1,
		next_sibling = -1,
		open = true,
	}
	return id
}

append_child :: proc "contextless" (a: ^DocArena, parent_id, child_id: i32) {
	if parent_id < 0 || child_id < 0 {
		return
	}
	p := &a.nodes[parent_id]
	c := &a.nodes[child_id]
	c.parent = parent_id
	c.prev_sibling = p.last_child
	c.next_sibling = -1
	if p.last_child >= 0 {
		a.nodes[p.last_child].next_sibling = child_id
	} else {
		p.first_child = child_id
	}
	p.last_child = child_id
}

unlink_node :: proc "contextless" (a: ^DocArena, node_id: i32) {
	if node_id < 0 {
		return
	}
	n := &a.nodes[node_id]
	if n.prev_sibling >= 0 {
		a.nodes[n.prev_sibling].next_sibling = n.next_sibling
	} else if n.parent >= 0 {
		a.nodes[n.parent].first_child = n.next_sibling
	}
	if n.next_sibling >= 0 {
		a.nodes[n.next_sibling].prev_sibling = n.prev_sibling
	} else if n.parent >= 0 {
		a.nodes[n.parent].last_child = n.prev_sibling
	}
	n.parent = -1
	n.prev_sibling = -1
	n.next_sibling = -1
}

// Wraps nodes [first_id .. last_id] (siblings under same parent) inside a new wrapper node.
wrap_range :: proc "contextless" (a: ^DocArena, first_id, last_id: i32, kind: NodeKind) -> i32 {
	if first_id < 0 || last_id < 0 {
		return -1
	}
	wrap := new_node(a, kind)
	if wrap < 0 {
		return -1
	}
	parent_id := a.nodes[first_id].parent
	prev := a.nodes[first_id].prev_sibling
	nxt := a.nodes[last_id].next_sibling

	a.nodes[wrap].parent = parent_id
	a.nodes[wrap].prev_sibling = prev
	a.nodes[wrap].next_sibling = nxt
	if prev >= 0 {
		a.nodes[prev].next_sibling = wrap
	} else if parent_id >= 0 {
		a.nodes[parent_id].first_child = wrap
	}
	if nxt >= 0 {
		a.nodes[nxt].prev_sibling = wrap
	} else if parent_id >= 0 {
		a.nodes[parent_id].last_child = wrap
	}

	a.nodes[wrap].first_child = first_id
	a.nodes[wrap].last_child = last_id
	a.nodes[first_id].prev_sibling = -1
	a.nodes[last_id].next_sibling = -1

	cur := first_id
	for cur >= 0 {
		a.nodes[cur].parent = wrap
		if cur == last_id {
			break
		}
		cur = a.nodes[cur].next_sibling
	}
	return wrap
}

append_text_bytes :: proc "contextless" (a: ^DocArena, n_id: i32, data: []u8) {
	if n_id < 0 || len(data) == 0 {
		return
	}
	n := &a.nodes[n_id]
	if n.text_len == 0 {
		n.text_start = a.text_len
	}
	// If node's text is not at the tail of text_buf, copy existing tail first
	if n.text_start + n.text_len != a.text_len {
		old_start := n.text_start
		old_len := n.text_len
		if a.text_len + old_len + i32(len(data)) > MAX_TEXT {
			return
		}
		n.text_start = a.text_len
		for i: i32 = 0; i < old_len; i += 1 {
			a.text_buf[a.text_len] = a.text_buf[old_start + i]
			a.text_len += 1
		}
	}
	for b in data {
		if a.text_len >= MAX_TEXT {
			break
		}
		a.text_buf[a.text_len] = b
		a.text_len += 1
		n.text_len += 1
	}
}

append_text_byte :: proc "contextless" (a: ^DocArena, n_id: i32, b: u8) {
	arr := [1]u8{b}
	append_text_bytes(a, n_id, arr[:])
}

fnv32_bytes :: proc "contextless" (data: []u8) -> u32 {
	h: u32 = 2166136261
	for b in data {
		h ~= u32(b)
		h *= 16777619
	}
	return h
}
