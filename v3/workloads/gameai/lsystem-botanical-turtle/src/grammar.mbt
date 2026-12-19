///|
pub(all) enum SymKind {
  Apex // A(age, vigour)
  Internode // F(len, rad)
  Leaf // L(size, age)
  Flower // K(petals, age)
  Auxin // S(hormone, _)
  Push // [
  Pop // ]
  YawPlus // +(angle)
  YawMinus // -(angle)
  PitchUp // &(angle)
  PitchDown // ^(angle)
  RollRight // \(angle)
  RollLeft // /(angle)
} derive(Eq)

///|
pub(all) struct Symbol {
  kind : SymKind
  p0 : Double
  p1 : Double
}

///|
pub(all) struct Rng {
  mut state : UInt64
}

///|
pub fn Rng::new(seed : UInt64) -> Rng {
  { state: seed }
}

///|
pub fn Rng::next_u64(self : Rng) -> UInt64 {
  self.state += 0x9e3779b97f4a7c15UL
  let mut z = self.state
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

///|
pub fn Rng::next_unit(self : Rng) -> Double {
  let v = self.next_u64() >> 11
  v.to_double() / 9007199254740992.0
}

///|
fn sym(kind : SymKind, p0~ : Double = 0.0, p1~ : Double = 0.0) -> Symbol {
  { kind, p0, p1 }
}

///|
/// Find immediate left botanical neighbor ignoring sibling bracketed subtrees `[...]`.
fn find_left_context(src : Array[Symbol], idx : Int) -> SymKind? {
  let mut depth = 0
  let mut i = idx - 1
  while i >= 0 {
    let k = src[i].kind
    if k == SymKind::Pop {
      depth += 1
    } else if k == SymKind::Push {
      if depth > 0 {
        depth -= 1
      }
      // Stepping out of own branch into parent stem keeps looking left
    } else if depth == 0 &&
      (
        k == SymKind::Internode ||
        k == SymKind::Apex ||
        k == SymKind::Auxin ||
        k == SymKind::Leaf
      ) {
      return Some(k)
    }
    i -= 1
  }
  None
}

///|
/// Find immediate right botanical neighbor skipping child `[...]` branches.
fn find_right_context(src : Array[Symbol], idx : Int) -> SymKind? {
  let mut depth = 0
  let mut i = idx + 1
  while i < src.length() {
    let k = src[i].kind
    if k == SymKind::Push {
      depth += 1
    } else if k == SymKind::Pop {
      if depth > 0 {
        depth -= 1
      } else {
        return None
      }
    } else if depth == 0 &&
      (
        k == SymKind::Internode ||
        k == SymKind::Apex ||
        k == SymKind::Auxin ||
        k == SymKind::Leaf
      ) {
      return Some(k)
    }
    i += 1
  }
  None
}

///|
pub(all) enum Species {
  Conifer
  WindOak
  FloweringFern
}

///|
pub fn expand_lsystem(
  species : Species,
  generations : Int,
  rng : Rng,
) -> Array[Symbol] {
  let mut cur : Array[Symbol] = match species {
    Conifer =>
      [
        sym(SymKind::Internode, p0=1.2, p1=0.18),
        sym(SymKind::Auxin, p0=1.0, p1=0.0),
        sym(SymKind::Apex, p0=0.0, p1=1.0),
      ]
    WindOak =>
      [
        sym(SymKind::Internode, p0=1.1, p1=0.22),
        sym(SymKind::Apex, p0=0.0, p1=1.0),
      ]
    FloweringFern =>
      [
        sym(SymKind::Internode, p0=0.7, p1=0.09),
        sym(SymKind::Auxin, p0=1.0, p1=0.0),
        sym(SymKind::Apex, p0=0.0, p1=1.0),
      ]
  }

  for _gen = 0; _gen < generations; _gen = _gen + 1 {
    let next : Array[Symbol] = []
    for i = 0; i < cur.length(); i = i + 1 {
      let s = cur[i]
      let left_ctx = find_left_context(cur, i)
      let right_ctx = find_right_context(cur, i)
      let r = rng.next_unit()

      match species {
        Conifer => {
          match s.kind {
            SymKind::Apex => {
              let age = s.p0
              let vig = s.p1
              if vig > 0.25 {
                let whorl_angle = 0.68 + (r - 0.5) * 0.14
                let seg_len = 0.72 * vig
                let seg_rad = 0.12 * vig
                next.push(sym(SymKind::Internode, p0=seg_len, p1=seg_rad))
                if r < 0.78 {
                  next.push(sym(SymKind::Push))
                  next.push(sym(SymKind::RollRight, p0=2.094 + r * 0.3))
                  next.push(sym(SymKind::PitchUp, p0=whorl_angle))
                  next.push(
                    sym(SymKind::Apex, p0=age + 1.0, p1=vig * 0.66),
                  )
                  next.push(sym(SymKind::Pop))
                  next.push(sym(SymKind::Push))
                  next.push(sym(SymKind::RollLeft, p0=2.094 - r * 0.2))
                  next.push(sym(SymKind::PitchDown, p0=whorl_angle * 0.92))
                  next.push(
                    sym(SymKind::Apex, p0=age + 1.0, p1=vig * 0.62),
                  )
                  next.push(sym(SymKind::Pop))
                }
                next.push(sym(SymKind::RollRight, p0=0.45))
                next.push(sym(SymKind::Apex, p0=age + 1.0, p1=vig * 0.84))
              } else {
                next.push(sym(SymKind::Leaf, p0=0.22, p1=age))
              }
            }
            SymKind::Internode => {
              // Auxin-stimulated secondary thickening
              let boost = match left_ctx {
                Some(SymKind::Auxin) => 1.18
                _ => 1.09
              }
              next.push(
                sym(SymKind::Internode, p0=s.p0 * 1.06, p1=s.p1 * boost),
              )
            }
            SymKind::Auxin => {
              // Auxin wave propagates upward toward Apex
              match right_ctx {
                Some(SymKind::Internode) => next.push(s)
                _ => next.push(sym(SymKind::Auxin, p0=s.p0 * 0.92))
              }
            }
            _ => next.push(s)
          }
        }
        WindOak => {
          match s.kind {
            SymKind::Apex => {
              let age = s.p0
              let vig = s.p1
              if age < 5.0 && vig > 0.22 {
                let len = 0.85 * vig
                let rad = 0.14 * vig
                next.push(sym(SymKind::Internode, p0=len, p1=rad))
                if r < 0.62 {
                  // Sympodial bifurcation
                  next.push(sym(SymKind::Push))
                  next.push(sym(SymKind::YawPlus, p0=0.52 + r * 0.18))
                  next.push(sym(SymKind::PitchUp, p0=0.44))
                  next.push(
                    sym(SymKind::Apex, p0=age + 1.0, p1=vig * 0.72),
                  )
                  next.push(sym(SymKind::Pop))
                  next.push(sym(SymKind::Push))
                  next.push(sym(SymKind::YawMinus, p0=0.48 + r * 0.15))
                  next.push(sym(SymKind::PitchDown, p0=0.38))
                  next.push(
                    sym(SymKind::Apex, p0=age + 1.0, p1=vig * 0.68),
                  )
                  next.push(sym(SymKind::Pop))
                } else {
                  // Dominant leader continuation + lateral leaf twig
                  next.push(sym(SymKind::Push))
                  next.push(sym(SymKind::RollRight, p0=1.57))
                  next.push(sym(SymKind::PitchUp, p0=0.65))
                  next.push(sym(SymKind::Internode, p0=len * 0.45, p1=rad * 0.5))
                  next.push(sym(SymKind::Leaf, p0=0.35, p1=age))
                  next.push(sym(SymKind::Pop))
                  next.push(sym(SymKind::YawPlus, p0=0.12))
                  next.push(
                    sym(SymKind::Apex, p0=age + 1.0, p1=vig * 0.78),
                  )
                }
              } else {
                next.push(sym(SymKind::Leaf, p0=0.42, p1=age))
              }
            }
            SymKind::Internode =>
              next.push(
                sym(SymKind::Internode, p0=s.p0 * 1.04, p1=s.p1 * 1.14),
              )
            _ => next.push(s)
          }
        }
        FloweringFern => {
          match s.kind {
            SymKind::Apex => {
              let age = s.p0
              let vig = s.p1
              if vig > 0.20 {
                let len = 0.55 * vig
                let rad = 0.06 * vig
                next.push(sym(SymKind::Internode, p0=len, p1=rad))
                next.push(sym(SymKind::Push))
                next.push(sym(SymKind::YawPlus, p0=0.78))
                next.push(sym(SymKind::Internode, p0=len * 0.6, p1=rad * 0.6))
                if age >= 3.0 && r > 0.45 {
                  next.push(sym(SymKind::Flower, p0=5.0, p1=age))
                } else {
                  next.push(sym(SymKind::Leaf, p0=0.28, p1=age))
                }
                next.push(sym(SymKind::Pop))
                next.push(sym(SymKind::Push))
                next.push(sym(SymKind::YawMinus, p0=0.78))
                next.push(sym(SymKind::Internode, p0=len * 0.6, p1=rad * 0.6))
                next.push(sym(SymKind::Leaf, p0=0.28, p1=age))
                next.push(sym(SymKind::Pop))
                next.push(sym(SymKind::PitchUp, p0=0.14))
                next.push(sym(SymKind::Apex, p0=age + 1.0, p1=vig * 0.77))
              } else {
                next.push(sym(SymKind::Flower, p0=6.0, p1=age))
              }
            }
            SymKind::Leaf => {
              // Context-sensitive flowering transition when auxin present to the left
              match left_ctx {
                Some(SymKind::Auxin) =>
                  if r < 0.35 {
                    next.push(sym(SymKind::Flower, p0=5.0, p1=s.p1 + 1.0))
                  } else {
                    next.push(sym(SymKind::Leaf, p0=s.p0 * 1.12, p1=s.p1 + 1.0))
                  }
                _ => next.push(sym(SymKind::Leaf, p0=s.p0 * 1.05, p1=s.p1 + 1.0))
              }
            }
            _ => next.push(s)
          }
        }
      }
    }
    cur = next
  }
  cur
}
