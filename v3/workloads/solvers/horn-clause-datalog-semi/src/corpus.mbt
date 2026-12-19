// ============================================================================
// Stratified Datalog Benchmark Corpus (Points-To, Graph Closure, CFL-Reach)
// ============================================================================

///|
fn pos(pred : Int, args : Array[Term]) -> Literal {
  { positive: true, atom: { pred, args } }
}

///|
fn neg(pred : Int, args : Array[Term]) -> Literal {
  { positive: false, atom: { pred, args } }
}

///|
fn head(pred : Int, args : Array[Term]) -> Atom {
  { pred, args }
}

///|
/// Program 0: Andersen-style Field-Sensitive Points-To & May-Alias Analysis
/// Predicates:
///   0: Alloc(var, obj)          [2]
///   1: Assign(dst, src)         [2]
///   2: Load(dst, base, fld)     [3]
///   3: Store(base, fld, src)    [3]
///   4: PointsTo(var, obj)       [2] (recursive)
///   5: HeapPts(obj, fld, obj2)  [3] (recursive)
///   6: MayAlias(v1, v2)         [2] (stratum 0 non-rec over PointsTo)
///   7: Escaped(var)             [1] (stratum 1 via negation!)
pub fn build_pointsto_program() -> Program {
  let p = Program::new([2, 2, 3, 3, 2, 3, 2, 1])

  // Deterministic pointer-analysis graph across 24 vars, 16 heap objects, 4 fields
  for i = 0; i < 16; i = i + 1 {
    p.add_fact(0, [i, 100 + i])
  }
  for i = 0; i < 20; i = i + 1 {
    let dst = (i * 5 + 3) % 24
    let src = (i * 3 + 1) % 24
    if dst != src {
      p.add_fact(1, [dst, src])
    }
  }
  for i = 0; i < 14; i = i + 1 {
    let base = i % 18
    let fld = i % 4
    let src = (i * 7 + 2) % 24
    p.add_fact(3, [base, fld, src])
    let dst = (i * 11 + 5) % 24
    p.add_fact(2, [dst, base, fld])
  }

  // PointsTo(v, o) :- Alloc(v, o).
  p.add_rule(head(4, [Var(0), Var(1)]), [pos(0, [Var(0), Var(1)])], [])
  // PointsTo(dst, o) :- Assign(dst, src), PointsTo(src, o).
  p.add_rule(
    head(4, [Var(0), Var(2)]),
    [pos(1, [Var(0), Var(1)]), pos(4, [Var(1), Var(2)])],
    [],
  )
  // HeapPts(o1, f, o2) :- Store(b, f, s), PointsTo(b, o1), PointsTo(s, o2).
  p.add_rule(
    head(5, [Var(3), Var(1), Var(4)]),
    [
      pos(3, [Var(0), Var(1), Var(2)]),
      pos(4, [Var(0), Var(3)]),
      pos(4, [Var(2), Var(4)]),
    ],
    [],
  )
  // PointsTo(d, o2) :- Load(d, b, f), PointsTo(b, o1), HeapPts(o1, f, o2).
  p.add_rule(
    head(4, [Var(0), Var(4)]),
    [
      pos(2, [Var(0), Var(1), Var(2)]),
      pos(4, [Var(1), Var(3)]),
      pos(5, [Var(3), Var(2), Var(4)]),
    ],
    [],
  )
  // MayAlias(v1, v2) :- PointsTo(v1, o), PointsTo(v2, o), v1 < v2.
  p.add_rule(
    head(6, [Var(0), Var(1)]),
    [pos(4, [Var(0), Var(2)]), pos(4, [Var(1), Var(2)])],
    [{ op: Lt, lhs: Var(0), rhs: Var(1) }],
  )
  // Escaped(v) :- PointsTo(v, o), !Alloc(v, o).  (stratified negation!)
  p.add_rule(
    head(7, [Var(0)]),
    [pos(4, [Var(0), Var(1)]), neg(0, [Var(0), Var(1)])],
    [],
  )

  p
}

///|
/// Program 1: Transitive Closure, SCC Mutual Reachability & Stratified Graph Complement
/// Predicates:
///   0: Node(x)           [1]
///   1: Edge(x, y)        [2]
///   2: Reach(x, y)       [2] (recursive)
///   3: Mutual(x, y)      [2] (stratum 0: Reach(x,y), Reach(y,x), x < y)
///   4: NonReach(x, y)    [2] (stratum 1: Node(x), Node(y), !Reach(x,y), x != y)
///   5: Triangle(x, y, z) [3] (stratum 0: 3-way join Edge(x,y), Edge(y,z), Edge(z,x))
pub fn build_graph_stratified_program() -> Program {
  let p = Program::new([1, 2, 2, 2, 2, 3])
  let n = 28
  for i = 0; i < n; i = i + 1 {
    p.add_fact(0, [i])
  }
  for i = 0; i < n; i = i + 1 {
    p.add_fact(1, [i, (i + 1) % 7 + (i / 7) * 7])
    if i + 7 < n {
      p.add_fact(1, [i, i + 7])
    }
    p.add_fact(1, [i, (i * 3 + 5) % n])
  }

  // Reach(x, y) :- Edge(x, y).
  p.add_rule(head(2, [Var(0), Var(1)]), [pos(1, [Var(0), Var(1)])], [])
  // Reach(x, z) :- Reach(x, y), Edge(y, z).
  p.add_rule(
    head(2, [Var(0), Var(2)]),
    [pos(2, [Var(0), Var(1)]), pos(1, [Var(1), Var(2)])],
    [],
  )
  // Mutual(x, y) :- Reach(x, y), Reach(y, x), x < y.
  p.add_rule(
    head(3, [Var(0), Var(1)]),
    [pos(2, [Var(0), Var(1)]), pos(2, [Var(1), Var(0)])],
    [{ op: Lt, lhs: Var(0), rhs: Var(1) }],
  )
  // NonReach(x, y) :- Node(x), Node(y), !Reach(x, y), x != y.
  p.add_rule(
    head(4, [Var(0), Var(1)]),
    [pos(0, [Var(0)]), pos(0, [Var(1)]), neg(2, [Var(0), Var(1)])],
    [{ op: Neq, lhs: Var(0), rhs: Var(1) }],
  )
  // Triangle(x, y, z) :- Edge(x, y), Edge(y, z), Edge(z, x), x < y, y <= z.
  p.add_rule(
    head(5, [Var(0), Var(1), Var(2)]),
    [
      pos(1, [Var(0), Var(1)]),
      pos(1, [Var(1), Var(2)]),
      pos(1, [Var(2), Var(0)]),
    ],
    [{ op: Lt, lhs: Var(0), rhs: Var(1) }, { op: Le, lhs: Var(1), rhs: Var(2) }],
  )
  // Self-loop or root-seeded rule exercising Const & Eq filters:
  // Reach(0, y) :- Edge(0, y), y == y.
  p.add_rule(
    head(2, [Const(0), Var(0)]),
    [pos(1, [Const(0), Var(0)])],
    [{ op: Eq, lhs: Var(0), rhs: Var(0) }],
  )

  p
}

///|
/// Program 2: Context-Free Language (CFL) Reachability for Matched-Parenthesis Paths
///   S -> Open S Close | S S | EpsEdge
/// Predicates:
///   0: Open(x, y)    [2]
///   1: Close(x, y)   [2]
///   2: Eps(x, y)     [2]
///   3: Balanced(x,y) [2] (non-linear recursive!)
pub fn build_cfl_reach_program() -> Program {
  let p = Program::new([2, 2, 2, 2])
  let n = 22
  for i = 0; i < n; i = i + 1 {
    if i % 3 == 0 {
      p.add_fact(0, [i, (i + 1) % n])
      p.add_fact(0, [i, (i + 4) % n])
    } else if i % 3 == 1 {
      p.add_fact(2, [i, (i + 1) % n])
    } else {
      p.add_fact(1, [i, (i + 1) % n])
      p.add_fact(1, [i, (i + 3) % n])
    }
  }

  // Balanced(x, y) :- Eps(x, y).
  p.add_rule(head(3, [Var(0), Var(1)]), [pos(2, [Var(0), Var(1)])], [])
  // Balanced(x, w) :- Open(x, y), Balanced(y, z), Close(z, w).
  p.add_rule(
    head(3, [Var(0), Var(3)]),
    [
      pos(0, [Var(0), Var(1)]),
      pos(3, [Var(1), Var(2)]),
      pos(1, [Var(2), Var(3)]),
    ],
    [],
  )
  // Balanced(x, z) :- Balanced(x, y), Balanced(y, z).
  p.add_rule(
    head(3, [Var(0), Var(2)]),
    [pos(3, [Var(0), Var(1)]), pos(3, [Var(1), Var(2)])],
    [],
  )

  p
}

///|
/// Unstratifiable program to verify Tarjan SCC negative-cycle detection
pub fn build_unstratifiable_program() -> Program {
  let p = Program::new([1, 1])
  p.add_fact(0, [1])
  p.add_rule(head(1, [Var(0)]), [pos(0, [Var(0)]), neg(1, [Var(0)])], [])
  p
}
