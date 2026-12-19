// openCypher AST Visitor, Scope Analyzer & Digest Hasher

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

fn bind_var(scope : Array[String], v : String?) -> Unit {
  match v {
    Some(name) => scope.push(name)
    None => ()
  }
}

fn is_bound(scope : Array[String], name : String) -> Bool {
  let mut i = 0
  while i < scope.length() {
    if scope[i] == name {
      return true
    }
    i = i + 1
  }
  false
}

fn digest_expr(e : CyExpr, scope : Array[String], h_in : UInt64) -> UInt64 {
  let mut h = h_in
  match e {
    LitInt(v) => h = fnv_mix(h, v.reinterpret_as_uint64())
    LitFloat(v) => h = fnv_mix(h, v.to_int().to_uint64())
    LitStr(s) => h = hash_str(h, s)
    LitBool(b) => h = fnv_mix(h, if b { 11UL } else { 13UL })
    LitNull => h = fnv_mix(h, 17UL)
    VarRef(v) => {
      h = hash_str(h, v)
      h = fnv_mix(h, if is_bound(scope, v) { 101UL } else { 103UL })
    }
    ParamRef(p) => h = hash_str(h, p)
    PropAccess(obj, prop) => {
      h = digest_expr(obj, scope, h)
      h = hash_str(h, prop)
    }
    Subscript(arr, idx) => {
      h = digest_expr(arr, scope, h)
      h = digest_expr(idx, scope, h)
    }
    ListSlice(arr, lo, hi) => {
      h = digest_expr(arr, scope, h)
      match lo { Some(l) => h = digest_expr(l, scope, h); None => () }
      match hi { Some(r) => h = digest_expr(r, scope, h); None => () }
    }
    ListLit(xs) => {
      h = fnv_mix(h, xs.length().to_uint64())
      for i = 0; i < xs.length(); i = i + 1 {
        h = digest_expr(xs[i], scope, h)
      }
    }
    MapLit(kvs) => {
      h = fnv_mix(h, kvs.length().to_uint64())
      for i = 0; i < kvs.length(); i = i + 1 {
        h = hash_str(h, kvs[i].0)
        h = digest_expr(kvs[i].1, scope, h)
      }
    }
    FuncCall(name, dist, args) => {
      h = hash_str(h, name)
      h = fnv_mix(h, if dist { 1UL } else { 0UL })
      for i = 0; i < args.length(); i = i + 1 {
        h = digest_expr(args[i], scope, h)
      }
    }
    CountStar => h = fnv_mix(h, 0xC001UL)
    Unary(op, inner) => {
      let tag = match op { UnNot => 1UL; UnNeg => 2UL; UnIsNull => 3UL; UnIsNotNull => 4UL }
      h = fnv_mix(h, tag)
      h = digest_expr(inner, scope, h)
    }
    Binary(op, l, r) => {
      let tag : UInt64 = match op {
        OpOr => 10UL; OpXor => 11UL; OpAnd => 12UL; OpEq => 13UL; OpNeq => 14UL
        OpRegex => 15UL; OpLt => 16UL; OpLte => 17UL; OpGt => 18UL; OpGte => 19UL
        OpIn => 20UL; OpStartsWith => 21UL; OpEndsWith => 22UL; OpContains => 23UL
        OpAdd => 24UL; OpSub => 25UL; OpMul => 26UL; OpDiv => 27UL; OpMod => 28UL; OpPow => 29UL
      }
      h = fnv_mix(h, tag)
      h = digest_expr(l, scope, h)
      h = digest_expr(r, scope, h)
    }
    CaseExpr(subj, whens, els) => {
      match subj { Some(s) => h = digest_expr(s, scope, h); None => () }
      for i = 0; i < whens.length(); i = i + 1 {
        h = digest_expr(whens[i].0, scope, h)
        h = digest_expr(whens[i].1, scope, h)
      }
      match els { Some(e) => h = digest_expr(e, scope, h); None => () }
    }
    ListComp(v, list_e, cond, map_e) => {
      let sub_scope = scope.copy()
      sub_scope.push(v)
      h = hash_str(h, v)
      h = digest_expr(list_e, scope, h)
      match cond { Some(c) => h = digest_expr(c, sub_scope, h); None => () }
      match map_e { Some(m) => h = digest_expr(m, sub_scope, h); None => () }
    }
    PatternPred(chain) => h = digest_chain(chain, scope, h)
  }
  h
}

fn digest_node(n : NodePattern, scope : Array[String], h_in : UInt64) -> UInt64 {
  let mut h = h_in
  bind_var(scope, n.var_name)
  match n.var_name { Some(v) => h = hash_str(h, v); None => () }
  for i = 0; i < n.labels.length(); i = i + 1 {
    h = hash_str(h, n.labels[i])
  }
  for i = 0; i < n.props.length(); i = i + 1 {
    h = hash_str(h, n.props[i].0)
    h = digest_expr(n.props[i].1, scope, h)
  }
  h
}

fn digest_chain(ch : PatternChain, scope : Array[String], h_in : UInt64) -> UInt64 {
  let mut h = digest_node(ch.start, scope, h_in)
  for i = 0; i < ch.steps.length(); i = i + 1 {
    let st = ch.steps[i]
    bind_var(scope, st.rel.var_name)
    let dtag = match st.rel.dir { Outgoing => 1UL; Incoming => 2UL; Undirected => 3UL }
    h = fnv_mix(h, dtag)
    for t = 0; t < st.rel.rel_types.length(); t = t + 1 {
      h = hash_str(h, st.rel.rel_types[t])
    }
    match st.rel.range {
      Some(r) => {
        h = fnv_mix(h, (r.min_hops.unwrap_or(1) * 97 + r.max_hops.unwrap_or(999)).to_uint64())
      }
      None => ()
    }
    for p = 0; p < st.rel.props.length(); p = p + 1 {
      h = hash_str(h, st.rel.props[p].0)
      h = digest_expr(st.rel.props[p].1, scope, h)
    }
    h = digest_node(st.node, scope, h)
  }
  h
}

fn digest_pattern_part(pp : PatternPart, scope : Array[String], h_in : UInt64) -> UInt64 {
  let mut h = h_in
  match pp {
    PlainPattern(pv, ch) => {
      bind_var(scope, pv)
      h = digest_chain(ch, scope, h)
    }
    ShortestPattern(pv, all_s, ch) => {
      bind_var(scope, pv)
      h = fnv_mix(h, if all_s { 71UL } else { 73UL })
      h = digest_chain(ch, scope, h)
    }
  }
  h
}

fn digest_single_query(sq : SingleQuery, h_in : UInt64) -> UInt64 {
  let mut h = h_in
  let mut scope : Array[String] = []
  for i = 0; i < sq.clauses.length(); i = i + 1 {
    match sq.clauses[i] {
      MatchClause(opt, pats, wh) => {
        h = fnv_mix(h, if opt { 201UL } else { 202UL })
        for p = 0; p < pats.length(); p = p + 1 {
          h = digest_pattern_part(pats[p], scope, h)
        }
        match wh { Some(w) => h = digest_expr(w, scope, h); None => () }
      }
      UnwindClause(e, v) => {
        h = digest_expr(e, scope, h)
        scope.push(v)
        h = hash_str(h, v)
      }
      WithClause(dist, items, ord, sk, lm, wh) => {
        h = fnv_mix(h, if dist { 301UL } else { 302UL })
        let next_scope : Array[String] = []
        for k = 0; k < items.length(); k = k + 1 {
          h = digest_expr(items[k].expr, scope, h)
          match items[k].alias_name {
            Some(a) => next_scope.push(a)
            None =>
              match items[k].expr {
                VarRef(v) => next_scope.push(v)
                _ => ()
              }
          }
        }
        scope = next_scope
        for o = 0; o < ord.length(); o = o + 1 {
          h = digest_expr(ord[o].expr, scope, h)
          h = fnv_mix(h, if ord[o].desc { 1UL } else { 0UL })
        }
        match sk { Some(s) => h = digest_expr(s, scope, h); None => () }
        match lm { Some(l) => h = digest_expr(l, scope, h); None => () }
        match wh { Some(w) => h = digest_expr(w, scope, h); None => () }
      }
      ReturnClause(dist, items, ord, sk, lm) => {
        h = fnv_mix(h, if dist { 401UL } else { 402UL })
        for k = 0; k < items.length(); k = k + 1 {
          h = digest_expr(items[k].expr, scope, h)
          match items[k].alias_name { Some(a) => h = hash_str(h, a); None => () }
        }
        for o = 0; o < ord.length(); o = o + 1 {
          h = digest_expr(ord[o].expr, scope, h)
        }
        match sk { Some(s) => h = digest_expr(s, scope, h); None => () }
        match lm { Some(l) => h = digest_expr(l, scope, h); None => () }
      }
      CreateClause(pats) =>
        for p = 0; p < pats.length(); p = p + 1 {
          h = digest_pattern_part(pats[p], scope, h)
        }
      MergeClause(pat, acts) => {
        h = digest_pattern_part(pat, scope, h)
        for a = 0; a < acts.length(); a = a + 1 {
          match acts[a] {
            OnCreate(items) => {
              h = fnv_mix(h, 551UL)
              for s = 0; s < items.length(); s = s + 1 {
                match items[s] {
                  SetProp(target, prop, val) => {
                    h = digest_expr(target, scope, h)
                    h = hash_str(h, prop)
                    h = digest_expr(val, scope, h)
                  }
                  SetAddMap(vn, val) => {
                    h = hash_str(h, vn)
                    h = digest_expr(val, scope, h)
                  }
                  SetLabel(vn, lbls) => {
                    h = hash_str(h, vn)
                    h = fnv_mix(h, lbls.length().to_uint64())
                  }
                }
              }
            }
            OnMatch(items) => {
              h = fnv_mix(h, 552UL)
              for s = 0; s < items.length(); s = s + 1 {
                match items[s] {
                  SetProp(target, prop, val) => {
                    h = digest_expr(target, scope, h)
                    h = hash_str(h, prop)
                    h = digest_expr(val, scope, h)
                  }
                  SetAddMap(vn, val) => {
                    h = hash_str(h, vn)
                    h = digest_expr(val, scope, h)
                  }
                  SetLabel(vn, lbls) => {
                    h = hash_str(h, vn)
                    h = fnv_mix(h, lbls.length().to_uint64())
                  }
                }
              }
            }
          }
        }
      }
      SetClause(items) => {
        for s = 0; s < items.length(); s = s + 1 {
          match items[s] {
            SetProp(target, prop, val) => {
              h = digest_expr(target, scope, h)
              h = hash_str(h, prop)
              h = digest_expr(val, scope, h)
            }
            SetAddMap(vn, val) => {
              h = hash_str(h, vn)
              h = digest_expr(val, scope, h)
            }
            SetLabel(vn, lbls) => {
              h = hash_str(h, vn)
              h = fnv_mix(h, lbls.length().to_uint64())
            }
          }
        }
      }
      DeleteClause(det, targets) => {
        h = fnv_mix(h, if det { 501UL } else { 502UL })
        for t = 0; t < targets.length(); t = t + 1 {
          h = digest_expr(targets[t], scope, h)
        }
      }
      CallClause(proc_name, args, yields) => {
        h = hash_str(h, proc_name)
        for a = 0; a < args.length(); a = a + 1 {
          h = digest_expr(args[a], scope, h)
        }
        for y = 0; y < yields.length(); y = y + 1 {
          scope.push(yields[y])
        }
      }
    }
  }
  h
}

fn digest_query(q : CyQuery, h_in : UInt64) -> UInt64 {
  match q {
    Single(sq) => digest_single_query(sq, h_in)
    Union(sq, all, rest) => {
      let h1 = digest_single_query(sq, fnv_mix(h_in, if all { 601UL } else { 602UL }))
      digest_query(rest, h1)
    }
  }
}

pub fn benchmark() -> UInt64 {
  let queries : Array[String] = [
    "MATCH (a:Person {active: true})-[r:KNOWS|FOLLOWS*1..3]->(b:Person) WHERE a.age >= 21 AND NOT (b)-[:BLOCKED]->(a) RETURN b.name AS friend, count(r) AS hops ORDER BY hops DESC LIMIT 25",
    "MATCH p = shortestPath((src:Station {code: $from})-[:RAIL|SUBWAY*..12]->(dst:Station {code: $to})) WHERE ALL_OK IS NULL RETURN p, length(p) AS steps",
    "UNWIND $batch AS row MERGE (u:User {id: row.id}) ON CREATE SET u.created = timestamp(), u:Verified ON MATCH SET u.seen = row.ts RETURN u.id",
    "MATCH (o:Order)-[:CONTAINS]->(item:Product)<-[:SUPPLIES]-(v:Vendor) WITH v, sum(item.price * 1.08) AS gross, collect(DISTINCT o.id) AS orders WHERE gross > 1000.0 RETURN v.name, gross, orders[0..5]",
    "MATCH (c:Commit)-[:PARENT*2..5]->(anc:Commit) OPTIONAL MATCH (anc)<-[:AUTHORED]-(dev:Developer) WHERE dev.email =~ '.*@wasm\\\\.fyi$' RETURN c.sha, [x IN collect(dev.handle) WHERE x IS NOT NULL | toUpper(x)] AS authors",
    "MATCH (n:Service) WITH n, CASE WHEN n.latency < 50 THEN 'fast' WHEN n.latency < 200 THEN 'ok' ELSE 'slow' END AS tier WHERE tier <> 'fast' RETURN n.name, tier SKIP 10 LIMIT 50",
    "CALL db.index.fulltext.queryNodes('docs', $q) YIELD node, score MATCH (node)-[:TAGGED]->(t:Tag) RETURN node.title, score, collect(t.name) AS tags",
    "MATCH (a:Account)-[tx:TRANSFER*1..4]->(b:Account) WHERE tx_ok = true AND a.risk + b.risk >= 50 XOR a.frozen RETURN a.id, b.id UNION ALL MATCH (a:Account) WHERE a.flagged = true RETURN a.id, a.id",
    "MATCH (tmp:TempSession) WHERE tmp.expires < $now DETACH DELETE tmp",
    "CREATE (root:Org {name: 'Acme'})-[:OWNS]->(div:Division {code: 'R&D'}) RETURN root, div",
  ]

  let mut h : UInt64 = 0xCBF29CE484222325UL
  let mut rep = 0
  while rep < 5 {
    let mut i = 0
    while i < queries.length() {
      let (ast, errs) = parse_cypher_query(queries[i])
      if errs != 0 {
        return 0xBAD0000000000000UL | errs.to_uint64()
      }
      h = digest_query(ast, h)
      i = i + 1
    }
    rep = rep + 1
  }
  h
}
