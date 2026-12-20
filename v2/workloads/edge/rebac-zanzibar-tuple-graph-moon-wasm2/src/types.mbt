// Core Zanzibar ReBAC domain types on WasmGC

#derive(Eq, Hash)
pub struct ObjectRef {
  ns : String
  id : String
}

pub fn obj(ns : String, id : String) -> ObjectRef {
  { ns, id }
}

#derive(Eq, Hash)
pub enum Subject {
  DirectUser(String)
  Wildcard(String)
  Userset(ObjectRef, String)
}

pub enum CaveatExpr {
  Always
  MfaRequired
  RegionMatch(String)
  IpPrefix(Int)
  TimeWindow(Int, Int)
  MaxRiskScore(Int)
  And(CaveatExpr, CaveatExpr)
  Or(CaveatExpr, CaveatExpr)
  Not(CaveatExpr)
}

pub struct CheckContext {
  region : String
  ip_prefix : Int
  timestamp : Int
  mfa_verified : Bool
  risk_score : Int
}

pub struct RelationTuple {
  object : ObjectRef
  relation : String
  subject : Subject
  caveat : CaveatExpr
  created_rev : Int
  mut deleted_rev : Int // 0 means active
}

pub enum UsersetRewrite {
  This
  ComputedUserset(String)
  TupleToUserset(String, String)
  Union(Array[UsersetRewrite])
  Intersection(Array[UsersetRewrite])
  Exclusion(UsersetRewrite, UsersetRewrite)
}

pub struct NamespaceConfig {
  name : String
  relations : @hashmap.HashMap[String, UsersetRewrite]
}

pub struct Schema {
  namespaces : @hashmap.HashMap[String, NamespaceConfig]
}

#derive(Eq, Hash)
pub struct TupleKey {
  object : ObjectRef
  relation : String
}

#derive(Eq, Hash)
pub struct CheckKey {
  object : ObjectRef
  relation : String
  user : String
}

#derive(Eq)
pub enum CheckOutcome {
  Allowed
  Denied
  CyclePruned
}

pub enum ExpandTree {
  LeafDirect(ObjectRef, String, Array[Subject])
  UnionNode(Array[ExpandTree])
  IntersectionNode(Array[ExpandTree])
  ExclusionNode(ExpandTree, ExpandTree)
  ComputedNode(String, ExpandTree)
  TtuNode(String, String, Array[ExpandTree])
  CycleCutoff(ObjectRef, String)
  DepthCutoff(ObjectRef, String)
}

pub struct EvalStats {
  mut checks_executed : Int
  mut cache_hits : Int
  mut cache_misses : Int
  mut cycle_cutoffs : Int
  mut caveat_evals : Int
  mut caveat_denies : Int
  mut tuples_scanned : Int
  mut ttu_hops : Int
}

pub fn new_eval_stats() -> EvalStats {
  {
    checks_executed: 0,
    cache_hits: 0,
    cache_misses: 0,
    cycle_cutoffs: 0,
    caveat_evals: 0,
    caveat_denies: 0,
    tuples_scanned: 0,
    ttu_hops: 0,
  }
}

pub fn eval_caveat(
  expr : CaveatExpr,
  ctx : CheckContext,
  stats : EvalStats,
) -> Bool {
  match expr {
    Always => true
    MfaRequired => {
      stats.caveat_evals = stats.caveat_evals + 1
      let ok = ctx.mfa_verified
      if !ok {
        stats.caveat_denies = stats.caveat_denies + 1
      }
      ok
    }
    RegionMatch(expected) => {
      stats.caveat_evals = stats.caveat_evals + 1
      let ok = ctx.region == expected
      if !ok {
        stats.caveat_denies = stats.caveat_denies + 1
      }
      ok
    }
    IpPrefix(prefix) => {
      stats.caveat_evals = stats.caveat_evals + 1
      let ok = ctx.ip_prefix == prefix
      if !ok {
        stats.caveat_denies = stats.caveat_denies + 1
      }
      ok
    }
    TimeWindow(lo, hi) => {
      stats.caveat_evals = stats.caveat_evals + 1
      let ok = ctx.timestamp >= lo && ctx.timestamp <= hi
      if !ok {
        stats.caveat_denies = stats.caveat_denies + 1
      }
      ok
    }
    MaxRiskScore(limit) => {
      stats.caveat_evals = stats.caveat_evals + 1
      let ok = ctx.risk_score <= limit
      if !ok {
        stats.caveat_denies = stats.caveat_denies + 1
      }
      ok
    }
    And(a, b) => eval_caveat(a, ctx, stats) && eval_caveat(b, ctx, stats)
    Or(a, b) => eval_caveat(a, ctx, stats) || eval_caveat(b, ctx, stats)
    Not(a) => !eval_caveat(a, ctx, stats)
  }
}
