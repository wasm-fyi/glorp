///|
fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn hash_str(h : UInt64, s : String) -> UInt64 {
  let mut acc = fnv_mix(h, s.length().to_uint64())
  for i = 0; i < s.length(); i = i + 1 {
    acc = fnv_mix(acc, s[i].to_uint64())
  }
  acc
}

///|
priv struct SparqlStats {
  mut hash : UInt64
  mut triples : Int
  mut paths : Int
  mut filters : Int
  mut optionals : Int
  vars : @hashset.HashSet[String]
  iris : @hashset.HashSet[String]
}

///|
fn SparqlStats::new() -> SparqlStats {
  {
    hash: 14695981039346656037UL,
    triples: 0,
    paths: 0,
    filters: 0,
    optionals: 0,
    vars: @hashset.HashSet::new(),
    iris: @hashset.HashSet::new(),
  }
}

///|
fn SparqlStats::visit_term(self : SparqlStats, t : Term) -> Unit {
  match t {
    TVar(v) => {
      self.vars.insert(v)
      self.hash = hash_str(fnv_mix(self.hash, 11UL), v)
    }
    TIri(u) => {
      self.iris.insert(u)
      self.hash = hash_str(fnv_mix(self.hash, 12UL), u)
    }
    TPrefixed(p, l) => {
      self.hash = hash_str(hash_str(fnv_mix(self.hash, 13UL), p), l)
    }
    TBlank(b) => self.hash = hash_str(fnv_mix(self.hash, 14UL), b)
    TLiteral(lex, lang, dt) => {
      self.hash = hash_str(fnv_mix(self.hash, 15UL), lex)
      match lang {
        Some(l) => self.hash = hash_str(self.hash, l)
        None => ()
      }
      match dt {
        Some(d) => self.hash = hash_str(self.hash, d)
        None => ()
      }
    }
    TIntLit(v) => self.hash = fnv_mix(self.hash, v.reinterpret_as_uint64())
    TFloatLit(s) => self.hash = hash_str(fnv_mix(self.hash, 16UL), s)
    TBoolLit(b) => self.hash = fnv_mix(self.hash, if b { 17UL } else { 18UL })
    TRdfTypeA => self.hash = fnv_mix(self.hash, 19UL)
    TBlankPropList(pairs) => {
      self.hash = fnv_mix(self.hash, 20UL)
      for kv in pairs {
        self.visit_path(kv.0)
        self.visit_term(kv.1)
      }
    }
    TCollection(items) => {
      self.hash = fnv_mix(self.hash, 21UL)
      for it in items {
        self.visit_term(it)
      }
    }
  }
}

///|
fn SparqlStats::visit_path(self : SparqlStats, p : PropertyPath) -> Unit {
  self.paths += 1
  match p {
    PPLink(t) => self.visit_term(t)
    PPInverse(sub) => {
      self.hash = fnv_mix(self.hash, 31UL)
      self.visit_path(sub)
    }
    PPSeq(a, b) => {
      self.hash = fnv_mix(self.hash, 32UL)
      self.visit_path(a)
      self.visit_path(b)
    }
    PPAlt(a, b) => {
      self.hash = fnv_mix(self.hash, 33UL)
      self.visit_path(a)
      self.visit_path(b)
    }
    PPZeroOrMore(sub) => {
      self.hash = fnv_mix(self.hash, 34UL)
      self.visit_path(sub)
    }
    PPOneOrMore(sub) => {
      self.hash = fnv_mix(self.hash, 35UL)
      self.visit_path(sub)
    }
    PPZeroOrOne(sub) => {
      self.hash = fnv_mix(self.hash, 36UL)
      self.visit_path(sub)
    }
    PPNegatedSet(terms) => {
      self.hash = fnv_mix(self.hash, 37UL)
      for t in terms {
        self.visit_term(t)
      }
    }
  }
}

///|
fn SparqlStats::visit_triple(self : SparqlStats, tp : TriplePattern) -> Unit {
  self.triples += 1
  self.visit_term(tp.subject)
  self.visit_path(tp.predicate)
  self.visit_term(tp.object)
}

///|
fn SparqlStats::visit_filter(self : SparqlStats, fe : FilterExpr) -> Unit {
  match fe {
    FEVar(v) => {
      self.vars.insert(v)
      self.hash = hash_str(fnv_mix(self.hash, 51UL), v)
    }
    FETerm(t) => self.visit_term(t)
    FEBinOp(op, a, b) => {
      self.hash = hash_str(fnv_mix(self.hash, 52UL), op)
      self.visit_filter(a)
      self.visit_filter(b)
    }
    FEUnOp(op, a) => {
      self.hash = hash_str(fnv_mix(self.hash, 53UL), op)
      self.visit_filter(a)
    }
    FECall(fn_name, args) => {
      self.hash = hash_str(fnv_mix(self.hash, 54UL), fn_name)
      for a in args {
        self.visit_filter(a)
      }
    }
    FEExists(gg) => {
      self.hash = fnv_mix(self.hash, 55UL)
      self.visit_group(gg)
    }
    FENotExists(gg) => {
      self.hash = fnv_mix(self.hash, 56UL)
      self.visit_group(gg)
    }
    FEIn(neg, lhs, list) => {
      self.hash = fnv_mix(self.hash, if neg { 57UL } else { 58UL })
      self.visit_filter(lhs)
      for it in list {
        self.visit_filter(it)
      }
    }
  }
}

///|
fn SparqlStats::visit_mods(self : SparqlStats, m : SolutionModifiers) -> Unit {
  for g in m.group_by {
    self.visit_filter(g)
  }
  for h in m.having {
    self.visit_filter(h)
  }
  for o in m.order_by {
    self.hash = fnv_mix(self.hash, if o.desc { 61UL } else { 62UL })
    self.visit_filter(o.expr)
  }
  match m.limit {
    Some(l) => self.hash = fnv_mix(self.hash, l.reinterpret_as_uint64())
    None => ()
  }
  match m.offset {
    Some(o) => self.hash = fnv_mix(self.hash, o.reinterpret_as_uint64())
    None => ()
  }
}

///|
fn SparqlStats::visit_group(self : SparqlStats, gg : GraphGroup) -> Unit {
  match gg {
    GGBgp(tps) => {
      self.hash = fnv_mix(self.hash, 71UL)
      for tp in tps {
        self.visit_triple(tp)
      }
    }
    GGJoin(children) => {
      self.hash = fnv_mix(self.hash, 72UL)
      for c in children {
        self.visit_group(c)
      }
    }
    GGOptional(sub) => {
      self.optionals += 1
      self.hash = fnv_mix(self.hash, 73UL)
      self.visit_group(sub)
    }
    GGUnion(branches) => {
      self.hash = fnv_mix(self.hash, 74UL)
      for b in branches {
        self.visit_group(b)
      }
    }
    GGGraph(t, sub) => {
      self.hash = fnv_mix(self.hash, 75UL)
      self.visit_term(t)
      self.visit_group(sub)
    }
    GGMinus(sub) => {
      self.hash = fnv_mix(self.hash, 76UL)
      self.visit_group(sub)
    }
    GGFilter(fe) => {
      self.filters += 1
      self.hash = fnv_mix(self.hash, 77UL)
      self.visit_filter(fe)
    }
    GGBind(fe, v) => {
      self.vars.insert(v)
      self.hash = hash_str(fnv_mix(self.hash, 78UL), v)
      self.visit_filter(fe)
    }
    GGValues(vars, rows) => {
      self.hash = fnv_mix(self.hash, 79UL)
      for v in vars {
        self.vars.insert(v)
        self.hash = hash_str(self.hash, v)
      }
      for row in rows {
        for cell in row {
          match cell {
            Some(t) => self.visit_term(t)
            None => self.hash = fnv_mix(self.hash, 80UL)
          }
        }
      }
    }
    GGSubSelect(sc, body, mods) => {
      self.hash = fnv_mix(self.hash, 81UL)
      match sc.proj {
        ProjStar => ()
        ProjItems(items) => {
          for it in items {
            self.vars.insert(it.0)
            match it.1 {
              Some(e) => self.visit_filter(e)
              None => ()
            }
          }
        }
      }
      self.visit_group(body)
      self.visit_mods(mods)
    }
  }
}

///|
fn build_sparql_corpus() -> Array[String] {
  let q1 =
    #|BASE <http://example.org/graph/>
    #|PREFIX foaf: <http://xmlns.com/foaf/0.1/>
    #|PREFIX xsd: <http://www.w3.org/2001/XMLSchema#>
    #|PREFIX schema: <https://schema.org/>
    #|SELECT DISTINCT ?person ?name ?friendName ?ageGroup
    #|WHERE {
    #|  ?person a foaf:Person ;
    #|          foaf:name ?name ;
    #|          foaf:knows+ / foaf:name ?friendName ;
    #|          schema:birthDate ?dob .
    #|  OPTIONAL {
    #|    ?person foaf:mbox ?email .
    #|    FILTER (REGEX(STR(?email), "@example\\.org$", "i"))
    #|  }
    #|  BIND(IF(?dob >= "2000-01-01"^^xsd:date, "gen-z", "adult") AS ?ageGroup)
    #|  FILTER (BOUND(?name) && LANG(?name) IN ("en", "en-US") && ?person != <http://example.org/bot>)
    #|}
    #|ORDER BY ASC(?name) DESC(?friendName)
    #|LIMIT 100 OFFSET 20
  let q2 =
    #|PREFIX rdf: <http://www.w3.org/1999/02/22-rdf-syntax-ns#>
    #|PREFIX rdfs: <http://www.w3.org/2000/01/rdf-schema#>
    #|PREFIX org: <http://www.w3.org/ns/org#>
    #|CONSTRUCT {
    #|  ?emp org:memberOf ?org ;
    #|       rdfs:label ?label ;
    #|       org:role [ a org:Role ; rdfs:label ?roleTitle ] .
    #|}
    #|WHERE {
    #|  GRAPH <urn:hr:active> {
    #|    ?emp (org:memberOf|^org:hasMember)+ ?org .
    #|    ?emp !(rdf:type|rdfs:comment) ?label .
    #|    { ?emp org:title ?roleTitle } UNION { ?emp rdfs:label ?roleTitle }
    #|    MINUS { ?emp org:status "terminated"@en }
    #|    FILTER NOT EXISTS { ?org org:archived true }
    #|  }
    #|}
  let q3 =
    #|PREFIX dc: <http://purl.org/dc/elements/1.1/>
    #|PREFIX ex: <http://example.org/ns#>
    #|SELECT ?dept (COUNT(DISTINCT ?emp) AS ?headcount) (AVG(?salary) AS ?avgSal)
    #|WHERE {
    #|  VALUES ?dept { ex:Engineering ex:Research ex:Infra }
    #|  ?emp ex:department ?dept ;
    #|       ex:salary ?salary ;
    #|       ex:tags ( "wasm" "gc" "sparql" ) .
    #|  {
    #|    SELECT ?emp WHERE {
    #|      ?emp ex:active true .
    #|    } LIMIT 500
    #|  }
    #|  FILTER (?salary > 90000 && COALESCE(?bonus, 0) >= 0)
    #|}
    #|GROUP BY ?dept
    #|HAVING (COUNT(?emp) >= 3)
  let q4 =
    #|PREFIX ex: <http://example.org/>
    #|ASK WHERE {
    #|  ?s ex:relA | (ex:relB / ^ex:relC)* ?o .
    #|  ?o ex:score ?sc .
    #|  FILTER (?sc >= 0.85 || ?s = _:bnode1)
    #|}
  [q1, q2, q3, q4]
}

///|
pub fn benchmark() -> UInt64 {
  let corpus = build_sparql_corpus()
  let stats = SparqlStats::new()

  for round = 0; round < 25; round = round + 1 {
    for i = 0; i < corpus.length(); i = i + 1 {
      try {
        let toks = lex_sparql(corpus[i])
        let p = SparqlParser::new(toks)
        let q = p.parse_query()
        match q.base_uri {
          Some(b) => stats.hash = hash_str(stats.hash, b)
          None => ()
        }
        stats.hash = fnv_mix(stats.hash, q.prefixes.length().to_uint64())
        match q.kind {
          QSelect(sc, body, mods) => {
            stats.hash = fnv_mix(stats.hash, if sc.distinct { 1UL } else { 2UL })
            stats.visit_group(body)
            stats.visit_mods(mods)
          }
          QConstruct(tmpl, body, mods) => {
            for tp in tmpl {
              stats.visit_triple(tp)
            }
            stats.visit_group(body)
            stats.visit_mods(mods)
          }
          QAsk(body) => stats.visit_group(body)
        }
      } catch {
        SparqlLexError(_, l, c) => return (0xBAD100000000UL | (l.to_uint64() << 16) | c.to_uint64())
        SparqlParseError(_, l, c) => return (0xBAD200000000UL | (l.to_uint64() << 16) | c.to_uint64())
      }
    }
  }

  let mut out = stats.hash
  out = fnv_mix(out, stats.triples.to_uint64())
  out = fnv_mix(out, stats.paths.to_uint64())
  out = fnv_mix(out, stats.filters.to_uint64())
  out = fnv_mix(out, stats.optionals.to_uint64())
  out = fnv_mix(out, stats.vars.length().to_uint64())
  out = fnv_mix(out, stats.iris.length().to_uint64())
  out
}
