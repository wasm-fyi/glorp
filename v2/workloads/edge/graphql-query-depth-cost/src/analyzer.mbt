///|
pub struct FieldCostRule {
  base_cost : Int
  child_type : String
  is_list : Bool
  default_mult : Int
}

///|
pub struct FirewallPolicy {
  max_depth : Int
  max_cost : Int
  max_aliases : Int
  allow_introspection : Bool
  default_list_mult : Int
}

///|
pub enum Verdict {
  Allowed(Int, Int, Int, Int) // (max_depth, total_cost, alias_count, field_count)
  Rejected(Int, Int, Int, Int) // (reason_code, max_depth, total_cost, alias_count)
}
// reason codes: 1=ParseError, 2=FragmentCycle, 3=UnknownFragment, 4=IntrospectionBlocked,
//               5=MaxDepthExceeded, 6=AliasLimitExceeded, 7=MaxCostExceeded

///|
pub type SchemaCostMap = @sorted_map.SortedMap[String, @sorted_map.SortedMap[String, FieldCostRule]]

///|
fn make_type_rules(pairs : Array[(String, FieldCostRule)]) -> @sorted_map.SortedMap[String, FieldCostRule] {
  let mut m = @sorted_map.new()
  for pair in pairs {
    m = m.add(pair.0, pair.1)
  }
  m
}

///|
pub fn build_edge_schema_costs() -> SchemaCostMap {
  let mut s = @sorted_map.new()

  s = s.add("Query", make_type_rules([
    ("viewer", { base_cost: 1, child_type: "User", is_list: false, default_mult: 1 }),
    ("user", { base_cost: 2, child_type: "User", is_list: false, default_mult: 1 }),
    ("organization", { base_cost: 2, child_type: "Organization", is_list: false, default_mult: 1 }),
    ("organizations", { base_cost: 4, child_type: "Organization", is_list: true, default_mult: 10 }),
    ("repository", { base_cost: 2, child_type: "Repository", is_list: false, default_mult: 1 }),
    ("search", { base_cost: 8, child_type: "SearchResult", is_list: true, default_mult: 20 }),
    ("node", { base_cost: 3, child_type: "Node", is_list: false, default_mult: 1 }),
  ]))

  s = s.add("Mutation", make_type_rules([
    ("createIssue", { base_cost: 10, child_type: "Issue", is_list: false, default_mult: 1 }),
    ("addComment", { base_cost: 6, child_type: "Comment", is_list: false, default_mult: 1 }),
  ]))

  s = s.add("User", make_type_rules([
    ("id", { base_cost: 0, child_type: "ID", is_list: false, default_mult: 1 }),
    ("login", { base_cost: 0, child_type: "String", is_list: false, default_mult: 1 }),
    ("email", { base_cost: 1, child_type: "String", is_list: false, default_mult: 1 }),
    ("avatar", { base_cost: 1, child_type: "Avatar", is_list: false, default_mult: 1 }),
    ("repositories", { base_cost: 3, child_type: "Repository", is_list: true, default_mult: 15 }),
    ("followers", { base_cost: 3, child_type: "User", is_list: true, default_mult: 20 }),
    ("organizations", { base_cost: 2, child_type: "Organization", is_list: true, default_mult: 10 }),
  ]))

  s = s.add("Organization", make_type_rules([
    ("id", { base_cost: 0, child_type: "ID", is_list: false, default_mult: 1 }),
    ("name", { base_cost: 0, child_type: "String", is_list: false, default_mult: 1 }),
    ("members", { base_cost: 4, child_type: "User", is_list: true, default_mult: 25 }),
    ("repositories", { base_cost: 4, child_type: "Repository", is_list: true, default_mult: 25 }),
  ]))

  s = s.add("Repository", make_type_rules([
    ("id", { base_cost: 0, child_type: "ID", is_list: false, default_mult: 1 }),
    ("name", { base_cost: 0, child_type: "String", is_list: false, default_mult: 1 }),
    ("owner", { base_cost: 1, child_type: "User", is_list: false, default_mult: 1 }),
    ("issues", { base_cost: 3, child_type: "Issue", is_list: true, default_mult: 20 }),
    ("pullRequests", { base_cost: 4, child_type: "PullRequest", is_list: true, default_mult: 20 }),
    ("stargazers", { base_cost: 3, child_type: "User", is_list: true, default_mult: 25 }),
  ]))

  s = s.add("Issue", make_type_rules([
    ("id", { base_cost: 0, child_type: "ID", is_list: false, default_mult: 1 }),
    ("title", { base_cost: 0, child_type: "String", is_list: false, default_mult: 1 }),
    ("author", { base_cost: 1, child_type: "User", is_list: false, default_mult: 1 }),
    ("comments", { base_cost: 2, child_type: "Comment", is_list: true, default_mult: 15 }),
    ("labels", { base_cost: 1, child_type: "Label", is_list: true, default_mult: 8 }),
  ]))

  s = s.add("PullRequest", make_type_rules([
    ("id", { base_cost: 0, child_type: "ID", is_list: false, default_mult: 1 }),
    ("title", { base_cost: 0, child_type: "String", is_list: false, default_mult: 1 }),
    ("author", { base_cost: 1, child_type: "User", is_list: false, default_mult: 1 }),
    ("reviews", { base_cost: 3, child_type: "Review", is_list: true, default_mult: 10 }),
    ("comments", { base_cost: 2, child_type: "Comment", is_list: true, default_mult: 15 }),
  ]))

  s = s.add("Review", make_type_rules([
    ("author", { base_cost: 1, child_type: "User", is_list: false, default_mult: 1 }),
    ("comments", { base_cost: 2, child_type: "Comment", is_list: true, default_mult: 10 }),
  ]))

  s = s.add("Comment", make_type_rules([
    ("id", { base_cost: 0, child_type: "ID", is_list: false, default_mult: 1 }),
    ("body", { base_cost: 1, child_type: "String", is_list: false, default_mult: 1 }),
    ("author", { base_cost: 1, child_type: "User", is_list: false, default_mult: 1 }),
  ]))

  s
}

///|
fn resolve_bool_val(v : GqlValue, vars : @sorted_map.SortedMap[String, GqlValue]) -> Bool? {
  match v {
    BoolVal(b) => Some(b)
    Var(name) => {
      match vars.get(name) {
        Some(BoolVal(b)) => Some(b)
        _ => None
      }
    }
    _ => None
  }
}

///|
fn resolve_int_val(v : GqlValue, vars : @sorted_map.SortedMap[String, GqlValue]) -> Int? {
  match v {
    IntVal(n) => Some(n)
    Var(name) => {
      match vars.get(name) {
        Some(IntVal(n)) => Some(n)
        _ => None
      }
    }
    _ => None
  }
}

///|
fn is_selection_included(dirs : Array[Directive], vars : @sorted_map.SortedMap[String, GqlValue]) -> Bool {
  for d in dirs {
    if d.name == "skip" {
      for a in d.args {
        if a.name == "if" {
          match resolve_bool_val(a.value, vars) {
            Some(true) => return false
            _ => ()
          }
        }
      }
    } else if d.name == "include" {
      for a in d.args {
        if a.name == "if" {
          match resolve_bool_val(a.value, vars) {
            Some(false) => return false
            _ => ()
          }
        }
      }
    }
  }
  true
}

///|
fn extract_pagination_mult(
  args : Array[Argument],
  vars : @sorted_map.SortedMap[String, GqlValue],
  default_mult : Int,
) -> Int {
  for a in args {
    if a.name == "first" || a.name == "last" || a.name == "limit" || a.name == "take" {
      match resolve_int_val(a.value, vars) {
        Some(n) => {
          let clamped = if n < 1 { 1 } else if n > 500 { 500 } else { n }
          return clamped
        }
        None => ()
      }
    }
  }
  default_mult
}

///|
fn collect_frag_deps(sels : Array[Selection], out : Array[String]) -> Unit {
  for s in sels {
    match s {
      FieldSel(f) => collect_frag_deps(f.selections, out)
      InlineFragmentSel(inf) => collect_frag_deps(inf.selections, out)
      FragmentSpreadSel(fs) => out.push(fs.name)
    }
  }
}

///|
// 3-color DFS cycle check over fragment definition graph: 0=unvisited, 1=visiting, 2=visited
fn check_frag_cycles(frags : @sorted_map.SortedMap[String, FragmentDef]) -> Int {
  let colors : Map[String, Int] = {}
  let mut err = 0

  fn dfs(name : String) -> Unit {
    if err != 0 { return }
    match colors.get(name) {
      Some(1) => { err = 2; return } // CycleDetected
      Some(2) => return
      _ => ()
    }
    match frags.get(name) {
      None => { err = 3; return } // UnknownFragment
      Some(fdef) => {
        colors[name] = 1
        let deps : Array[String] = []
        collect_frag_deps(fdef.selections, deps)
        for dep in deps {
          dfs(dep)
          if err != 0 { return }
        }
        colors[name] = 2
      }
    }
  }

  frags.each(fn(fname, _fdef) {
    if err == 0 {
      dfs(fname)
    }
  })
  err
}

///|
struct EvalStats {
  depth : Int
  cost : Int
  aliases : Int
  fields : Int
  err : Int // 0=ok, 3=UnknownFragment, 4=IntrospectionBlocked
}

///|
fn eval_selections(
  sels : Array[Selection],
  parent_type : String,
  schema : SchemaCostMap,
  frags : @sorted_map.SortedMap[String, FragmentDef],
  vars : @sorted_map.SortedMap[String, GqlValue],
  policy : FirewallPolicy,
  frag_memo : Map[String, (Int, Int, Int, Int)],
) -> EvalStats {
  let mut max_d = 0
  let mut sum_c = 0
  let mut sum_a = 0
  let mut sum_f = 0

  for sel in sels {
    match sel {
      FieldSel(f) => {
        if !is_selection_included(f.directives, vars) {
          continue
        }
        if !policy.allow_introspection && f.name.has_prefix("__") {
          return { depth: max_d, cost: sum_c, aliases: sum_a, fields: sum_f, err: 4 }
        }
        sum_f += 1
        match f.alias_name {
          Some(_) => sum_a += 1
          None => ()
        }

        let rule = match schema.get(parent_type) {
          Some(tmap) => {
            match tmap.get(f.name) {
              Some(r) => r
              None => { base_cost: 1, child_type: "Unknown", is_list: false, default_mult: 1 }
            }
          }
          None => { base_cost: 1, child_type: "Unknown", is_list: false, default_mult: 1 }
        }

        let mult = if rule.is_list {
          extract_pagination_mult(f.args, vars, rule.default_mult)
        } else {
          // Even unknown fields might pass first/limit arguments
          extract_pagination_mult(f.args, vars, 1)
        }

        if f.selections.length() > 0 {
          let sub = eval_selections(f.selections, rule.child_type, schema, frags, vars, policy, frag_memo)
          if sub.err != 0 {
            return sub
          }
          let d = 1 + sub.depth
          if d > max_d { max_d = d }
          let c = rule.base_cost + sub.cost * mult
          sum_c += c
          sum_a += sub.aliases
          sum_f += sub.fields
        } else {
          if max_d < 1 { max_d = 1 }
          sum_c += rule.base_cost
        }
      }
      InlineFragmentSel(inf) => {
        if !is_selection_included(inf.directives, vars) {
          continue
        }
        let tc = match inf.type_cond {
          Some(t) => t
          None => parent_type
        }
        let sub = eval_selections(inf.selections, tc, schema, frags, vars, policy, frag_memo)
        if sub.err != 0 {
          return sub
        }
        if sub.depth > max_d { max_d = sub.depth }
        sum_c += sub.cost
        sum_a += sub.aliases
        sum_f += sub.fields
      }
      FragmentSpreadSel(fs) => {
        if !is_selection_included(fs.directives, vars) {
          continue
        }
        match frags.get(fs.name) {
          None => return { depth: max_d, cost: sum_c, aliases: sum_a, fields: sum_f, err: 3 }
          Some(fdef) => {
            let memo_key = fdef.name + ":" + fdef.type_cond
            let (fd, fc, fa, ff) = match frag_memo.get(memo_key) {
              Some(cached) => cached
              None => {
                let sub = eval_selections(fdef.selections, fdef.type_cond, schema, frags, vars, policy, frag_memo)
                if sub.err != 0 {
                  return sub
                }
                let tuple = (sub.depth, sub.cost, sub.aliases, sub.fields)
                frag_memo[memo_key] = tuple
                tuple
              }
            }
            if fd > max_d { max_d = fd }
            sum_c += fc
            sum_a += fa
            sum_f += ff
          }
        }
      }
    }
  }
  { depth: max_d, cost: sum_c, aliases: sum_a, fields: sum_f, err: 0 }
}

///|
pub fn analyze_query(
  src : String,
  schema : SchemaCostMap,
  base_vars : @sorted_map.SortedMap[String, GqlValue],
  policy : FirewallPolicy,
) -> Verdict {
  let doc = match parse_document(src) {
    Some(d) => d
    None => return Rejected(1, 0, 0, 0)
  }

  let mut frags : @sorted_map.SortedMap[String, FragmentDef] = @sorted_map.new()
  let ops : Array[OperationDef] = []
  for def in doc.definitions {
    match def {
      Frag(f) => frags = frags.add(f.name, f)
      Op(o) => ops.push(o)
    }
  }

  let cycle_err = check_frag_cycles(frags)
  if cycle_err != 0 {
    return Rejected(cycle_err, 0, 0, 0)
  }

  let mut worst_depth = 0
  let mut total_cost = 0
  let mut total_aliases = 0
  let mut total_fields = 0

  for op in ops {
    let mut vars = base_vars
    for vd in op.vars {
      match (vars.get(vd.name), vd.default_val) {
        (None, Some(dv)) => vars = vars.add(vd.name, dv)
        _ => ()
      }
    }
    let root_type = match op.op_type {
      Query => "Query"
      Mutation => "Mutation"
      Subscription => "Subscription"
    }
    let frag_memo : Map[String, (Int, Int, Int, Int)] = {}
    let st = eval_selections(op.selections, root_type, schema, frags, vars, policy, frag_memo)
    if st.err != 0 {
      return Rejected(st.err, st.depth, st.cost, st.aliases)
    }
    if st.depth > worst_depth { worst_depth = st.depth }
    total_cost += st.cost
    total_aliases += st.aliases
    total_fields += st.fields
  }

  if worst_depth > policy.max_depth {
    return Rejected(5, worst_depth, total_cost, total_aliases)
  }
  if total_aliases > policy.max_aliases {
    return Rejected(6, worst_depth, total_cost, total_aliases)
  }
  if total_cost > policy.max_cost {
    return Rejected(7, worst_depth, total_cost, total_aliases)
  }

  Allowed(worst_depth, total_cost, total_aliases, total_fields)
}
