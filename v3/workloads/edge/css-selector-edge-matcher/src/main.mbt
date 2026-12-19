// Benchmark Entrypoint: CSS Selectors Level 4 Parser & DOM Matcher over WasmGC

fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 0x100000001b3UL
  x ^ (x >> 33)
}

fn hash_str(h : UInt64, s : String) -> UInt64 {
  let mut acc = h
  for i = 0; i < s.length(); i = i + 1 {
    acc = mix64(acc, s[i].to_int().to_uint64())
  }
  acc
}

fn get_css_rules() -> Array[String] {
  [
    "html[lang|=\"en\"] body.edge-shell > header#site-header li.nav-item.active > a.nav-link",
    "nav[aria-label*=\"Navigation\"] ul.nav-list > li:nth-child(2n+1) > a[href^=\"https://\"]",
    "section#product-grid > article.card:nth-child(3n+1 of .on-sale)",
    "section#product-grid > article.card:not(.sold-out):nth-child(-n+8)",
    "article.card:is(.on-sale, [data-tier=\"enterprise\"]) > h3.card-title + span.badge",
    "article.card:has(input.compare-toggle:checked) button.add-cart:enabled",
    "article.card.sold-out button.add-cart:disabled",
    "div.card-actions > a.details-link[href$=\".pdf\"]",
    "table#pop-table > tbody > tr.row:nth-child(even) > td.cell:last-child:empty",
    "table#pop-table tr.row.degraded > td.cell:nth-last-child(2)",
    "section#hero-banner > h1.title + p.subtitle ~ a.btn-primary[rel=\"noopener\"]",
    ":where(header, footer)#site-footer > small",
    "article.card[data-tags~=\"edge-ready\"] > p.price[data-currency=\"USD\" i]",
    "li.nav-item:first-child > a, li.nav-item:last-child > a",
    "article.card > div.ad-slot:empty",
    "section#product-grid > article:nth-of-type(4n+2):not([data-tier=\"starter\"])",
    ":root[data-pop=\"sjc-01\"] main#main-content :is(h1, h3).card-title",
    "article.card:has(span.sale-badge) > p.price",
    "tbody > tr:nth-last-child(3n+1).healthy > td:first-of-type",
    "a[href*=\"example.com\"][lang|=\"en\"]",
  ]
}

pub fn benchmark() -> UInt64 {
  let rule_strings = get_css_rules()
  let compiled : Array[Array[ComplexSelector]] = []
  let mut h : UInt64 = 0xcbf29ce484222325UL

  // Stage 1: Parse all CSS Selectors Level 4 rules into WasmGC ASTs
  for i = 0; i < rule_strings.length(); i = i + 1 {
    let parsed = try parse_css_selector(rule_strings[i]) catch {
      _ => abort("CSS selector parse failure")
    }
    compiled.push(parsed)
    h = hash_str(h, rule_strings[i])
    h = mix64(h, max_list_specificity(parsed).pack())
  }

  // Stage 2: Build 4 distinct edge HTML fragment DOM trees and run selector queries
  let buf = @buffer.Buffer(capacity=256)
  let mut total_matches : UInt64 = 0UL

  for variant = 0; variant < 4; variant = variant + 1 {
    let dom = build_edge_fragment_dom(variant)
    let nodes : Array[DomNode] = []
    collect_preorder(dom, nodes)
    h = mix64(h, nodes.length().to_uint64())

    for r = 0; r < compiled.length(); r = r + 1 {
      let (hits, spec_xor) = query_selector_all(nodes, compiled[r])
      total_matches = total_matches + hits.length().to_uint64()
      h = mix64(h, hits.length().to_uint64())
      h = mix64(h, spec_xor)
      for k = 0; k < hits.length(); k = k + 1 {
        h = mix64(h, hits[k].node_id.to_uint64())
        h = hash_str(h, hits[k].tag)
      }
      if variant == 0 {
        buf.write_uint_le(hits.length().reinterpret_as_uint())
      }
    }
  }

  if total_matches < 200UL {
    abort("expected substantial CSS selector matches")
  }

  let summary = buf.to_bytes()
  for i = 0; i < summary.length(); i = i + 1 {
    h = mix64(h, summary[i].to_uint64())
  }
  mix64(h, total_matches)
}
