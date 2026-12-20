///|
/// Fact flag indices
const FACT_HAS_BADGE : Int = 1
const FACT_BRIBED_GUARD : Int = 2
const FACT_ALARM_TRIPPED : Int = 3
const FACT_LEDGER_READ : Int = 4
const FACT_TRUSTED_ALLY : Int = 5
const FACT_EXPOSED_COUNCILOR : Int = 6
const FACT_SECRET_PASSAGE : Int = 7
const FACT_INJURED : Int = 8

///|
pub fn build_rpg_story() -> (Array[InkKnot], Array[SalienceRule]) {
  let knots : Array[InkKnot] = [
    {
      name: "gate_arrival",
      line_id: 100,
      effects: [SetVar("tension", LitInt(1))],
      flow: OfferChoices([
        {
          id: 1,
          guard_expr: Ge(Var("charm"), LitInt(3)),
          target_knot: "gate_persuade",
          salience_bias: 35,
          once_only: true,
          effects: [AddVar("rep_guard", 2)],
        },
        {
          id: 2,
          guard_expr: Ge(Var("gold"), LitInt(25)),
          target_knot: "gate_bribe",
          salience_bias: 28,
          once_only: true,
          effects: [AddVar("gold", -25), SetFact(FACT_BRIBED_GUARD)],
        },
        {
          id: 3,
          guard_expr: Ge(Var("stealth"), LitInt(2)),
          target_knot: "sewer_entry",
          salience_bias: 24,
          once_only: false,
          effects: [SetFact(FACT_SECRET_PASSAGE)],
        },
        {
          id: 4,
          guard_expr: LitBool(true),
          target_knot: "gate_confront",
          salience_bias: 10,
          once_only: false,
          effects: [AddVar("tension", 3), SetFact(FACT_ALARM_TRIPPED)],
        },
      ]),
    },
    {
      name: "gate_persuade",
      line_id: 101,
      effects: [SetFact(FACT_HAS_BADGE), AddVar("rep_council", 1)],
      flow: TunnelCall("companion_check", "courtyard_hub"),
    },
    {
      name: "gate_bribe",
      line_id: 102,
      effects: [AddVar("suspicion", 1)],
      flow: TunnelCall("companion_check", "courtyard_hub"),
    },
    {
      name: "sewer_entry",
      line_id: 103,
      effects: [AddVar("stealth", 1)],
      flow: Divert("vault_antechamber"),
    },
    {
      name: "gate_confront",
      line_id: 104,
      effects: [SetFact(FACT_INJURED), AddVar("hp", -20)],
      flow: Divert("courtyard_hub"),
    },
    {
      name: "companion_check",
      line_id: 105,
      effects: [AddVar("trust", 1)],
      flow: OfferChoices([
        {
          id: 5,
          guard_expr: HasFact(FACT_BRIBED_GUARD),
          target_knot: "companion_scold",
          salience_bias: 40,
          once_only: true,
          effects: [AddVar("trust", -2)],
        },
        {
          id: 6,
          guard_expr: HasFact(FACT_HAS_BADGE),
          target_knot: "companion_approve",
          salience_bias: 35,
          once_only: true,
          effects: [AddVar("trust", 2), SetFact(FACT_TRUSTED_ALLY)],
        },
        {
          id: 7,
          guard_expr: LitBool(true),
          target_knot: "companion_neutral",
          salience_bias: 12,
          once_only: false,
          effects: [],
        },
      ]),
    },
    {
      name: "companion_scold",
      line_id: 106,
      effects: [],
      flow: TunnelReturn,
    },
    {
      name: "companion_approve",
      line_id: 107,
      effects: [],
      flow: TunnelReturn,
    },
    {
      name: "companion_neutral",
      line_id: 108,
      effects: [],
      flow: TunnelReturn,
    },
    {
      name: "courtyard_hub",
      line_id: 110,
      effects: [AddVar("tension", 1)],
      flow: OfferChoices([
        {
          id: 8,
          guard_expr: And(
            Lt(Visits("archives"), LitInt(1)),
            Ge(Var("lore"), LitInt(2)),
          ),
          target_knot: "archives",
          salience_bias: 42,
          once_only: true,
          effects: [],
        },
        {
          id: 9,
          guard_expr: And(
            HasFact(FACT_HAS_BADGE),
            Lt(Visits("council_hall"), LitInt(1)),
          ),
          target_knot: "council_hall",
          salience_bias: 36,
          once_only: true,
          effects: [],
        },
        {
          id: 10,
          guard_expr: Lt(Visits("vault_antechamber"), LitInt(1)),
          target_knot: "vault_antechamber",
          salience_bias: 26,
          once_only: true,
          effects: [],
        },
        {
          id: 11,
          guard_expr: LitBool(true),
          target_knot: "confront_councilor",
          salience_bias: 15,
          once_only: false,
          effects: [],
        },
      ]),
    },
    {
      name: "archives",
      line_id: 111,
      effects: [SetFact(FACT_LEDGER_READ), AddVar("evidence", 2)],
      flow: Divert("courtyard_hub"),
    },
    {
      name: "vault_antechamber",
      line_id: 112,
      effects: [],
      flow: OfferChoices([
        {
          id: 12,
          guard_expr: Or(
            HasFact(FACT_SECRET_PASSAGE),
            Ge(Var("stealth"), LitInt(3)),
          ),
          target_knot: "vault_loot",
          salience_bias: 38,
          once_only: true,
          effects: [AddVar("evidence", 2), AddVar("gold", 40)],
        },
        {
          id: 13,
          guard_expr: LitBool(true),
          target_knot: "courtyard_hub",
          salience_bias: 14,
          once_only: false,
          effects: [AddVar("suspicion", 1)],
        },
      ]),
    },
    {
      name: "vault_loot",
      line_id: 113,
      effects: [SetFact(FACT_LEDGER_READ)],
      flow: Divert("confront_councilor"),
    },
    {
      name: "council_hall",
      line_id: 114,
      effects: [AddVar("rep_council", 1)],
      flow: OfferChoices([
        {
          id: 14,
          guard_expr: Ge(Var("evidence"), LitInt(2)),
          target_knot: "confront_councilor",
          salience_bias: 45,
          once_only: true,
          effects: [SetFact(FACT_EXPOSED_COUNCILOR)],
        },
        {
          id: 15,
          guard_expr: LitBool(true),
          target_knot: "courtyard_hub",
          salience_bias: 18,
          once_only: false,
          effects: [],
        },
      ]),
    },
    {
      name: "confront_councilor",
      line_id: 120,
      effects: [],
      flow: OfferChoices([
        {
          id: 16,
          guard_expr: And(HasFact(FACT_LEDGER_READ), HasFact(FACT_TRUSTED_ALLY)),
          target_knot: "ending_justice",
          salience_bias: 60,
          once_only: true,
          effects: [SetFact(FACT_EXPOSED_COUNCILOR), AddVar("rep_council", 5)],
        },
        {
          id: 17,
          guard_expr: Ge(Var("gold"), LitInt(40)),
          target_knot: "ending_deal",
          salience_bias: 40,
          once_only: true,
          effects: [AddVar("gold", -30), AddVar("rep_council", 2)],
        },
        {
          id: 18,
          guard_expr: Not(HasFact(FACT_ALARM_TRIPPED)),
          target_knot: "ending_shadow",
          salience_bias: 32,
          once_only: true,
          effects: [AddVar("stealth", 2)],
        },
        {
          id: 19,
          guard_expr: LitBool(true),
          target_knot: "ending_escape",
          salience_bias: 10,
          once_only: false,
          effects: [AddVar("tension", 2)],
        },
      ]),
    },
    {
      name: "ending_justice",
      line_id: 200,
      effects: [SetVar("outcome", LitInt(1))],
      flow: EndStory,
    },
    {
      name: "ending_deal",
      line_id: 201,
      effects: [SetVar("outcome", LitInt(2))],
      flow: EndStory,
    },
    {
      name: "ending_shadow",
      line_id: 202,
      effects: [SetVar("outcome", LitInt(3))],
      flow: EndStory,
    },
    {
      name: "ending_escape",
      line_id: 203,
      effects: [SetVar("outcome", LitInt(4))],
      flow: EndStory,
    },
  ]

  let rules : Array[SalienceRule] = [
    {
      rule_id: 10,
      concept: "beat_reaction",
      criteria: [
        HasFact(FACT_ALARM_TRIPPED),
        HasFact(FACT_INJURED),
        Lt(Var("hp"), LitInt(90)),
      ],
      priority: 50,
      once: true,
      cooldown: 1,
      effects: [AddVar("tension", 1)],
    },
    {
      rule_id: 11,
      concept: "beat_reaction",
      criteria: [
        HasFact(FACT_LEDGER_READ),
        HasFact(FACT_TRUSTED_ALLY),
        Ge(Var("evidence"), LitInt(2)),
      ],
      priority: 45,
      once: true,
      cooldown: 1,
      effects: [AddVar("trust", 1)],
    },
    {
      rule_id: 12,
      concept: "beat_reaction",
      criteria: [HasFact(FACT_SECRET_PASSAGE), Ge(Var("stealth"), LitInt(2))],
      priority: 30,
      once: false,
      cooldown: 3,
      effects: [AddVar("suspicion", -1)],
    },
    {
      rule_id: 13,
      concept: "beat_reaction",
      criteria: [HasFact(FACT_BRIBED_GUARD), Ge(Var("suspicion"), LitInt(1))],
      priority: 25,
      once: true,
      cooldown: 2,
      effects: [],
    },
    {
      rule_id: 14,
      concept: "beat_reaction",
      criteria: [Ge(Var("tension"), LitInt(2))],
      priority: 10,
      once: false,
      cooldown: 2,
      effects: [],
    },
    {
      rule_id: 15,
      concept: "beat_reaction",
      criteria: [LitBool(true)],
      priority: 1,
      once: false,
      cooldown: 1,
      effects: [],
    },
  ]

  (knots, rules)
}
