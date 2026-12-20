package css3

DomAttr :: struct {
	name: string,
	val:  string,
}

DomNode :: struct {
	tag:          string,
	id:           string,
	classes:      [4]string,
	class_cnt:    int,
	attrs:        [4]DomAttr,
	attr_cnt:     int,
	parent:       i32,
	first_child:  i32,
	next_sibling: i32,
	prev_sibling: i32,
}

MAX_DOM_NODES :: 64

DomTree :: struct {
	nodes: [MAX_DOM_NODES]DomNode,
	count: int,
}

dom_reset :: proc(d: ^DomTree) {
	d.count = 0
}

dom_add :: proc(d: ^DomTree, parent: i32, tag, id: string, c0: string = "", c1: string = "", c2: string = "") -> i32 {
	idx := i32(d.count)
	n := DomNode{
		tag = tag,
		id = id,
		parent = parent,
		first_child = -1,
		next_sibling = -1,
		prev_sibling = -1,
	}
	if len(c0) > 0 { n.classes[n.class_cnt] = c0; n.class_cnt += 1 }
	if len(c1) > 0 { n.classes[n.class_cnt] = c1; n.class_cnt += 1 }
	if len(c2) > 0 { n.classes[n.class_cnt] = c2; n.class_cnt += 1 }
	d.nodes[idx] = n
	d.count += 1

	if parent >= 0 {
		fc := d.nodes[parent].first_child
		if fc < 0 {
			d.nodes[parent].first_child = idx
		} else {
			cur := fc
			for d.nodes[cur].next_sibling >= 0 {
				cur = d.nodes[cur].next_sibling
			}
			d.nodes[cur].next_sibling = idx
			d.nodes[idx].prev_sibling = cur
		}
	}
	return idx
}

dom_add_attr :: proc(d: ^DomTree, node: i32, name, val: string) {
	n := &d.nodes[node]
	if n.attr_cnt < len(n.attrs) {
		n.attrs[n.attr_cnt] = DomAttr{name = name, val = val}
		n.attr_cnt += 1
	}
}

bytes_eq_str :: proc(b: []u8, s: string, ci: bool) -> bool {
	if len(b) != len(s) { return false }
	for i := 0; i < len(s); i += 1 {
		if ci {
			if to_lower_ascii(b[i]) != to_lower_ascii(s[i]) { return false }
		} else {
			if b[i] != s[i] { return false }
		}
	}
	return true
}

match_attr :: proc(a: ^CssArena, d: ^DomTree, node_idx: i32, s: ^SimpleSelector) -> bool {
	n := &d.nodes[node_idx]
	aname := a.src[s.name_start : s.name_start+s.name_len]
	aval := a.src[s.val_start : s.val_start+s.val_len]

	for i := 0; i < n.attr_cnt; i += 1 {
		attr := &n.attrs[i]
		if !bytes_eq_str(aname, attr.name, true) {
			continue
		}
		if s.attr_op == .Exists {
			return true
		}
		ci := s.case_insens
		v := transmute([]u8)attr.val
		switch s.attr_op {
		case .Exists:
			return true
		case .Exact:
			if len(v) == len(aval) {
				ok := true
				for k := 0; k < len(v); k += 1 {
					c1 := ci ? to_lower_ascii(v[k]) : v[k]
					c2 := ci ? to_lower_ascii(aval[k]) : aval[k]
					if c1 != c2 { ok = false; break }
				}
				if ok { return true }
			}
		case .Prefix:
			if len(aval) > 0 && len(v) >= len(aval) {
				ok := true
				for k := 0; k < len(aval); k += 1 {
					c1 := ci ? to_lower_ascii(v[k]) : v[k]
					c2 := ci ? to_lower_ascii(aval[k]) : aval[k]
					if c1 != c2 { ok = false; break }
				}
				if ok { return true }
			}
		case .Suffix:
			if len(aval) > 0 && len(v) >= len(aval) {
				off := len(v) - len(aval)
				ok := true
				for k := 0; k < len(aval); k += 1 {
					c1 := ci ? to_lower_ascii(v[off+k]) : v[off+k]
					c2 := ci ? to_lower_ascii(aval[k]) : aval[k]
					if c1 != c2 { ok = false; break }
				}
				if ok { return true }
			}
		case .Substring:
			if len(aval) > 0 && len(v) >= len(aval) {
				for off := 0; off <= len(v) - len(aval); off += 1 {
					ok := true
					for k := 0; k < len(aval); k += 1 {
						c1 := ci ? to_lower_ascii(v[off+k]) : v[off+k]
						c2 := ci ? to_lower_ascii(aval[k]) : aval[k]
						if c1 != c2 { ok = false; break }
					}
					if ok { return true }
				}
			}
		case .DashMatch:
			if len(v) >= len(aval) {
				ok := true
				for k := 0; k < len(aval); k += 1 {
					c1 := ci ? to_lower_ascii(v[k]) : v[k]
					c2 := ci ? to_lower_ascii(aval[k]) : aval[k]
					if c1 != c2 { ok = false; break }
				}
				if ok && (len(v) == len(aval) || v[len(aval)] == '-') {
					return true
				}
			}
		case .Includes:
			if len(aval) > 0 {
				p := 0
				for p < len(v) {
					for p < len(v) && is_space(v[p]) { p += 1 }
					st := p
					for p < len(v) && !is_space(v[p]) { p += 1 }
					if p - st == len(aval) {
						ok := true
						for k := 0; k < len(aval); k += 1 {
							c1 := ci ? to_lower_ascii(v[st+k]) : v[st+k]
							c2 := ci ? to_lower_ascii(aval[k]) : aval[k]
							if c1 != c2 { ok = false; break }
						}
						if ok { return true }
					}
				}
			}
		}
	}
	return false
}

match_nth :: proc(index_1based, a_val, b_val: i32) -> bool {
	if a_val == 0 {
		return index_1based == b_val
	}
	diff := index_1based - b_val
	if a_val > 0 {
		return diff >= 0 && (diff % a_val) == 0
	}
	return diff <= 0 && (diff % a_val) == 0
}

child_index_1based :: proc(a: ^CssArena, d: ^DomTree, node_idx: i32, from_end: bool, of_list: i32) -> (i32, bool) {
	if of_list >= 0 && !match_selector_list(a, d, node_idx, of_list) {
		return 0, false
	}
	cnt: i32 = 1
	cur := from_end ? d.nodes[node_idx].next_sibling : d.nodes[node_idx].prev_sibling
	for cur >= 0 {
		if of_list < 0 || match_selector_list(a, d, cur, of_list) {
			cnt += 1
		}
		cur = from_end ? d.nodes[cur].next_sibling : d.nodes[cur].prev_sibling
	}
	return cnt, true
}

match_has_subtree :: proc(a: ^CssArena, d: ^DomTree, scope_idx: i32, cur_idx: i32, cx: ^ComplexSelector) -> bool {
	// Check relative complex selector anchored at scope_idx
	if cx.comp_count == 0 { return false }
	first_c := &a.compounds[cx.comp_indices[0]]
	// Check if cur_idx matches the rightmost compound of cx, and the leftmost reaches scope_idx
	if first_c.combinator == .NextSibling || first_c.combinator == .SubsequentSibling {
		sib := d.nodes[scope_idx].next_sibling
		for sib >= 0 {
			if match_complex_from_right(a, d, sib, cx, int(cx.comp_count) - 1, scope_idx) {
				return true
			}
			if first_c.combinator == .NextSibling { break }
			sib = d.nodes[sib].next_sibling
		}
		return false
	}

	// Descendant or child inside scope_idx
	ch := d.nodes[cur_idx].first_child
	for ch >= 0 {
		if match_complex_from_right(a, d, ch, cx, int(cx.comp_count) - 1, scope_idx) {
			return true
		}
		if first_c.combinator != .Child {
			if match_has_subtree(a, d, scope_idx, ch, cx) {
				return true
			}
		}
		ch = d.nodes[ch].next_sibling
	}
	return false
}

match_simple :: proc(a: ^CssArena, d: ^DomTree, node_idx: i32, s: ^SimpleSelector) -> bool {
	n := &d.nodes[node_idx]
	switch s.kind {
	case .Universal:
		return true
	case .Type:
		tname := a.src[s.name_start : s.name_start+s.name_len]
		return bytes_eq_str(tname, n.tag, true)
	case .Id:
		iname := a.src[s.name_start : s.name_start+s.name_len]
		return len(n.id) > 0 && bytes_eq_str(iname, n.id, false)
	case .Class:
		cname := a.src[s.name_start : s.name_start+s.name_len]
		for i := 0; i < n.class_cnt; i += 1 {
			if bytes_eq_str(cname, n.classes[i], false) { return true }
		}
		return false
	case .Attr:
		return match_attr(a, d, node_idx, s)
	case .PseudoFirstChild:
		return n.prev_sibling < 0
	case .PseudoLastChild:
		return n.next_sibling < 0
	case .PseudoOnlyChild:
		return n.prev_sibling < 0 && n.next_sibling < 0
	case .PseudoEmpty:
		return n.first_child < 0
	case .PseudoRoot:
		return n.parent < 0
	case .PseudoNthChild:
		idx, ok := child_index_1based(a, d, node_idx, false, s.sub_list_idx)
		return ok && match_nth(idx, s.nth_a, s.nth_b)
	case .PseudoNthLastChild:
		idx, ok := child_index_1based(a, d, node_idx, true, s.sub_list_idx)
		return ok && match_nth(idx, s.nth_a, s.nth_b)
	case .PseudoIs, .PseudoWhere:
		return match_selector_list(a, d, node_idx, s.sub_list_idx)
	case .PseudoNot:
		return !match_selector_list(a, d, node_idx, s.sub_list_idx)
	case .PseudoHas:
		if s.sub_list_idx < 0 || int(s.sub_list_idx) >= a.list_cnt { return false }
		l := &a.lists[s.sub_list_idx]
		for i := 0; i < int(l.complex_count); i += 1 {
			cx := &a.complexes[l.complex_indices[i]]
			if match_has_subtree(a, d, node_idx, node_idx, cx) {
				return true
			}
		}
		return false
	case .PseudoOtherClass, .PseudoElement:
		return true
	}
	return false
}

match_compound :: proc(a: ^CssArena, d: ^DomTree, node_idx: i32, c: ^CompoundSelector) -> bool {
	for i := 0; i < int(c.simple_count); i += 1 {
		s := &a.simples[c.simple_indices[i]]
		if !match_simple(a, d, node_idx, s) {
			return false
		}
	}
	return true
}

match_complex_from_right :: proc(a: ^CssArena, d: ^DomTree, node_idx: i32, cx: ^ComplexSelector, comp_pos: int, scope_anchor: i32) -> bool {
	c := &a.compounds[cx.comp_indices[comp_pos]]
	if !match_compound(a, d, node_idx, c) {
		return false
	}
	if comp_pos == 0 {
		if scope_anchor < 0 {
			return true
		}
		switch c.combinator {
		case .None, .Descendant:
			p := d.nodes[node_idx].parent
			for p >= 0 {
				if p == scope_anchor { return true }
				p = d.nodes[p].parent
			}
			return false
		case .Child:
			return d.nodes[node_idx].parent == scope_anchor
		case .NextSibling:
			return d.nodes[node_idx].prev_sibling == scope_anchor
		case .SubsequentSibling:
			sb := d.nodes[node_idx].prev_sibling
			for sb >= 0 {
				if sb == scope_anchor { return true }
				sb = d.nodes[sb].prev_sibling
			}
			return false
		}
	}

	switch c.combinator {
	case .None:
		return false
	case .Child:
		p := d.nodes[node_idx].parent
		if p < 0 { return false }
		return match_complex_from_right(a, d, p, cx, comp_pos - 1, scope_anchor)
	case .Descendant:
		p := d.nodes[node_idx].parent
		for p >= 0 {
			if match_complex_from_right(a, d, p, cx, comp_pos - 1, scope_anchor) {
				return true
			}
			if p == scope_anchor { break }
			p = d.nodes[p].parent
		}
		return false
	case .NextSibling:
		sb := d.nodes[node_idx].prev_sibling
		if sb < 0 { return false }
		return match_complex_from_right(a, d, sb, cx, comp_pos - 1, scope_anchor)
	case .SubsequentSibling:
		sb := d.nodes[node_idx].prev_sibling
		for sb >= 0 {
			if match_complex_from_right(a, d, sb, cx, comp_pos - 1, scope_anchor) {
				return true
			}
			sb = d.nodes[sb].prev_sibling
		}
		return false
	}
	return false
}

match_selector_list :: proc(a: ^CssArena, d: ^DomTree, node_idx: i32, list_idx: i32) -> bool {
	if list_idx < 0 || int(list_idx) >= a.list_cnt { return false }
	l := &a.lists[list_idx]
	for i := 0; i < int(l.complex_count); i += 1 {
		cx := &a.complexes[l.complex_indices[i]]
		if cx.comp_count > 0 && match_complex_from_right(a, d, node_idx, cx, int(cx.comp_count) - 1, -1) {
			return true
		}
	}
	return false
}
