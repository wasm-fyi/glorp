// CSS Selectors Level 4 WasmGC AST nodes & specificity calculation

pub enum AttrOp {
  Exists
  Exact // =
  Includes // ~=
  DashMatch // |=
  Prefix // ^=
  Suffix // $=
  Substring // *=
}

pub struct NthExpr {
  a : Int
  b : Int
  of_list : Array[ComplexSelector]?
}

pub enum PseudoClass {
  FirstChild
  LastChild
  OnlyChild
  NthChild(NthExpr)
  NthLastChild(NthExpr)
  FirstOfType
  LastOfType
  NthOfType(NthExpr)
  NthLastOfType(NthExpr)
  Empty
  Root
  Disabled
  Enabled
  Checked
  Is(Array[ComplexSelector])
  Where(Array[ComplexSelector])
  Not(Array[ComplexSelector])
  Has(Array[ComplexSelector])
}

pub enum SimpleSelector {
  Universal
  Type(String)
  Id(String)
  Class(String)
  Attr(String, AttrOp, String, Bool) // (name, op, value, case_insensitive)
  Pseudo(PseudoClass)
}

pub struct CompoundSelector {
  simples : Array[SimpleSelector]
}

pub enum Combinator {
  Descendant // ' '
  Child // '>'
  NextSibling // '+'
  SubsequentSibling // '~'
}

pub struct ComplexLink {
  combinator : Combinator
  compound : CompoundSelector
}

pub struct ComplexSelector {
  head : CompoundSelector
  links : Array[ComplexLink]
}

pub struct Specificity {
  ids : Int
  classes : Int
  types : Int
}

pub fn Specificity::zero() -> Specificity {
  { ids: 0, classes: 0, types: 0 }
}

pub fn Specificity::add(self : Specificity, other : Specificity) -> Specificity {
  {
    ids: self.ids + other.ids,
    classes: self.classes + other.classes,
    types: self.types + other.types,
  }
}

pub fn Specificity::max(a : Specificity, b : Specificity) -> Specificity {
  if a.ids != b.ids {
    if a.ids > b.ids { a } else { b }
  } else if a.classes != b.classes {
    if a.classes > b.classes { a } else { b }
  } else if a.types >= b.types {
    a
  } else {
    b
  }
}

pub fn Specificity::pack(self : Specificity) -> UInt64 {
  ((self.ids.to_uint64() & 0xFFFFUL) << 32) |
  ((self.classes.to_uint64() & 0xFFFFUL) << 16) |
  (self.types.to_uint64() & 0xFFFFUL)
}

pub fn max_list_specificity(list : Array[ComplexSelector]) -> Specificity {
  let mut best = Specificity::zero()
  for i = 0; i < list.length(); i = i + 1 {
    best = Specificity::max(best, complex_specificity(list[i]))
  }
  best
}

pub fn simple_specificity(s : SimpleSelector) -> Specificity {
  match s {
    Universal => Specificity::zero()
    Type(_) => { ids: 0, classes: 0, types: 1 }
    Id(_) => { ids: 1, classes: 0, types: 0 }
    Class(_) | Attr(_, _, _, _) => { ids: 0, classes: 1, types: 0 }
    Pseudo(p) =>
      match p {
        Where(_) => Specificity::zero()
        Is(list) | Not(list) | Has(list) => max_list_specificity(list)
        NthChild(expr) | NthLastChild(expr) => {
          let base : Specificity = { ids: 0, classes: 1, types: 0 }
          match expr.of_list {
            Some(list) => base.add(max_list_specificity(list))
            None => base
          }
        }
        _ => { ids: 0, classes: 1, types: 0 }
      }
  }
}

pub fn compound_specificity(c : CompoundSelector) -> Specificity {
  let mut acc = Specificity::zero()
  for i = 0; i < c.simples.length(); i = i + 1 {
    acc = acc.add(simple_specificity(c.simples[i]))
  }
  acc
}

pub fn complex_specificity(sel : ComplexSelector) -> Specificity {
  let mut acc = compound_specificity(sel.head)
  for i = 0; i < sel.links.length(); i = i + 1 {
    acc = acc.add(compound_specificity(sel.links[i].compound))
  }
  acc
}
