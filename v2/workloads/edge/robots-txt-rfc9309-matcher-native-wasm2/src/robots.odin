package main

MAX_GROUPS :: 32
MAX_AGENTS_PER_GROUP :: 8
MAX_RULES :: 512
MAX_PAT_BUF :: 8192

RuleKind :: enum u8 {
	Allow    = 0,
	Disallow = 1,
}

Rule :: struct {
	kind:     RuleKind,
	group_id: u16,
	pat_off:  u16,
	pat_len:  u16,
}

AgentSlice :: struct {
	off: u16,
	len: u16,
}

Group :: struct {
	agents:     [MAX_AGENTS_PER_GROUP]AgentSlice,
	num_agents: u8,
	rule_start: u16,
	rule_count: u16,
}

RobotsDoc :: struct {
	groups:     [MAX_GROUPS]Group,
	num_groups: u16,
	rules:      [MAX_RULES]Rule,
	num_rules:  u16,
	pat_buf:    [MAX_PAT_BUF]u8,
	pat_used:   u16,
	sitemaps:   u16,
}

EvalResult :: struct {
	allowed:         bool,
	matched_len:     u16,
	matched_rule_ix: i32,
	matched_group:   i32,
}

ascii_lower :: proc "contextless" (c: u8) -> u8 {
	if c >= 'A' && c <= 'Z' {
		return c + ('a' - 'A')
	}
	return c
}

is_ws :: proc "contextless" (c: u8) -> bool {
	return c == ' ' || c == '\t'
}

trim_slice :: proc "contextless" (s: string) -> string {
	start := 0
	end := len(s)
	for start < end && is_ws(s[start]) {
		start += 1
	}
	for end > start && is_ws(s[end - 1]) {
		end -= 1
	}
	return s[start:end]
}

eq_ci :: proc "contextless" (a: string, b: string) -> bool {
	if len(a) != len(b) {
		return false
	}
	for i := 0; i < len(a); i += 1 {
		if ascii_lower(a[i]) != ascii_lower(b[i]) {
			return false
		}
	}
	return true
}

doc_reset :: proc "contextless" (doc: ^RobotsDoc) {
	doc.num_groups = 0
	doc.num_rules = 0
	doc.pat_used = 0
	doc.sitemaps = 0
}

doc_intern :: proc "contextless" (doc: ^RobotsDoc, s: string, lowercase: bool) -> (u16, u16, bool) {
	if int(doc.pat_used) + len(s) > MAX_PAT_BUF {
		return 0, 0, false
	}
	off := doc.pat_used
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		if lowercase {
			c = ascii_lower(c)
		}
		doc.pat_buf[int(off) + i] = c
	}
	doc.pat_used += u16(len(s))
	return off, u16(len(s)), true
}

// Parse RFC 9309 robots.txt document and sort each group's rules by descending pattern length
// (with Allow before Disallow on ties per RFC 9309 Section 2.2.2).
parse_robots :: proc "contextless" (doc: ^RobotsDoc, text: string) -> bool {
	doc_reset(doc)
	pos := 0
	n := len(text)
	// Strip UTF-8 BOM if present
	if n >= 3 && text[0] == 0xEF && text[1] == 0xBB && text[2] == 0xBF {
		pos = 3
	}

	cur_group: i32 = -1
	in_rule_section := false

	for pos < n {
		line_start := pos
		for pos < n && text[pos] != '\n' && text[pos] != '\r' {
			pos += 1
		}
		raw_line := text[line_start:pos]
		if pos < n && text[pos] == '\r' {
			pos += 1
		}
		if pos < n && text[pos] == '\n' {
			pos += 1
		}

		// Strip `#` comments
		c_end := len(raw_line)
		for i := 0; i < len(raw_line); i += 1 {
			if raw_line[i] == '#' {
				c_end = i
				break
			}
		}
		line := trim_slice(raw_line[:c_end])
		if len(line) == 0 {
			continue
		}

		// Find ':' separator
		colon := -1
		for i := 0; i < len(line); i += 1 {
			if line[i] == ':' {
				colon = i
				break
			}
		}
		if colon < 0 {
			continue
		}

		field := trim_slice(line[:colon])
		val := trim_slice(line[colon + 1:])

		if eq_ci(field, "user-agent") {
			if cur_group < 0 || in_rule_section {
				if int(doc.num_groups) >= MAX_GROUPS {
					break
				}
				cur_group = i32(doc.num_groups)
				doc.num_groups += 1
				doc.groups[cur_group].num_agents = 0
				doc.groups[cur_group].rule_start = doc.num_rules
				doc.groups[cur_group].rule_count = 0
				in_rule_section = false
			}
			g := &doc.groups[cur_group]
			if len(val) > 0 && int(g.num_agents) < MAX_AGENTS_PER_GROUP {
				off, l, ok := doc_intern(doc, val, true)
				if ok {
					g.agents[g.num_agents] = AgentSlice{off = off, len = l}
					g.num_agents += 1
				}
			}
		} else if eq_ci(field, "allow") || eq_ci(field, "disallow") {
			if cur_group < 0 {
				continue
			}
			in_rule_section = true
			is_allow := eq_ci(field, "allow")
			// Empty Disallow means allow-all (not a blocking rule per RFC 9309)
			if !is_allow && len(val) == 0 {
				continue
			}
			// Must begin with '/' or '*' or be non-empty allow
			if len(val) == 0 {
				continue
			}
			if int(doc.num_rules) >= MAX_RULES {
				continue
			}
			off, l, ok := doc_intern(doc, val, false)
			if !ok {
				continue
			}
			g := &doc.groups[cur_group]
			r_idx := doc.num_rules
			doc.num_rules += 1
			doc.rules[r_idx] = Rule{
				kind     = is_allow ? .Allow : .Disallow,
				group_id = u16(cur_group),
				pat_off  = off,
				pat_len  = l,
			}
			g.rule_count += 1
		} else if eq_ci(field, "sitemap") {
			doc.sitemaps += 1
		}
	}

	// Insertion sort each group's rules by (pat_len DESC, Allow before Disallow).
	for gi := 0; gi < int(doc.num_groups); gi += 1 {
		g := &doc.groups[gi]
		start := int(g.rule_start)
		cnt := int(g.rule_count)
		for i := 1; i < cnt; i += 1 {
			key := doc.rules[start + i]
			j := i - 1
			for j >= 0 {
				cur := doc.rules[start + j]
				should_swap := cur.pat_len < key.pat_len ||
					(cur.pat_len == key.pat_len && cur.kind == .Disallow && key.kind == .Allow)
				if !should_swap {
					break
				}
				doc.rules[start + j + 1] = cur
				j -= 1
			}
			doc.rules[start + j + 1] = key
		}
	}

	return true
}

// Match pattern (with '*' wildcards and optional trailing '$') against a URL path prefix
// (or full path if pattern ends with '$').
match_pattern :: proc "contextless" (pat: []u8, path: string) -> bool {
	anchored := false
	plen := len(pat)
	if plen > 0 && pat[plen - 1] == '$' {
		anchored = true
		plen -= 1
	}

	pi := 0
	si := 0
	star_pi := -1
	star_si := 0

	for pi < plen {
		pc := pat[pi]
		if pc == '*' {
			// Collapse consecutive '*'
			for pi < plen && pat[pi] == '*' {
				pi += 1
			}
			if pi == plen {
				// Trailing '*' matches rest of path (whether anchored or not)
				return true
			}
			star_pi = pi
			star_si = si
			continue
		}

		if si < len(path) && path[si] == pc {
			pi += 1
			si += 1
			continue
		}

		if star_pi >= 0 && star_si < len(path) {
			star_si += 1
			si = star_si
			pi = star_pi
			continue
		}
		return false
	}

	if anchored {
		return si == len(path)
	}
	return true
}

// Select best matching User-agent token length for a group against crawler product token.
// RFC 9309: match longest User-agent prefix of the crawler's product token, else '*' fallback.
group_agent_match_score :: proc "contextless" (doc: ^RobotsDoc, g: ^Group, ua_lower: string) -> (int, bool) {
	best := 0
	is_wild := false
	for i := 0; i < int(g.num_agents); i += 1 {
		ag := g.agents[i]
		tok := doc.pat_buf[ag.off : ag.off + ag.len]
		if len(tok) == 1 && tok[0] == '*' {
			is_wild = true
			continue
		}
		if len(tok) <= len(ua_lower) {
			match := true
			for k := 0; k < len(tok); k += 1 {
				if tok[k] != ua_lower[k] {
					match = false
					break
				}
			}
			if match && len(tok) > best {
				best = len(tok)
			}
		}
	}
	return best, is_wild
}

evaluate_url :: proc "contextless" (doc: ^RobotsDoc, user_agent: string, path: string) -> EvalResult {
	res := EvalResult{
		allowed         = true,
		matched_len     = 0,
		matched_rule_ix = -1,
		matched_group   = -1,
	}

	// Lowercase product token into stack buffer
	ua_buf: [128]u8
	ua_len := len(user_agent)
	if ua_len > 128 {
		ua_len = 128
	}
	for i := 0; i < ua_len; i += 1 {
		c := user_agent[i]
		if c == '/' || c == ' ' {
			ua_len = i
			break
		}
		ua_buf[i] = ascii_lower(c)
	}
	ua_lower := string(ua_buf[:ua_len])

	// Find highest specificity agent token length across all groups; if 0, use wildcard groups.
	best_tok_len := 0
	for gi := 0; gi < int(doc.num_groups); gi += 1 {
		sc, _ := group_agent_match_score(doc, &doc.groups[gi], ua_lower)
		if sc > best_tok_len {
			best_tok_len = sc
		}
	}

	// Evaluate all groups matching best_tok_len (or wildcard if best_tok_len == 0).
	// Because rules are sorted descending by pat_len with Allow before Disallow,
	// we pick the overall longest match across all selected groups.
	for gi := 0; gi < int(doc.num_groups); gi += 1 {
		g := &doc.groups[gi]
		sc, is_wild := group_agent_match_score(doc, g, ua_lower)
		if best_tok_len > 0 {
			if sc != best_tok_len {
				continue
			}
		} else if !is_wild {
			continue
		}

		start := int(g.rule_start)
		cnt := int(g.rule_count)
		for ri := 0; ri < cnt; ri += 1 {
			r := doc.rules[start + ri]
			// Early exit within this group because rules are sorted by pat_len DESC!
			if r.pat_len < res.matched_len {
				break
			}
			pat := doc.pat_buf[r.pat_off : r.pat_off + r.pat_len]
			if match_pattern(pat, path) {
				if r.pat_len > res.matched_len || (r.pat_len == res.matched_len && r.kind == .Allow && !res.allowed) {
					res.matched_len = r.pat_len
					res.allowed = r.kind == .Allow
					res.matched_rule_ix = i32(start + ri)
					res.matched_group = i32(gi)
				}
				break
			}
		}
	}

	return res
}
