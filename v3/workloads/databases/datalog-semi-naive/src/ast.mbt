// ============================================================================
// Datalog IR: Terms, Atoms, Positive/Negative/Comparison Literals & Rules
// ============================================================================

priv enum Term {
  Var(Int)
  Const(Int)
}

priv struct Atom {
  pred : Int
  terms : Array[Term]
}

priv enum BodyLit {
  Pos(Atom)
  Neg(Atom)
  Neq(Term, Term)
  Lt(Term, Term)
}

priv struct Rule {
  head : Atom
  body : Array[BodyLit]
}

priv struct DatalogProgram {
  relations : Array[Relation]
  rules : Array[Rule]
}

fn DatalogProgram::new() -> DatalogProgram {
  { relations: [], rules: [] }
}

fn DatalogProgram::decl_rel(self : DatalogProgram, name : String, arity : Int) -> Int {
  let id = self.relations.length()
  self.relations.push(Relation::new(id, name, arity))
  id
}

fn DatalogProgram::add_rule(self : DatalogProgram, head : Atom, body : Array[BodyLit]) -> Unit {
  self.rules.push({ head, body })
}
