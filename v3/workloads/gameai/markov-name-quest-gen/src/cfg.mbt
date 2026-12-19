///|
pub(all) enum CfgSym {
  Term(String)
  NonTerm(Int)
  GenNpc(Int)
  GenPlace(Int)
  DifficultyInc(Int)
}

// Non-terminal IDs
pub let nt_quest : Int = 0
pub let nt_hook : Int = 1
pub let nt_stage1 : Int = 2
pub let nt_stage2 : Int = 3
pub let nt_stage3 : Int = 4
pub let nt_complication : Int = 5
pub let nt_artifact : Int = 6
pub let nt_faction : Int = 7
pub let nt_reward : Int = 8

///|
pub(all) struct ProdRule {
  weight : Int
  rhs : Array[CfgSym]
}

///|
pub(all) struct QuestGrammar {
  rules : @hashmap.HashMap[Int, Array[ProdRule]]
}

///|
pub fn QuestGrammar::build() -> QuestGrammar {
  let rules : @hashmap.HashMap[Int, Array[ProdRule]] = @hashmap.HashMap(
    [],
    capacity=16,
  )
  let add = fn(nt : Int, weight : Int, rhs : Array[CfgSym]) {
    let r = { weight, rhs }
    match rules.get(nt) {
      Some(arr) => arr.push(r)
      None => rules[nt] = [r]
    }
  }

  add(nt_quest, 10, [
    CfgSym::NonTerm(nt_hook),
    CfgSym::Term(" | S1:"),
    CfgSym::NonTerm(nt_stage1),
    CfgSym::Term(" | S2:"),
    CfgSym::NonTerm(nt_stage2),
    CfgSym::Term(" | S3:"),
    CfgSym::NonTerm(nt_stage3),
    CfgSym::Term(" | RW:"),
    CfgSym::NonTerm(nt_reward),
  ])

  add(nt_hook, 4, [
    CfgSym::Term("Envoy "),
    CfgSym::GenNpc(0),
    CfgSym::Term(" seeks "),
    CfgSym::NonTerm(nt_artifact),
    CfgSym::Term(" for "),
    CfgSym::NonTerm(nt_faction),
  ])
  add(nt_hook, 3, [
    CfgSym::Term("Jarls of "),
    CfgSym::GenPlace(1),
    CfgSym::Term(" issue bounty against "),
    CfgSym::GenNpc(2),
  ])
  add(nt_hook, 3, [
    CfgSym::Term("Archivist "),
    CfgSym::GenNpc(3),
    CfgSym::Term(" decodes rift near "),
    CfgSym::GenPlace(0),
  ])

  add(nt_stage1, 5, [
    CfgSym::Term("Track "),
    CfgSym::GenNpc(1),
    CfgSym::Term(" across "),
    CfgSym::GenPlace(3),
    CfgSym::DifficultyInc(2),
  ])
  add(nt_stage1, 5, [
    CfgSym::Term("Recover cipher from "),
    CfgSym::NonTerm(nt_faction),
    CfgSym::Term(" outpost"),
    CfgSym::DifficultyInc(3),
  ])

  add(nt_stage2, 4, [
    CfgSym::Term("Infiltrate "),
    CfgSym::GenPlace(2),
    CfgSym::Term(" despite "),
    CfgSym::NonTerm(nt_complication),
    CfgSym::DifficultyInc(4),
  ])
  add(nt_stage2, 6, [
    CfgSym::Term("Escort "),
    CfgSym::GenNpc(0),
    CfgSym::Term(" through "),
    CfgSym::GenPlace(1),
    CfgSym::Term(" under "),
    CfgSym::NonTerm(nt_complication),
    CfgSym::DifficultyInc(5),
  ])

  add(nt_stage3, 5, [
    CfgSym::Term("Unseal "),
    CfgSym::NonTerm(nt_artifact),
    CfgSym::Term(" and banish "),
    CfgSym::GenNpc(2),
    CfgSym::DifficultyInc(7),
  ])
  add(nt_stage3, 5, [
    CfgSym::Term("Defend "),
    CfgSym::GenPlace(0),
    CfgSym::Term(" citadel against "),
    CfgSym::NonTerm(nt_faction),
    CfgSym::DifficultyInc(8),
  ])

  add(nt_complication, 3, [CfgSym::Term("bloodmoon eclipse")])
  add(nt_complication, 4, [CfgSym::Term("sabotaged aqueduct")])
  add(nt_complication, 3, [CfgSym::Term("treasonous herald")])

  add(nt_artifact, 4, [CfgSym::Term("Astrolabe of "), CfgSym::GenPlace(0)])
  add(nt_artifact, 3, [CfgSym::Term("Obsidian Seal of "), CfgSym::GenNpc(2)])
  add(nt_artifact, 3, [CfgSym::Term("Tidecaller Compass")])

  add(nt_faction, 4, [CfgSym::Term("Silver Concord")])
  add(nt_faction, 3, [CfgSym::Term("Ashen Vanguard")])
  add(nt_faction, 3, [CfgSym::Term("Cobalt Guild")])

  add(nt_reward, 4, [CfgSym::Term("850g + Signet")])
  add(nt_reward, 3, [CfgSym::Term("1200g + Relic")])
  add(nt_reward, 3, [CfgSym::Term("600g + Safe Conduct")])

  { rules, }
}

///|
fn pick_rule(rules : Array[ProdRule], rng : Rng) -> ProdRule {
  let mut total = 0
  for i = 0; i < rules.length(); i = i + 1 {
    total += rules[i].weight
  }
  let target = rng.next_bound(total)
  let mut acc = 0
  for i = 0; i < rules.length(); i = i + 1 {
    acc += rules[i].weight
    if target < acc {
      return rules[i]
    }
  }
  rules[rules.length() - 1]
}

///|
pub(all) struct QuestOutput {
  text : Bytes
  difficulty : Int
  rule_trace : UInt64
}

///|
pub fn QuestGrammar::expand_quest(
  self : QuestGrammar,
  chains : Array[MarkovChain3],
  rng : Rng,
) -> QuestOutput {
  let stack : @deque.Deque[CfgSym] = @deque.Deque([], capacity=32)
  stack.push_front(CfgSym::NonTerm(nt_quest))
  let buf = @buffer.Buffer(capacity=192)
  let mut diff = 0
  let mut trace = 14695981039346656037UL

  let write_str = fn(s : String) {
    for i = 0; i < s.length(); i = i + 1 {
      buf.write_byte((s[i].to_int() & 0xff).to_byte())
    }
  }

  while !stack.is_empty() {
    match stack.pop_front() {
      None => break
      Some(sym) => {
        match sym {
          CfgSym::Term(s) => write_str(s)
          CfgSym::GenNpc(c_idx) | CfgSym::GenPlace(c_idx) => {
            let ch = chains[c_idx % chains.length()]
            let name = ch.generate(rng)
            write_str(name)
            trace = (trace ^ name.length().to_uint64()) * 1099511628211UL
          }
          CfgSym::DifficultyInc(d) => diff += d
          CfgSym::NonTerm(nt) => {
            match self.rules.get(nt) {
              None => ()
              Some(rs) => {
                let chosen = pick_rule(rs, rng)
                trace = (trace ^ (nt * 31 + chosen.weight).to_uint64()) *
                  1099511628211UL
                for i = chosen.rhs.length() - 1; i >= 0; i = i - 1 {
                  stack.push_front(chosen.rhs[i])
                }
              }
            }
          }
        }
      }
    }
  }

  { text: buf.to_bytes(), difficulty: diff, rule_trace: trace }
}
