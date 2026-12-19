package main

g_doc: RobotsDoc

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 1099511628211
	}
	return acc
}

ROBOTS_RFC_EXAMPLE ::
`# RFC 9309 Section 2.2 & Production Edge Corpus
User-agent: foobot
Disallow: /example/
Allow: /example/public/
Disallow: /*.json$
Allow: /api/v1/status.json$

User-agent: Googlebot-News
User-agent: Googlebot
Disallow: /nogooglebot/
Allow: /nogooglebot/press/
Disallow: /search?*sort=
Allow: /search?*sort=asc$

User-agent: *
Disallow: /admin/
Disallow: /private/*
Disallow: /tmp
Allow: /tmp/shared/
Disallow: /*?session=
Allow: /assets/*.css$
Allow: /assets/*.js$
Disallow: /assets/
Sitemap: https://edge.example.com/sitemap.xml
`

ROBOTS_CDN_POLICY ::
`User-agent: BadScraper
Disallow: /

User-agent: Bingbot
User-agent: DuckDuckBot
Disallow: /checkout/
Disallow: /cart
Allow: /cart/help
Disallow: /internal/*.php$

User-agent: *
Allow: /blog/
Disallow: /blog/drafts/
Disallow: /blog/*/preview$
Allow: /blog/featured/preview$
Disallow: /api/
Allow: /api/public/docs/
Disallow: /api/public/docs/secret$
Disallow: /cgi-bin/
Disallow: /wp-admin/
Allow: /wp-admin/admin-ajax.php$
Sitemap: https://cdn.example.org/sitemap_index.xml
Sitemap: https://cdn.example.org/sitemap_news.xml
`

verify_robots_kat :: proc "contextless" () -> bool {
	if !parse_robots(&g_doc, ROBOTS_RFC_EXAMPLE) {
		return false
	}

	// 1. Longest match wins: /example/public/doc.html matches Allow(/example/public/) len 16 > Disallow(/example/) len 9
	r1 := evaluate_url(&g_doc, "foobot/2.1", "/example/public/doc.html")
	if !r1.allowed || r1.matched_len != 16 {
		return false
	}
	// 2. Wildcard + $ anchor: /data/user.json blocked by /*.json$, while /data/user.json?v=1 is allowed!
	r2 := evaluate_url(&g_doc, "foobot", "/data/user.json")
	if r2.allowed {
		return false
	}
	r3 := evaluate_url(&g_doc, "foobot", "/data/user.json?v=1")
	if !r3.allowed {
		return false
	}
	// 3. Longer Allow beats /*.json$
	r4 := evaluate_url(&g_doc, "foobot", "/api/v1/status.json")
	if !r4.allowed {
		return false
	}
	// 4. Googlebot inherits Googlebot group, ignores wildcard '*' group rules
	r5 := evaluate_url(&g_doc, "Googlebot/2.1 (+http://www.google.com/bot.html)", "/admin/users")
	if !r5.allowed {
		return false
	}
	r6 := evaluate_url(&g_doc, "Googlebot", "/nogooglebot/secret")
	if r6.allowed {
		return false
	}
	r7 := evaluate_url(&g_doc, "Googlebot", "/nogooglebot/press/release")
	if !r7.allowed {
		return false
	}
	// 5. Fallback '*' group blocks /assets/img.png but allows /assets/app.css
	r8 := evaluate_url(&g_doc, "curl/8.5", "/assets/img.png")
	if r8.allowed {
		return false
	}
	r9 := evaluate_url(&g_doc, "curl/8.5", "/assets/main.css")
	if !r9.allowed {
		return false
	}

	// 6. Tie-breaker test: equal-length Allow vs Disallow => Allow wins per RFC 9309
	tie_txt := "User-agent: *\nDisallow: /item\nAllow: /item\n"
	if !parse_robots(&g_doc, tie_txt) {
		return false
	}
	r_tie := evaluate_url(&g_doc, "anybot", "/item/123")
	if !r_tie.allowed {
		return false
	}

	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_robots_kat() {
		return 0xDEAD0001
	}

	user_agents := [8]string{
		"foobot/1.0",
		"Googlebot/2.1",
		"Googlebot-News",
		"Bingbot/2.0",
		"DuckDuckBot/1.1",
		"BadScraper/0.9",
		"Mozilla/5.0 (compatible; CustomCrawler/3.2)",
		"ia_archiver",
	}

	paths := [20]string{
		"/",
		"/index.html",
		"/example/secret.html",
		"/example/public/guide.html",
		"/api/v1/status.json",
		"/api/v1/metrics.json",
		"/api/public/docs/intro",
		"/api/public/docs/secret",
		"/nogooglebot/private",
		"/nogooglebot/press/2026",
		"/search?q=wasm&sort=desc",
		"/search?q=wasm&sort=asc",
		"/admin/dashboard",
		"/tmp/shared/bundle.tar",
		"/assets/js/vendor.js",
		"/assets/logo.webp",
		"/blog/drafts/2026",
		"/blog/2026/preview",
		"/blog/featured/preview",
		"/wp-admin/admin-ajax.php",
	}

	docs := [2]string{ROBOTS_RFC_EXAMPLE, ROBOTS_CDN_POLICY}

	h: u64 = 14695981039346656037
	allowed_cnt: u64 = 0
	denied_cnt: u64 = 0

	for round := 0; round < 40; round += 1 {
		doc_str := docs[round & 1]
		if !parse_robots(&g_doc, doc_str) {
			return 0xDEAD0002
		}
		h = fnv1a64_u64(h, u64(g_doc.num_groups))
		h = fnv1a64_u64(h, u64(g_doc.num_rules))
		h = fnv1a64_u64(h, u64(g_doc.sitemaps))

		for u := 0; u < len(user_agents); u += 1 {
			for p := 0; p < len(paths); p += 1 {
				res := evaluate_url(&g_doc, user_agents[u], paths[p])
				if res.allowed {
					allowed_cnt += 1
				} else {
					denied_cnt += 1
				}
				h = fnv1a64_u64(h, res.allowed ? 1 : 0)
				h = fnv1a64_u64(h, u64(res.matched_len))
				h = fnv1a64_u64(h, u64(i64(res.matched_rule_ix)))
				h = fnv1a64_u64(h, u64(i64(res.matched_group)))
			}
		}
	}

	h = fnv1a64_u64(h, allowed_cnt)
	h = fnv1a64_u64(h, denied_cnt)
	return h
}
