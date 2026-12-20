package css3

import "base:runtime"

g_arena: CssArena
g_dom: DomTree

mix64 :: proc(h: u64, v: u64) -> u64 {
	x := (h ~ v) * 1099511628211
	return x ~ (x >> 31)
}

build_sample_dom :: proc(d: ^DomTree) {
	dom_reset(d)
	html := dom_add(d, -1, "html", "doc")
	dom_add_attr(d, html, "lang", "en-US")

	body := dom_add(d, html, "body", "app", "theme-dark")
	header := dom_add(d, body, "header", "top-nav", "nav", "sticky")
	nav_ul := dom_add(d, header, "ul", "", "nav-list")
	li1 := dom_add(d, nav_ul, "li", "", "nav-item", "active")
	dom_add_attr(d, li1, "data-role", "nav-home")
	li2 := dom_add(d, nav_ul, "li", "", "nav-item")
	dom_add_attr(d, li2, "data-role", "nav-docs")
	li3 := dom_add(d, nav_ul, "li", "", "nav-item", "disabled")
	dom_add_attr(d, li3, "aria-disabled", "true")

	main_el := dom_add(d, body, "main", "content", "container")
	sec1 := dom_add(d, main_el, "section", "hero", "card", "featured")
	dom_add_attr(d, sec1, "data-tags", "wasm parser css")
	h1 := dom_add(d, sec1, "h1", "", "title")
	_ = h1
	p1 := dom_add(d, sec1, "p", "", "lead")
	_ = p1
	btn := dom_add(d, sec1, "button", "cta-btn", "btn", "primary")
	dom_add_attr(d, btn, "type", "submit")
	dom_add_attr(d, btn, "href", "https://example.org/docs.html")

	sec2 := dom_add(d, main_el, "section", "list-sec", "card")
	ul2 := dom_add(d, sec2, "ul", "items", "grid")
	for k := 0; k < 6; k += 1 {
		cls1 := (k % 2 == 0) ? "even-row" : "odd-row"
		cls2 := (k == 2) ? "selected" : ""
		item := dom_add(d, ul2, "li", "", "row", cls1, cls2)
		if k == 4 {
			dom_add_attr(d, item, "data-state", "READY")
		}
		if k == 5 {
			_ = dom_add(d, item, "span", "", "badge")
		}
	}
	footer := dom_add(d, body, "footer", "site-footer")
	_ = footer
}

@(export)
benchmark :: proc "c" () -> u64 {
	context = runtime.default_context()
	build_sample_dom(&g_dom)
	h: u64 = 14695981039346656037

	// 1. Specificity invariant checks (Selectors Level 4)
	{
		li, ok := parse_selector_list(&g_arena, transmute([]u8)string(":where(#top-nav, .card.featured, ul > li)"))
		if !ok { return 0xDEAD0001 }
		sp := list_max_specificity(&g_arena, li)
		if sp.a != 0 || sp.b != 0 || sp.c != 0 { return 0xDEAD0002 }
	}
	{
		li, ok := parse_selector_list(&g_arena, transmute([]u8)string(":is(#top-nav, .card.featured, ul > li)"))
		if !ok { return 0xDEAD0003 }
		sp := list_max_specificity(&g_arena, li)
		if sp.a != 1 || sp.b != 0 || sp.c != 0 { return 0xDEAD0004 }
	}
	{
		li, ok := parse_selector_list(&g_arena, transmute([]u8)string("ul#items > li.row:nth-child(2n+1 of .row)::before"))
		if !ok { return 0xDEAD0005 }
		sp := list_max_specificity(&g_arena, li)
		// ul(0,0,1) + #items(1,0,0) + li(0,0,1) + .row(0,1,0) + :nth-child(0,1,0 + .row(0,1,0)) + ::before(0,0,1) = (1, 3, 3)
		if sp.a != 1 || sp.b != 3 || sp.c != 3 { return 0xDEAD0006 }
	}

	// 2. Full selector corpus: parse, compute specificity, match all DOM nodes
	selectors := [?]string{
		"html[lang|=\"en\"] > body#app",
		"header.nav.sticky ul.nav-list > li.nav-item.active",
		"li[data-role^=\"nav-\" i]:not(.disabled)",
		"section.card:has(> h1.title + p.lead)",
		"ul#items > li:nth-child(2n+1)",
		"ul#items > li:nth-child(even)",
		"ul#items > li:nth-last-child(-n+2)",
		"ul#items > li:nth-child(2 of .even-row)",
		"section#hero [data-tags~=\"parser\"]",
		"[href^=\"https://\"][href$=\".html\"]",
		"[data-state*=\"ead\" i]",
		"h1 + p ~ button#cta-btn.btn.primary",
		":is(header, footer) :where(.nav-item, #site-footer)",
		"li:not(:first-child):not(:last-child)",
		"main.container > section.card:has(span.badge)",
		"body :empty",
		":root",
		"ul > li.row.selected + li",
		"div.nonexistent, span.badge, button[type=submit]",
		"section.card > ul.grid > li.row:only-child, header li:first-child",
	}

	for s_idx := 0; s_idx < len(selectors); s_idx += 1 {
		li, ok := parse_selector_list(&g_arena, transmute([]u8)selectors[s_idx])
		if !ok {
			return 0xDEAD0100 + u64(s_idx)
		}
		sp := list_max_specificity(&g_arena, li)
		h = mix64(h, (u64(sp.a) << 32) | (u64(sp.b) << 16) | u64(sp.c))
		match_mask: u64 = 0
		for nid := i32(0); nid < i32(g_dom.count); nid += 1 {
			if match_selector_list(&g_arena, &g_dom, nid, li) {
				match_mask |= (u64(1) << u64(nid))
			}
		}
		h = mix64(h, match_mask)
	}

	// 3. Invalid selector rejection checks
	bad_selectors := [?]string{
		"",
		"div >",
		".123invalid",
		"[unclosed=foo",
		":is(div, )",
		"li:nth-child(abc)",
	}
	for b_idx := 0; b_idx < len(bad_selectors); b_idx += 1 {
		_, ok := parse_selector_list(&g_arena, transmute([]u8)bad_selectors[b_idx])
		if ok {
			return 0xDEAD0200 + u64(b_idx)
		}
		h = mix64(h, u64(b_idx) + 999)
	}

	return h
}
