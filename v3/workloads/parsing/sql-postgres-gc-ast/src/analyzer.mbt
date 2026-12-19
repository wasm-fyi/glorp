pub struct AstStats {
  mut nodes : Int
  mut max_depth : Int
  mut cte_count : Int
  mut window_count : Int
  mut lateral_count : Int
  mut jsonb_ops : Int
  mut returning_cols : Int
  mut ddl_constraints : Int
  mut join_count : Int
  mut recovered_errs : Int
}

fn AstStats::new() -> AstStats {
  {
    nodes: 0,
    max_depth: 0,
    cte_count: 0,
    window_count: 0,
    lateral_count: 0,
    jsonb_ops: 0,
    returning_cols: 0,
    ddl_constraints: 0,
    join_count: 0,
    recovered_errs: 0,
  }
}

fn AstStats::visit(self : AstStats, depth : Int) -> Unit {
  self.nodes = self.nodes + 1
  if depth > self.max_depth {
    self.max_depth = depth
  }
}

fn emit_str(buf : @buffer.Buffer, s : String) -> Unit {
  let n = s.length()
  let mut i = 0
  while i < n {
    buf.write_byte((s.unsafe_get(i).to_int() & 0xFF).to_byte())
    i = i + 1
  }
}

fn emit_tag(buf : @buffer.Buffer, tag : Int) -> Unit {
  buf.write_byte((tag & 0xFF).to_byte())
}

fn analyze_frame_bound(
  b : FrameBound,
  depth : Int,
  st : AstStats,
  buf : @buffer.Buffer,
) -> Unit {
  match b {
    UnboundedPreceding => emit_tag(buf, 0x31)
    Preceding(e) => {
      emit_tag(buf, 0x32)
      analyze_expr(e, depth + 1, st, buf)
    }
    CurrentRow => emit_tag(buf, 0x33)
    Following(e) => {
      emit_tag(buf, 0x34)
      analyze_expr(e, depth + 1, st, buf)
    }
    UnboundedFollowing => emit_tag(buf, 0x35)
  }
}

fn analyze_window_spec(
  ws : WindowSpec,
  depth : Int,
  st : AstStats,
  buf : @buffer.Buffer,
) -> Unit {
  st.visit(depth)
  st.window_count = st.window_count + 1
  emit_tag(buf, 0x40)
  match ws.name {
    Some(n) => emit_str(buf, n)
    None => ()
  }
  match ws.base_window {
    Some(b) => emit_str(buf, b)
    None => ()
  }
  let mut i = 0
  while i < ws.partition_by.length() {
    analyze_expr(ws.partition_by[i], depth + 1, st, buf)
    i = i + 1
  }
  i = 0
  while i < ws.order_by.length() {
    let oi = ws.order_by[i]
    analyze_expr(oi.expr, depth + 1, st, buf)
    emit_tag(buf, if oi.desc { 0x41 } else { 0x42 })
    i = i + 1
  }
  match ws.frame {
    Some(f) => {
      emit_tag(
        buf,
        match f.units {
          Rows => 0x43
          Range => 0x44
          Groups => 0x45
        },
      )
      analyze_frame_bound(f.start_bound, depth + 1, st, buf)
      match f.end_bound {
        Some(eb) => analyze_frame_bound(eb, depth + 1, st, buf)
        None => ()
      }
      emit_tag(
        buf,
        match f.exclusion {
          NoOthers => 0x46
          CurrentRow => 0x47
          Group => 0x48
          Ties => 0x49
        },
      )
    }
    None => ()
  }
}

fn analyze_expr(
  e : Expr,
  depth : Int,
  st : AstStats,
  buf : @buffer.Buffer,
) -> Unit {
  st.visit(depth)
  match e {
    Ident(s) => {
      emit_tag(buf, 0x10)
      emit_str(buf, s)
    }
    CompoundIdent(parts) => {
      emit_tag(buf, 0x11)
      let mut i = 0
      while i < parts.length() {
        emit_str(buf, parts[i])
        emit_tag(buf, 0x2E)
        i = i + 1
      }
    }
    IntLit(v) => {
      emit_tag(buf, 0x12)
      buf.write_int64_le(v)
    }
    FloatLit(s) => {
      emit_tag(buf, 0x13)
      emit_str(buf, s)
    }
    StrLit(s) => {
      emit_tag(buf, 0x14)
      emit_str(buf, s)
    }
    BoolLit(b) => emit_tag(buf, if b { 0x15 } else { 0x16 })
    NullLit => emit_tag(buf, 0x17)
    Param(p) => {
      emit_tag(buf, 0x18)
      buf.write_int_le(p)
    }
    Unary(op, inner) => {
      emit_tag(
        buf,
        match op {
          Neg => 0x19
          Pos => 0x1A
          LogicalNot => 0x1B
        },
      )
      analyze_expr(inner, depth + 1, st, buf)
    }
    Binary(op, l, r) => {
      let op_id : Int = match op {
        Add => 1
        Sub => 2
        Mul => 3
        Div => 4
        Mod => 5
        Pow => 6
        Concat => 7
        Eq => 8
        Neq => 9
        Lt => 10
        Lte => 11
        Gt => 12
        Gte => 13
        And => 14
        Or => 15
        Like => 16
        NotLike => 17
        ILike => 18
        NotILike => 19
        SimilarTo => 20
        RegexMatch => 21
        RegexIMatch => 22
        RegexNotMatch => 23
        JsonArrow => {
          st.jsonb_ops = st.jsonb_ops + 1
          24
        }
        JsonArrowText => {
          st.jsonb_ops = st.jsonb_ops + 1
          25
        }
        JsonHashArrow => {
          st.jsonb_ops = st.jsonb_ops + 1
          26
        }
        JsonHashArrowText => {
          st.jsonb_ops = st.jsonb_ops + 1
          27
        }
        JsonContains => {
          st.jsonb_ops = st.jsonb_ops + 1
          28
        }
        JsonContained => {
          st.jsonb_ops = st.jsonb_ops + 1
          29
        }
        JsonExists => {
          st.jsonb_ops = st.jsonb_ops + 1
          30
        }
        JsonExistsAny => {
          st.jsonb_ops = st.jsonb_ops + 1
          31
        }
        JsonExistsAll => {
          st.jsonb_ops = st.jsonb_ops + 1
          32
        }
      }
      emit_tag(buf, 0x1C)
      emit_tag(buf, op_id)
      analyze_expr(l, depth + 1, st, buf)
      analyze_expr(r, depth + 1, st, buf)
    }
    TypeCast(inner, ty) => {
      emit_tag(buf, 0x1D)
      analyze_expr(inner, depth + 1, st, buf)
      emit_str(buf, ty)
    }
    ArrayLit(elems) => {
      emit_tag(buf, 0x1E)
      let mut i = 0
      while i < elems.length() {
        analyze_expr(elems[i], depth + 1, st, buf)
        i = i + 1
      }
    }
    ArrayIndex(arr, idx) => {
      emit_tag(buf, 0x1F)
      analyze_expr(arr, depth + 1, st, buf)
      analyze_expr(idx, depth + 1, st, buf)
    }
    FuncCall(name, args, is_dist, filt, over) => {
      emit_tag(buf, 0x20)
      emit_str(buf, name)
      emit_tag(buf, if is_dist { 1 } else { 0 })
      let mut i = 0
      while i < args.length() {
        analyze_expr(args[i], depth + 1, st, buf)
        i = i + 1
      }
      match filt {
        Some(fe) => {
          emit_tag(buf, 0x21)
          analyze_expr(fe, depth + 1, st, buf)
        }
        None => ()
      }
      match over {
        Some(Named(wn)) => {
          st.window_count = st.window_count + 1
          emit_tag(buf, 0x22)
          emit_str(buf, wn)
        }
        Some(Inline(ws)) => analyze_window_spec(ws, depth + 1, st, buf)
        None => ()
      }
    }
    CaseWhen(op, branches, else_br) => {
      emit_tag(buf, 0x23)
      match op {
        Some(oe) => analyze_expr(oe, depth + 1, st, buf)
        None => ()
      }
      let mut i = 0
      while i < branches.length() {
        let (c, v) = branches[i]
        analyze_expr(c, depth + 1, st, buf)
        analyze_expr(v, depth + 1, st, buf)
        i = i + 1
      }
      match else_br {
        Some(eb) => analyze_expr(eb, depth + 1, st, buf)
        None => ()
      }
    }
    Between(x, lo, hi, neg) => {
      emit_tag(buf, if neg { 0x24 } else { 0x25 })
      analyze_expr(x, depth + 1, st, buf)
      analyze_expr(lo, depth + 1, st, buf)
      analyze_expr(hi, depth + 1, st, buf)
    }
    InList(x, list, neg) => {
      emit_tag(buf, if neg { 0x26 } else { 0x27 })
      analyze_expr(x, depth + 1, st, buf)
      let mut i = 0
      while i < list.length() {
        analyze_expr(list[i], depth + 1, st, buf)
        i = i + 1
      }
    }
    InSubquery(x, q, neg) => {
      emit_tag(buf, if neg { 0x28 } else { 0x29 })
      analyze_expr(x, depth + 1, st, buf)
      analyze_select(q, depth + 1, st, buf)
    }
    IsNull(x, neg) => {
      emit_tag(buf, if neg { 0x2A } else { 0x2B })
      analyze_expr(x, depth + 1, st, buf)
    }
    Exists(q, neg) => {
      emit_tag(buf, if neg { 0x2C } else { 0x2D })
      analyze_select(q, depth + 1, st, buf)
    }
    SubqueryExpr(q) => {
      emit_tag(buf, 0x2F)
      analyze_select(q, depth + 1, st, buf)
    }
    Extract(f, x) => {
      emit_tag(buf, 0x30)
      emit_str(buf, f)
      analyze_expr(x, depth + 1, st, buf)
    }
    Coalesce(xs) => {
      emit_tag(buf, 0x36)
      let mut i = 0
      while i < xs.length() {
        analyze_expr(xs[i], depth + 1, st, buf)
        i = i + 1
      }
    }
    RowExpr(xs) => {
      emit_tag(buf, 0x37)
      let mut i = 0
      while i < xs.length() {
        analyze_expr(xs[i], depth + 1, st, buf)
        i = i + 1
      }
    }
  }
}

fn analyze_select_items(
  items : Array[SelectItem],
  depth : Int,
  st : AstStats,
  buf : @buffer.Buffer,
) -> Unit {
  let mut i = 0
  while i < items.length() {
    match items[i] {
      Wildcard => emit_tag(buf, 0x50)
      QualifiedWildcard(q) => {
        emit_tag(buf, 0x51)
        emit_str(buf, q)
      }
      ExprItem(e, al) => {
        emit_tag(buf, 0x52)
        analyze_expr(e, depth + 1, st, buf)
        match al {
          Some(a) => emit_str(buf, a)
          None => ()
        }
      }
    }
    i = i + 1
  }
}

fn analyze_table_ref(
  tr : TableRef,
  depth : Int,
  st : AstStats,
  buf : @buffer.Buffer,
) -> Unit {
  st.visit(depth)
  match tr {
    BaseTable(sch, name, al) => {
      emit_tag(buf, 0x60)
      match sch {
        Some(s) => emit_str(buf, s)
        None => ()
      }
      emit_str(buf, name)
      match al {
        Some(a) => emit_str(buf, a)
        None => ()
      }
    }
    SubqueryTable(q, al, lat) => {
      if lat {
        st.lateral_count = st.lateral_count + 1
      }
      emit_tag(buf, if lat { 0x61 } else { 0x62 })
      analyze_select(q, depth + 1, st, buf)
      match al {
        Some(a) => emit_str(buf, a)
        None => ()
      }
    }
    TableFunc(name, args, al, lat, ord) => {
      if lat {
        st.lateral_count = st.lateral_count + 1
      }
      emit_tag(buf, if ord { 0x63 } else { 0x64 })
      emit_str(buf, name)
      let mut i = 0
      while i < args.length() {
        analyze_expr(args[i], depth + 1, st, buf)
        i = i + 1
      }
      match al {
        Some(a) => emit_str(buf, a)
        None => ()
      }
    }
    JoinTable(jk, l, r, on_c, ucols) => {
      st.join_count = st.join_count + 1
      emit_tag(
        buf,
        match jk {
          Inner => 0x65
          Left => 0x66
          Right => 0x67
          Full => 0x68
          Cross => 0x69
        },
      )
      analyze_table_ref(l, depth + 1, st, buf)
      analyze_table_ref(r, depth + 1, st, buf)
      match on_c {
        Some(e) => analyze_expr(e, depth + 1, st, buf)
        None => ()
      }
      let mut i = 0
      while i < ucols.length() {
        emit_str(buf, ucols[i])
        i = i + 1
      }
    }
  }
}

fn analyze_ctes(
  ctes : Array[CteItem],
  recursive : Bool,
  depth : Int,
  st : AstStats,
  buf : @buffer.Buffer,
) -> Unit {
  if ctes.length() == 0 {
    return
  }
  emit_tag(buf, if recursive { 0x70 } else { 0x71 })
  let scope : Map[String, Int] = Map([])
  let mut i = 0
  while i < ctes.length() {
    let c = ctes[i]
    st.cte_count = st.cte_count + 1
    scope.set(c.name, i + 1)
    emit_str(buf, c.name)
    emit_tag(
      buf,
      match c.materialized {
        MatDefault => 0
        Materialized => 1
        NotMaterialized => 2
      },
    )
    analyze_select(c.query, depth + 1, st, buf)
    i = i + 1
  }
  buf.write_int_le(scope.length())
}

fn analyze_select(
  s : SelectStmt,
  depth : Int,
  st : AstStats,
  buf : @buffer.Buffer,
) -> Unit {
  st.visit(depth)
  emit_tag(buf, 0x80)
  analyze_ctes(s.ctes, s.recursive, depth + 1, st, buf)
  if s.distinct {
    emit_tag(buf, 0x81)
  }
  let mut i = 0
  while i < s.distinct_on.length() {
    analyze_expr(s.distinct_on[i], depth + 1, st, buf)
    i = i + 1
  }
  analyze_select_items(s.projection, depth + 1, st, buf)
  i = 0
  while i < s.from_list.length() {
    analyze_table_ref(s.from_list[i], depth + 1, st, buf)
    i = i + 1
  }
  match s.where_clause {
    Some(w) => analyze_expr(w, depth + 1, st, buf)
    None => ()
  }
  i = 0
  while i < s.group_by.length() {
    analyze_expr(s.group_by[i], depth + 1, st, buf)
    i = i + 1
  }
  match s.having {
    Some(h) => analyze_expr(h, depth + 1, st, buf)
    None => ()
  }
  i = 0
  while i < s.windows.length() {
    analyze_window_spec(s.windows[i], depth + 1, st, buf)
    i = i + 1
  }
  match s.set_op {
    Some(so) => {
      emit_tag(
        buf,
        match so.op {
          Union => if so.all { 0x82 } else { 0x83 }
          Intersect => if so.all { 0x84 } else { 0x85 }
          Except => if so.all { 0x86 } else { 0x87 }
        },
      )
      analyze_select(so.right, depth + 1, st, buf)
    }
    None => ()
  }
  i = 0
  while i < s.order_by.length() {
    analyze_expr(s.order_by[i].expr, depth + 1, st, buf)
    i = i + 1
  }
  match s.limit {
    Some(l) => analyze_expr(l, depth + 1, st, buf)
    None => ()
  }
  match s.offset {
    Some(o) => analyze_expr(o, depth + 1, st, buf)
    None => ()
  }
  match s.locking {
    Some(lk) => emit_tag(buf, (if lk.for_update { 2 } else { 0 }) + (if lk.skip_locked { 1 } else { 0 }))
    None => ()
  }
}

fn analyze_constraint(
  c : ColConstraint,
  depth : Int,
  st : AstStats,
  buf : @buffer.Buffer,
) -> Unit {
  st.ddl_constraints = st.ddl_constraints + 1
  match c {
    NotNull => emit_tag(buf, 0xA0)
    PrimaryKey => emit_tag(buf, 0xA1)
    Unique => emit_tag(buf, 0xA2)
    DefaultVal(e) => {
      emit_tag(buf, 0xA3)
      analyze_expr(e, depth + 1, st, buf)
    }
    CheckExpr(e) => {
      emit_tag(buf, 0xA4)
      analyze_expr(e, depth + 1, st, buf)
    }
    References(t, col) => {
      emit_tag(buf, 0xA5)
      emit_str(buf, t)
      match col {
        Some(cn) => emit_str(buf, cn)
        None => ()
      }
    }
    GeneratedAlways(e) => {
      emit_tag(buf, 0xA6)
      analyze_expr(e, depth + 1, st, buf)
    }
  }
}

fn analyze_statement(
  stmt : Statement,
  st : AstStats,
  buf : @buffer.Buffer,
) -> Unit {
  match stmt {
    Select(s) => analyze_select(s, 1, st, buf)
    Insert(ins) => {
      st.visit(1)
      emit_tag(buf, 0x90)
      analyze_ctes(ins.ctes, ins.recursive, 2, st, buf)
      emit_str(buf, ins.table_name)
      match ins.source {
        ValuesRows(rows) => {
          let mut r = 0
          while r < rows.length() {
            let mut c = 0
            while c < rows[r].length() {
              analyze_expr(rows[r][c], 2, st, buf)
              c = c + 1
            }
            r = r + 1
          }
        }
        QuerySource(q) => analyze_select(q, 2, st, buf)
      }
      match ins.conflict_action {
        Some(DoNothing) => emit_tag(buf, 0x91)
        Some(DoUpdate(assigns, wh)) => {
          emit_tag(buf, 0x92)
          let mut i = 0
          while i < assigns.length() {
            let (col, e) = assigns[i]
            emit_str(buf, col)
            analyze_expr(e, 2, st, buf)
            i = i + 1
          }
          match wh {
            Some(w) => analyze_expr(w, 2, st, buf)
            None => ()
          }
        }
        None => ()
      }
      st.returning_cols = st.returning_cols + ins.returning.length()
      analyze_select_items(ins.returning, 2, st, buf)
    }
    Update(upd) => {
      st.visit(1)
      emit_tag(buf, 0x93)
      analyze_ctes(upd.ctes, upd.recursive, 2, st, buf)
      emit_str(buf, upd.table_name)
      let mut i = 0
      while i < upd.assignments.length() {
        let (col, e) = upd.assignments[i]
        emit_str(buf, col)
        analyze_expr(e, 2, st, buf)
        i = i + 1
      }
      i = 0
      while i < upd.from_list.length() {
        analyze_table_ref(upd.from_list[i], 2, st, buf)
        i = i + 1
      }
      match upd.where_clause {
        Some(w) => analyze_expr(w, 2, st, buf)
        None => ()
      }
      st.returning_cols = st.returning_cols + upd.returning.length()
      analyze_select_items(upd.returning, 2, st, buf)
    }
    Delete(del) => {
      st.visit(1)
      emit_tag(buf, 0x94)
      analyze_ctes(del.ctes, del.recursive, 2, st, buf)
      emit_str(buf, del.table_name)
      let mut i = 0
      while i < del.using_list.length() {
        analyze_table_ref(del.using_list[i], 2, st, buf)
        i = i + 1
      }
      match del.where_clause {
        Some(w) => analyze_expr(w, 2, st, buf)
        None => ()
      }
      st.returning_cols = st.returning_cols + del.returning.length()
      analyze_select_items(del.returning, 2, st, buf)
    }
    CreateTable(ct) => {
      st.visit(1)
      emit_tag(buf, 0x95)
      emit_str(buf, ct.name)
      let mut i = 0
      while i < ct.columns.length() {
        let col = ct.columns[i]
        emit_str(buf, col.name)
        emit_str(buf, col.type_name)
        let mut j = 0
        while j < col.constraints.length() {
          analyze_constraint(col.constraints[j], 2, st, buf)
          j = j + 1
        }
        i = i + 1
      }
      i = 0
      while i < ct.table_constraints.length() {
        let (_, c) = ct.table_constraints[i]
        analyze_constraint(c, 2, st, buf)
        i = i + 1
      }
      match ct.partition_by {
        Some((strat, keys)) => {
          emit_str(buf, strat)
          let mut k = 0
          while k < keys.length() {
            analyze_expr(keys[k], 2, st, buf)
            k = k + 1
          }
        }
        None => ()
      }
    }
    CreateIndex(ci) => {
      st.visit(1)
      emit_tag(buf, 0x96)
      emit_str(buf, ci.name)
      emit_str(buf, ci.table_name)
      emit_str(buf, ci.method_name)
      let mut i = 0
      while i < ci.exprs.length() {
        analyze_expr(ci.exprs[i], 2, st, buf)
        i = i + 1
      }
      match ci.where_clause {
        Some(w) => analyze_expr(w, 2, st, buf)
        None => ()
      }
    }
    AlterTable(at) => {
      st.visit(1)
      emit_tag(buf, 0x97)
      emit_str(buf, at.table_name)
      let mut i = 0
      while i < at.actions.length() {
        match at.actions[i] {
          AddColumn(col) => {
            emit_tag(buf, 0xB0)
            emit_str(buf, col.name)
            emit_str(buf, col.type_name)
          }
          DropColumn(cn) => {
            emit_tag(buf, 0xB1)
            emit_str(buf, cn)
          }
          SetColDefault(cn, e) => {
            emit_tag(buf, 0xB2)
            emit_str(buf, cn)
            analyze_expr(e, 2, st, buf)
          }
          AddTableConstraint(cn, c) => {
            emit_tag(buf, 0xB3)
            emit_str(buf, cn)
            analyze_constraint(c, 2, st, buf)
          }
          RenameColumn(a, b) => {
            emit_tag(buf, 0xB4)
            emit_str(buf, a)
            emit_str(buf, b)
          }
        }
        i = i + 1
      }
    }
  }
}

pub fn analyze_and_hash(outcomes : Array[ParseOutcome], token_count : Int) -> (Int64, Int, Int) {
  let st = AstStats::new()
  let buf = Buffer(capacity=4096)
  let mut parsed_cnt = 0
  let mut i = 0
  while i < outcomes.length() {
    match outcomes[i] {
      Parsed(stmt) => {
        parsed_cnt = parsed_cnt + 1
        analyze_statement(stmt, st, buf)
      }
      Recovered(line, col, kind, msg) => {
        st.recovered_errs = st.recovered_errs + 1
        emit_tag(buf, 0xEE)
        buf.write_int_le(line)
        buf.write_int_le(col)
        buf.write_int_le(kind)
        emit_str(buf, msg)
      }
    }
    i = i + 1
  }
  let bytes = buf.to_bytes()
  let mut h : Int64 = -3750763034362895579L // 0xCBF29CE484222325
  let prime : Int64 = 1099511628211L
  let n = bytes.length()
  let mut k = 0
  while k < n {
    h = (h ^ bytes[k].to_int().to_int64()) * prime
    k = k + 1
  }
  // Fold all structural AST telemetry counts into the checksum
  h = (h ^ token_count.to_int64()) * prime
  h = (h ^ st.nodes.to_int64()) * prime
  h = (h ^ st.max_depth.to_int64()) * prime
  h = (h ^ st.cte_count.to_int64()) * prime
  h = (h ^ st.window_count.to_int64()) * prime
  h = (h ^ st.lateral_count.to_int64()) * prime
  h = (h ^ st.jsonb_ops.to_int64()) * prime
  h = (h ^ st.returning_cols.to_int64()) * prime
  h = (h ^ st.ddl_constraints.to_int64()) * prime
  h = (h ^ st.join_count.to_int64()) * prime
  h = (h ^ st.recovered_errs.to_int64()) * prime
  (h, parsed_cnt, st.recovered_errs)
}
