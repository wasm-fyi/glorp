// WasmGC Relation-Tuple Graph with Forward Index, Reverse Subject Index, and MVCC Zookies

pub struct TupleGraph {
  forward : @hashmap.HashMap[TupleKey, Array[RelationTuple]]
  reverse_user : @hashmap.HashMap[String, Array[RelationTuple]]
  reverse_userset : @hashmap.HashMap[TupleKey, Array[RelationTuple]]
  all_objects : @hashmap.HashMap[String, Array[ObjectRef]]
  mut revision : Int
  mut total_tuples : Int
}

pub fn new_tuple_graph() -> TupleGraph {
  {
    forward: @hashmap.HashMap([], capacity=256),
    reverse_user: @hashmap.HashMap([], capacity=64),
    reverse_userset: @hashmap.HashMap([], capacity=256),
    all_objects: @hashmap.HashMap([], capacity=16),
    revision: 1,
    total_tuples: 0,
  }
}

pub fn TupleGraph::register_object(self : TupleGraph, o : ObjectRef) -> Unit {
  match self.all_objects.get(o.ns) {
    Some(arr) => arr.push(o)
    None => self.all_objects.set(o.ns, [o])
  }
}

pub fn TupleGraph::write_tuple(
  self : TupleGraph,
  object : ObjectRef,
  relation : String,
  subject : Subject,
  caveat : CaveatExpr,
) -> Unit {
  let tuple : RelationTuple = {
    object,
    relation,
    subject,
    caveat,
    created_rev: self.revision,
    deleted_rev: 0,
  }
  let fkey : TupleKey = { object, relation }
  match self.forward.get(fkey) {
    Some(arr) => arr.push(tuple)
    None => self.forward.set(fkey, [tuple])
  }
  match subject {
    DirectUser(u) =>
      match self.reverse_user.get(u) {
        Some(arr) => arr.push(tuple)
        None => self.reverse_user.set(u, [tuple])
      }
    Wildcard(ns) => {
      let wkey = "*:" + ns
      match self.reverse_user.get(wkey) {
        Some(arr) => arr.push(tuple)
        None => self.reverse_user.set(wkey, [tuple])
      }
    }
    Userset(sobj, srel) => {
      let rkey : TupleKey = { object: sobj, relation: srel }
      match self.reverse_userset.get(rkey) {
        Some(arr) => arr.push(tuple)
        None => self.reverse_userset.set(rkey, [tuple])
      }
    }
  }
  self.total_tuples = self.total_tuples + 1
}

pub fn TupleGraph::delete_tuple(
  self : TupleGraph,
  object : ObjectRef,
  relation : String,
  subject : Subject,
) -> Int {
  let fkey : TupleKey = { object, relation }
  let mut count = 0
  match self.forward.get(fkey) {
    None => ()
    Some(arr) =>
      for i = 0; i < arr.length(); i = i + 1 {
        let t = arr[i]
        if t.deleted_rev == 0 && t.subject == subject {
          t.deleted_rev = self.revision
          count = count + 1
        }
      }
  }
  count
}

pub fn TupleGraph::bump_zookie(self : TupleGraph) -> Int {
  self.revision = self.revision + 1
  self.revision
}

pub fn tuple_visible_at(t : RelationTuple, zookie : Int) -> Bool {
  t.created_rev <= zookie && (t.deleted_rev == 0 || t.deleted_rev > zookie)
}

// Deterministic xorshift64* PRNG for repeatable enterprise graph synthesis
pub struct Rng {
  mut state : UInt64
}

pub fn new_rng(seed : UInt64) -> Rng {
  { state: if seed == 0UL { 0x9e3779b97f4a7c15UL } else { seed } }
}

pub fn Rng::next_u64(self : Rng) -> UInt64 {
  let mut x = self.state
  x = x ^ (x >> 12)
  x = x ^ (x << 25)
  x = x ^ (x >> 27)
  self.state = x
  x * 2685821657736338717UL
}

pub fn Rng::next_int(self : Rng, bound : Int) -> Int {
  (self.next_u64() % bound.to_uint64()).to_int()
}

pub fn user_name(idx : Int) -> String {
  "user_" + idx.to_string()
}

pub fn org_ref(idx : Int) -> ObjectRef {
  obj("organization", "org_" + idx.to_string())
}

pub fn team_ref(idx : Int) -> ObjectRef {
  obj("team", "team_" + idx.to_string())
}

pub fn folder_ref(idx : Int) -> ObjectRef {
  obj("folder", "folder_" + idx.to_string())
}

pub fn doc_ref(idx : Int) -> ObjectRef {
  obj("document", "doc_" + idx.to_string())
}

pub fn repo_ref(idx : Int) -> ObjectRef {
  obj("repository", "repo_" + idx.to_string())
}

pub fn svc_ref(idx : Int) -> ObjectRef {
  obj("service", "svc_" + idx.to_string())
}

fn pick_caveat(rng : Rng) -> CaveatExpr {
  let r = rng.next_int(16)
  if r < 9 {
    Always
  } else if r == 9 {
    MfaRequired
  } else if r == 10 {
    RegionMatch("us-west")
  } else if r == 11 {
    RegionMatch("eu-central")
  } else if r == 12 {
    And(MfaRequired, MaxRiskScore(45))
  } else if r == 13 {
    Or(IpPrefix(10), And(MfaRequired, TimeWindow(8, 20)))
  } else if r == 14 {
    And(TimeWindow(6, 22), Not(RegionMatch("ap-south")))
  } else {
    MaxRiskScore(60)
  }
}

// Synthesizes a multi-tenant enterprise Zanzibar graph:
// - 4 organizations, 48 users, 24 teams (including intentional cyclic team/userset edges),
// - 60 folders in 6-deep hierarchies, 120 documents, 32 repositories, 24 services.
pub fn populate_enterprise_graph() -> (TupleGraph, Rng) {
  let g = new_tuple_graph()
  let rng = new_rng(0x5a616e7a69626172UL) // "Zanzibar"

  let num_orgs = 4
  let num_users = 48
  let num_teams = 24
  let num_folders = 60
  let num_docs = 120
  let num_repos = 32
  let num_svcs = 24

  // Organizations and user memberships
  for oi = 0; oi < num_orgs; oi = oi + 1 {
    let o = org_ref(oi)
    g.register_object(o)
    // 2 admins, 2 security auditors per org
    let base_u = oi * 12
    g.write_tuple(o, "admin", DirectUser(user_name(base_u)), Always)
    g.write_tuple(o, "admin", DirectUser(user_name(base_u + 1)), MfaRequired)
    g.write_tuple(
      o,
      "security_auditor",
      DirectUser(user_name(base_u + 2)),
      And(MfaRequired, MaxRiskScore(50)),
    )
    g.write_tuple(o, "security_auditor", DirectUser(user_name(base_u + 3)), Always)

    for k = 0; k < 12; k = k + 1 {
      let u = user_name(base_u + k)
      g.write_tuple(o, "member", DirectUser(u), Always)
    }
    // Cross-org contractor membership
    let contractor = user_name((base_u + 15) % num_users)
    g.write_tuple(o, "member", DirectUser(contractor), TimeWindow(8, 19))
    // 1 suspended user per org
    g.write_tuple(o, "suspended", DirectUser(user_name(base_u + 11)), Always)
  }

  // Teams with hierarchy + deliberate cycles to exercise cycle-memo detection
  for ti = 0; ti < num_teams; ti = ti + 1 {
    let t = team_ref(ti)
    g.register_object(t)
    let oi = ti / 6
    let local_t = ti % 6
    g.write_tuple(t, "org", Userset(org_ref(oi), "member"), Always)
    // Also direct object tuple for TupleToUserset("org", ...)
    g.write_tuple(t, "org", DirectUser("org_" + oi.to_string()), Always)
    g.write_tuple(t, "org", Userset(org_ref(oi), ""), Always)

    if local_t > 0 {
      let parent_ti = oi * 6 + ((local_t - 1) / 2)
      g.write_tuple(t, "parent_team", Userset(team_ref(parent_ti), ""), Always)
    }
    // Introduce intentional 3-node team cycle inside each org:
    // team 4 -> parent_team team 5 -> parent_team team 3 -> parent_team team 4
    if local_t == 5 {
      let root_ti = oi * 6 + 1
      g.write_tuple(
        team_ref(root_ti),
        "member",
        Userset(t, "effective_member"),
        Always,
      )
      g.write_tuple(t, "parent_team", Userset(team_ref(oi * 6 + 4), ""), Always)
      g.write_tuple(
        team_ref(oi * 6 + 4),
        "member",
        Userset(team_ref(oi * 6 + 2), "effective_member"),
        Always,
      )
    }

    let base_u = oi * 12
    g.write_tuple(
      t,
      "lead",
      DirectUser(user_name(base_u + (local_t * 2) % 10)),
      Always,
    )
    for m = 0; m < 4; m = m + 1 {
      let uid = (base_u + rng.next_int(12)) % num_users
      g.write_tuple(t, "member", DirectUser(user_name(uid)), pick_caveat(rng))
    }
  }

  // Deep folder trees (4 roots -> 15 folders per org, depth up to 6) + folder cycle guard
  for fi = 0; fi < num_folders; fi = fi + 1 {
    let f = folder_ref(fi)
    g.register_object(f)
    let oi = fi / 15
    let local_f = fi % 15
    g.write_tuple(f, "org", Userset(org_ref(oi), ""), Always)

    if local_f > 0 {
      // Build deep chain + branching
      let parent_local = if local_f <= 5 {
        local_f - 1
      } else {
        (local_f - 1) / 2
      }
      g.write_tuple(
        f,
        "parent",
        Userset(folder_ref(oi * 15 + parent_local), ""),
        Always,
      )
    }
    // Intentional folder parent cycle on one branch per org to stress cycle pruning
    if local_f == 14 {
      g.write_tuple(
        folder_ref(oi * 15 + 6),
        "viewer",
        Userset(f, "effective_viewer"),
        Always,
      )
    }

    let base_u = oi * 12
    g.write_tuple(
      f,
      "owner",
      DirectUser(user_name(base_u + (local_f % 5))),
      Always,
    )
    // Grant editor/viewer to teams via Userset indirection
    let team_idx = oi * 6 + (local_f % 6)
    g.write_tuple(
      f,
      "editor",
      Userset(team_ref(team_idx), "effective_member"),
      pick_caveat(rng),
    )
    let view_team = oi * 6 + ((local_f + 2) % 6)
    g.write_tuple(
      f,
      "viewer",
      Userset(team_ref(view_team), "active_member"),
      Always,
    )
    if local_f % 5 == 0 {
      g.write_tuple(f, "viewer", Wildcard("user"), MaxRiskScore(35))
    }
    if local_f % 4 == 3 {
      g.write_tuple(
        f,
        "banned",
        DirectUser(user_name(base_u + ((local_f + 3) % 12))),
        Always,
      )
    }
  }

  // Documents attached to folders with owners, editors, commenters, clearance, and blocklists
  for di = 0; di < num_docs; di = di + 1 {
    let d = doc_ref(di)
    g.register_object(d)
    let oi = di / 30
    let fi = oi * 15 + (di % 15)
    g.write_tuple(d, "folder", Userset(folder_ref(fi), ""), Always)

    let base_u = oi * 12
    g.write_tuple(
      d,
      "owner",
      DirectUser(user_name(base_u + (di % 8))),
      Always,
    )
    if di % 3 == 0 {
      let tid = oi * 6 + (di % 6)
      g.write_tuple(
        d,
        "editor",
        Userset(team_ref(tid), "effective_member"),
        pick_caveat(rng),
      )
    }
    if di % 2 == 0 {
      let uid = (base_u + rng.next_int(12)) % num_users
      g.write_tuple(d, "commenter", DirectUser(user_name(uid)), Always)
    }
    if di % 4 == 0 {
      let uid = rng.next_int(num_users)
      g.write_tuple(d, "viewer", DirectUser(user_name(uid)), pick_caveat(rng))
    }
    if di % 7 == 0 {
      let blocked_u = base_u + (di % 11)
      g.write_tuple(d, "blocked", DirectUser(user_name(blocked_u)), Always)
    }
    // Confidentiality clearance via team lead or explicit user grant
    let clear_team = oi * 6 + ((di + 1) % 6)
    g.write_tuple(
      d,
      "clearance_holder",
      Userset(team_ref(clear_team), "lead"),
      MfaRequired,
    )
    if di % 5 == 0 {
      g.write_tuple(
        d,
        "clearance_holder",
        DirectUser(user_name(base_u + ((di + 4) % 10))),
        Always,
      )
    }
  }

  // Repositories
  for ri = 0; ri < num_repos; ri = ri + 1 {
    let r = repo_ref(ri)
    g.register_object(r)
    let oi = ri / 8
    let tid = oi * 6 + (ri % 6)
    g.write_tuple(r, "org", Userset(org_ref(oi), ""), Always)
    g.write_tuple(r, "owning_team", Userset(team_ref(tid), ""), Always)

    let base_u = oi * 12
    g.write_tuple(
      r,
      "maintainer",
      DirectUser(user_name(base_u + (ri % 6))),
      Always,
    )
    g.write_tuple(
      r,
      "committer",
      Userset(team_ref(oi * 6 + ((ri + 1) % 6)), "effective_member"),
      pick_caveat(rng),
    )
    g.write_tuple(
      r,
      "triager",
      DirectUser(user_name(base_u + ((ri + 5) % 12))),
      Always,
    )
    g.write_tuple(
      r,
      "release_approver",
      DirectUser(user_name(base_u + ((ri + 2) % 8))),
      And(MfaRequired, MaxRiskScore(40)),
    )
  }

  // Production services linked to org, owning_team, and repository
  for si = 0; si < num_svcs; si = si + 1 {
    let s = svc_ref(si)
    g.register_object(s)
    let oi = si / 6
    let tid = oi * 6 + (si % 6)
    let rid = oi * 8 + (si % 8)
    g.write_tuple(s, "org", Userset(org_ref(oi), ""), Always)
    g.write_tuple(s, "owning_team", Userset(team_ref(tid), ""), Always)
    g.write_tuple(s, "repo", Userset(repo_ref(rid), ""), Always)

    let base_u = oi * 12
    g.write_tuple(
      s,
      "oncall",
      DirectUser(user_name(base_u + ((si + 3) % 10))),
      Always,
    )
    g.write_tuple(
      s,
      "deployer",
      Userset(team_ref(oi * 6 + ((si + 2) % 6)), "active_member"),
      pick_caveat(rng),
    )
    g.write_tuple(
      s,
      "prod_approved",
      DirectUser(user_name(base_u + (si % 5))),
      MfaRequired,
    )
  }

  (g, rng)
}
