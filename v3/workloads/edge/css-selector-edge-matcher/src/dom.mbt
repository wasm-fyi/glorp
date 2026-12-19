// WasmGC DOM element node & HTML fragment tree builder

pub struct DomNode {
  node_id : Int
  tag : String
  dom_id : String
  classes : Array[String]
  attrs : @hashmap.HashMap[String, String]
  children : Array[DomNode]
  mut parent : DomNode?
  mut child_index : Int
  mut sibling_count : Int
  mut type_index : Int
  mut type_count : Int
  is_disabled : Bool
  is_checked : Bool
  has_text : Bool
}

pub fn DomNode::new(
  node_id : Int,
  tag : String,
  dom_id~ : String = "",
  classes~ : Array[String] = [],
  attrs~ : Array[(String, String)] = [],
  is_disabled~ : Bool = false,
  is_checked~ : Bool = false,
  has_text~ : Bool = false,
) -> DomNode {
  let attr_map : @hashmap.HashMap[String, String] = @hashmap.HashMap([])
  if dom_id != "" {
    attr_map["id"] = dom_id
  }
  if classes.length() > 0 {
    let sb = StringBuilder()
    for i = 0; i < classes.length(); i = i + 1 {
      if i > 0 {
        sb.write_char(' ')
      }
      sb.write_string(classes[i])
    }
    attr_map["class"] = sb.to_string()
  }
  for i = 0; i < attrs.length(); i = i + 1 {
    let (k, v) = attrs[i]
    attr_map[k] = v
  }
  {
    node_id,
    tag: tag.to_lower(),
    dom_id,
    classes,
    attrs: attr_map,
    children: [],
    parent: None,
    child_index: 0,
    sibling_count: 1,
    type_index: 0,
    type_count: 1,
    is_disabled,
    is_checked,
    has_text,
  }
}

pub fn DomNode::add_child(self : DomNode, child : DomNode) -> Unit {
  child.parent = Some(self)
  self.children.push(child)
}

pub fn finalize_dom_indices(node : DomNode) -> Unit {
  let total = node.children.length()
  let tag_totals : @hashmap.HashMap[String, Int] = @hashmap.HashMap([])
  for i = 0; i < total; i = i + 1 {
    let ch = node.children[i]
    let prev = tag_totals.get(ch.tag).unwrap_or(0)
    tag_totals[ch.tag] = prev + 1
  }
  let tag_seen : @hashmap.HashMap[String, Int] = @hashmap.HashMap([])
  for i = 0; i < total; i = i + 1 {
    let ch = node.children[i]
    ch.child_index = i
    ch.sibling_count = total
    let ti = tag_seen.get(ch.tag).unwrap_or(0)
    ch.type_index = ti
    ch.type_count = tag_totals.get(ch.tag).unwrap_or(1)
    tag_seen[ch.tag] = ti + 1
    finalize_dom_indices(ch)
  }
}

pub fn collect_preorder(node : DomNode, out : Array[DomNode]) -> Unit {
  out.push(node)
  for i = 0; i < node.children.length(); i = i + 1 {
    collect_preorder(node.children[i], out)
  }
}

// Build realistic multi-section edge HTML fragment DOM trees (catalog, news feed, dashboard)
pub fn build_edge_fragment_dom(variant : Int) -> DomNode {
  let mut next_id = 1
  fn alloc_id() -> Int {
    let id = next_id
    next_id = next_id + 1
    id
  }

  let root = DomNode::new(
    alloc_id(),
    "html",
    attrs=[("lang", if variant % 2 == 0 { "en-US" } else { "fr-FR" }), ("data-pop", "sjc-01")],
  )
  let body = DomNode::new(
    alloc_id(),
    "body",
    classes=["edge-shell", "theme-dark"],
    attrs=[("data-region", "us-west")],
  )
  root.add_child(body)

  // Header & Nav
  let header = DomNode::new(alloc_id(), "header", dom_id="site-header", classes=["sticky", "bar"])
  let nav = DomNode::new(alloc_id(), "nav", attrs=[("aria-label", "Primary Navigation"), ("role", "navigation")])
  let nav_list = DomNode::new(alloc_id(), "ul", classes=["nav-list"])
  let nav_items = ["home", "pricing", "docs", "edge-kv", "workers", "changelog"]
  for i = 0; i < nav_items.length(); i = i + 1 {
    let name = nav_items[i]
    let li_cls = if i == (variant % nav_items.length()) {
      ["nav-item", "active"]
    } else {
      ["nav-item"]
    }
    let li = DomNode::new(alloc_id(), "li", classes=li_cls, attrs=[("data-pos", i.to_string())])
    let href = if i % 2 == 0 { "https://cdn.example.com/" + name } else { "/app/" + name + ".html" }
    let a = DomNode::new(
      alloc_id(),
      "a",
      classes=["nav-link"],
      attrs=[
        ("href", href),
        ("data-tags", if i % 3 == 0 { "edge cache fast" } else { "core static" }),
        ("lang", if i == 2 { "en-GB" } else { "en-US" }),
      ],
      has_text=true,
    )
    li.add_child(a)
    nav_list.add_child(li)
  }
  nav.add_child(nav_list)
  header.add_child(nav)
  body.add_child(header)

  // Main catalog grid with 24 product cards + badges + prices + controls
  let main_el = DomNode::new(alloc_id(), "main", dom_id="main-content", classes=["container"])
  let hero = DomNode::new(
    alloc_id(),
    "section",
    dom_id="hero-banner",
    classes=["hero", "featured"],
    attrs=[("data-variant", "ab-" + variant.to_string())],
  )
  let h1 = DomNode::new(alloc_id(), "h1", classes=["title", "xl"], has_text=true)
  let lead = DomNode::new(alloc_id(), "p", classes=["subtitle", "muted"], has_text=true)
  let cta = DomNode::new(
    alloc_id(),
    "a",
    classes=["btn", "btn-primary"],
    attrs=[("href", "https://edge.example.com/signup?ref=hero"), ("rel", "noopener")],
    has_text=true,
  )
  hero.add_child(h1)
  hero.add_child(lead)
  hero.add_child(cta)
  main_el.add_child(hero)

  let grid = DomNode::new(
    alloc_id(),
    "section",
    dom_id="product-grid",
    classes=["grid", "cards"],
    attrs=[("data-columns", "4")],
  )
  for i = 0; i < 24; i = i + 1 {
    let is_sale = (i + variant) % 4 == 0
    let is_oos = (i + variant) % 7 == 0
    let card_classes = if is_sale {
      ["card", "product", "on-sale"]
    } else if is_oos {
      ["card", "product", "sold-out"]
    } else {
      ["card", "product"]
    }
    let tier = match i % 3 {
      0 => "enterprise"
      1 => "pro"
      _ => "starter"
    }
    let card = DomNode::new(
      alloc_id(),
      "article",
      dom_id="sku-" + (1000 + i).to_string(),
      classes=card_classes,
      attrs=[
        ("data-sku", "SKU-" + (1000 + i).to_string()),
        ("data-tier", tier),
        ("data-tags", if is_sale { "promo edge-ready flash" } else { "standard catalog" }),
      ],
    )
    let title = DomNode::new(alloc_id(), "h3", classes=["card-title"], has_text=true)
    card.add_child(title)
    if is_sale {
      let badge = DomNode::new(alloc_id(), "span", classes=["badge", "sale-badge"], has_text=true)
      card.add_child(badge)
    }
    let price = DomNode::new(
      alloc_id(),
      "p",
      classes=["price"],
      attrs=[("data-currency", if i % 2 == 0 { "USD" } else { "EUR" })],
      has_text=true,
    )
    card.add_child(price)

    let actions = DomNode::new(alloc_id(), "div", classes=["card-actions"])
    let cb = DomNode::new(
      alloc_id(),
      "input",
      classes=["compare-toggle"],
      attrs=[("type", "checkbox"), ("name", "compare-" + i.to_string())],
      is_disabled=is_oos,
      is_checked=(i % 5 == 0),
    )
    let btn = DomNode::new(
      alloc_id(),
      "button",
      classes=["btn", "add-cart"],
      attrs=[("type", "button"), ("data-action", "add")],
      is_disabled=is_oos,
      has_text=true,
    )
    let details = DomNode::new(
      alloc_id(),
      "a",
      classes=["details-link"],
      attrs=[("href", "https://cdn.example.com/item/" + i.to_string() + ".pdf")],
      has_text=true,
    )
    actions.add_child(cb)
    actions.add_child(btn)
    actions.add_child(details)
    card.add_child(actions)

    // Add an empty placeholder slot on some cards to exercise :empty
    if i % 6 == 0 {
      let slot = DomNode::new(alloc_id(), "div", classes=["ad-slot"])
      card.add_child(slot)
    }
    grid.add_child(card)
  }
  main_el.add_child(grid)

  // Data table for edge PoP status
  let table = DomNode::new(alloc_id(), "table", dom_id="pop-table", classes=["metrics-table"])
  let tbody = DomNode::new(alloc_id(), "tbody")
  for r = 0; r < 12; r = r + 1 {
    let tr = DomNode::new(
      alloc_id(),
      "tr",
      classes=if r % 3 == 0 { ["row", "degraded"] } else { ["row", "healthy"] },
      attrs=[("data-pop-id", "pop-" + r.to_string())],
    )
    for c = 0; c < 4; c = c + 1 {
      let td = DomNode::new(
        alloc_id(),
        "td",
        classes=["cell"],
        attrs=[("data-col", c.to_string())],
        has_text=(c != 3 || r % 2 == 0),
      )
      tr.add_child(td)
    }
    tbody.add_child(tr)
  }
  table.add_child(tbody)
  main_el.add_child(table)
  body.add_child(main_el)

  // Footer
  let footer = DomNode::new(alloc_id(), "footer", dom_id="site-footer", classes=["muted"])
  let legal = DomNode::new(alloc_id(), "small", has_text=true)
  footer.add_child(legal)
  body.add_child(footer)

  finalize_dom_indices(root)
  root
}
