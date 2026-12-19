fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 0x100000001B3UL
}

fn hash_str(h : UInt64, s : String) -> UInt64 {
  let mut acc = h
  let n = s.length()
  let mut i = 0
  while i < n {
    acc = fnv_mix(acc, s.unsafe_get(i).to_int().to_uint64())
    i = i + 1
  }
  acc
}

fn eval_rule_digest(
  rule : CssRule,
  vars : Array[(String, Double)],
  viewport_w : Double,
  dark : Bool,
  h_in : UInt64
) -> UInt64 {
  let mut h = h_in
  match rule {
    QualifiedRule(sels, decls) => {
      let mut i = 0
      while i < sels.length() {
        h = fnv_mix(h, sels[i].specificity.to_uint64())
        let parts = sels[i].parts
        h = fnv_mix(h, parts.length().to_uint64())
        let mut pi = 0
        while pi < parts.length() {
          match parts[pi] {
            SelType(t) => h = hash_str(h, t)
            SelClass(c) => h = hash_str(h, c)
            SelId(id) => h = hash_str(h, id)
            SelUniversal => h = fnv_mix(h, 42UL)
            SelAttr(k, v) => {
              h = hash_str(h, k)
              h = hash_str(h, v)
            }
            SelPseudo(p) => h = hash_str(h, p)
            SelCombinator(ch) => h = fnv_mix(h, ch.to_uint64())
          }
          pi = pi + 1
        }
        i = i + 1
      }
      let mut d = 0
      while d < decls.length() {
        let decl = decls[d]
        h = hash_str(h, decl.prop)
        if decl.important {
          h = fnv_mix(h, 0x99UL)
        }
        if decl.prop.has_prefix("--") && decl.values.length() > 0 {
          match decl.values[0] {
            Dim(v, _) => vars.push((decl.prop, v))
            Num(v) => vars.push((decl.prop, v))
            _ => ()
          }
        }
        let mut vi = 0
        while vi < decl.values.length() {
          match decl.values[vi] {
            CalcExpr(node) => {
              let px = eval_calc(node, vars, viewport_w)
              h = fnv_mix(h, (px * 100.0).to_int().to_uint64())
            }
            VarRef(vn, fb) =>
              match lookup_var_num(vars, vn) {
                Some(vv) => h = fnv_mix(h, (vv * 100.0).to_int().to_uint64())
                None =>
                  match fb {
                    Some(Dim(fv, _)) => h = fnv_mix(h, (fv * 100.0).to_int().to_uint64())
                    _ => h = hash_str(h, vn)
                  }
              }
            Dim(v, u) => {
              h = fnv_mix(h, (v * 100.0).to_int().to_uint64())
              h = hash_str(h, u)
            }
            Pct(v) => h = fnv_mix(h, (v * 100.0).to_int().to_uint64())
            Num(v) => h = fnv_mix(h, (v * 100.0).to_int().to_uint64())
            Keyword(k) => h = hash_str(h, k)
            ColorHex(c) => h = hash_str(h, c)
            StrVal(s) => h = hash_str(h, s)
            FuncCall(fname, args) => {
              h = hash_str(h, fname)
              h = fnv_mix(h, args.length().to_uint64())
            }
          }
          vi = vi + 1
        }
        d = d + 1
      }
    }
    AtRule(name, media, prelude, nested, decls) => {
      h = hash_str(h, name)
      h = hash_str(h, prelude)
      let active = match media {
        Some(m) => eval_media(m, viewport_w, dark)
        None => true
      }
      if active {
        h = fnv_mix(h, 0xA710UL)
        let mut i = 0
        while i < nested.length() {
          h = eval_rule_digest(nested[i], vars, viewport_w, dark, h)
          i = i + 1
        }
      }
      h = fnv_mix(h, decls.length().to_uint64())
    }
  }
  h
}

pub fn benchmark() -> UInt64 {
  let css_suite : Array[String] = [
    ":root { --gutter: 16px; --cols: 12; --bg: #0f172a; --accent: #38bdf8; }\n" +
    "/* Primary layout grid */\n" +
    ".container > .grid-item[data-span=wide]::before {\n" +
    "  width: calc(100% - var(--gutter, 12px) * 2);\n" +
    "  padding: 1.5rem 24px;\n" +
    "  background: linear-gradient(135deg, #1e293b, #0f172a) !important;\n" +
    "  border-radius: 8px;\n" +
    "}\n" +
    "@media screen and (min-width: 768px) and (prefers-color-scheme: dark) {\n" +
    "  .container > .sidebar + .main { margin-left: calc(var(--gutter) + 240px / 2); color: #e2e8f0; }\n" +
    "  #nav-header a:hover { opacity: 0.92; }\n" +
    "}\n",

    "@supports (display: grid) {\n" +
    "  .dashboard { display: grid; gap: calc(var(--gutter, 16px) * 1.5); grid-template-columns: repeat(3, 1fr); }\n" +
    "}\n" +
    "@keyframes pulse-ring {\n" +
    "  0% { transform: scale(0.95); opacity: 0.8; }\n" +
    "  50% { transform: scale(1.05); opacity: 1.0; }\n" +
    "  100% { transform: scale(0.95); opacity: 0.8; }\n" +
    "}\n" +
    "@font-face { font-family: 'Inter'; font-weight: 400; src: url('inter.woff2'); }\n",

    // Intentionally malformed CSS declarations/selectors/media queries to exercise Wasm exceptions recovery!
    ".broken-decl { color: ; width: calc(10px + ); height: 42px; --pad: 20px; }\n" +
    "div > . { broken: 1; }\n" +
    "@media (min-width: 600px { .bad-media { display: none; } }\n" +
    ".recovered-rule#ok { margin: calc(var(--pad, 8px) * 3); font-size: 14px; }\n",
  ]

  let mut acc : UInt64 = 0xCBF29CE484222325UL
  let viewports : Array[(Double, Bool)] = [(1280.0, true), (640.0, false), (1024.0, true)]

  let mut rep = 0
  while rep < 6 {
    let mut i = 0
    while i < css_suite.length() {
      let sheet = parse_stylesheet(css_suite[i])
      acc = fnv_mix(acc, sheet.rules.length().to_uint64())
      acc = fnv_mix(acc, sheet.errors.length().to_uint64())

      let mut vp = 0
      while vp < viewports.length() {
        let vars : Array[(String, Double)] = []
        let mut r = 0
        while r < sheet.rules.length() {
          acc = eval_rule_digest(sheet.rules[r], vars, viewports[vp].0, viewports[vp].1, acc)
          r = r + 1
        }
        vp = vp + 1
      }
      i = i + 1
    }
    rep = rep + 1
  }

  acc
}
