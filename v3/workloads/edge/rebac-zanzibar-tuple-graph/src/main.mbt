// Benchmark Entrypoint: Google Zanzibar ReBAC Userset-Rewrite Evaluator on WasmGC

fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 31)
}

fn outcome_code(o : CheckOutcome) -> UInt64 {
  match o {
    Allowed => 1UL
    Denied => 2UL
    CyclePruned => 3UL
  }
}

fn hash_expand_tree(tree : ExpandTree, h_in : UInt64) -> (UInt64, Int) {
  match tree {
    LeafDirect(o, rel, subs) => {
      let mut h = mix64(h_in, 11UL)
      h = mix64(h, o.ns.length().to_uint64())
      h = mix64(h, o.id.length().to_uint64())
      h = mix64(h, rel.length().to_uint64())
      h = mix64(h, subs.length().to_uint64())
      (h, 1 + subs.length())
    }
    UnionNode(children) => {
      let mut h = mix64(h_in, 17UL)
      let mut cnt = 1
      for i = 0; i < children.length(); i = i + 1 {
        let (nh, c) = hash_expand_tree(children[i], h)
        h = nh
        cnt = cnt + c
      }
      (h, cnt)
    }
    IntersectionNode(children) => {
      let mut h = mix64(h_in, 23UL)
      let mut cnt = 1
      for i = 0; i < children.length(); i = i + 1 {
        let (nh, c) = hash_expand_tree(children[i], h)
        h = nh
        cnt = cnt + c
      }
      (h, cnt)
    }
    ExclusionNode(a, b) => {
      let (h1, c1) = hash_expand_tree(a, mix64(h_in, 29UL))
      let (h2, c2) = hash_expand_tree(b, h1)
      (h2, 1 + c1 + c2)
    }
    ComputedNode(rel, child) => {
      let (h1, c1) = hash_expand_tree(
        child,
        mix64(mix64(h_in, 31UL), rel.length().to_uint64()),
      )
      (h1, 1 + c1)
    }
    TtuNode(ts, comp, children) => {
      let mut h = mix64(
        mix64(mix64(h_in, 37UL), ts.length().to_uint64()),
        comp.length().to_uint64(),
      )
      let mut cnt = 1
      for i = 0; i < children.length(); i = i + 1 {
        let (nh, c) = hash_expand_tree(children[i], h)
        h = nh
        cnt = cnt + c
      }
      (h, cnt)
    }
    CycleCutoff(_, _) => (mix64(h_in, 41UL), 1)
    DepthCutoff(_, _) => (mix64(h_in, 43UL), 1)
  }
}

fn run_snapshot_suite(
  schema : Schema,
  graph : TupleGraph,
  zookie : Int,
  ctx : CheckContext,
  rng : Rng,
  h_in : UInt64,
  audit_buf : @buffer.Buffer,
) -> UInt64 {
  let audit_acc : Ref[UInt64] = { val: 0x123456789abcdef0UL }
  let allow_cnt : Ref[Int] = { val: 0 }
  let deny_cnt : Ref[Int] = { val: 0 }

  // Typed function reference audit callback
  let hook : (CheckKey, CheckOutcome, Int) -> Unit = fn(key, out, hops) {
    let code = outcome_code(out)
    audit_acc.val = mix64(
      audit_acc.val,
      (code << 20) ^ (hops.to_uint64() << 8) ^ key.relation.length().to_uint64(),
    )
    if out == Allowed {
      allow_cnt.val = allow_cnt.val + 1
    } else {
      deny_cnt.val = deny_cnt.val + 1
    }
  }

  let ev = new_evaluator(schema, graph, zookie, ctx, hook)
  let mut h = h_in

  // 1. Document checks: can_view, can_edit, can_view_confidential, can_share
  let doc_rels = [
    "can_view", "can_edit", "can_view_confidential", "can_share", "can_comment",
  ]
  for q = 0; q < 260; q = q + 1 {
    let di = rng.next_int(120)
    let oi = di / 30
    // 75% intra-org, 25% cross-org checks
    let uid = if rng.next_int(4) < 3 {
      oi * 12 + rng.next_int(12)
    } else {
      rng.next_int(48)
    }
    let rel = doc_rels[q % doc_rels.length()]
    let (res, hops) = ev.check(doc_ref(di), rel, user_name(uid))
    h = mix64(h, (outcome_code(res) << 16) | hops.to_uint64())
  }

  // 2. Repository checks: can_read, can_push, can_merge_protected
  let repo_rels = ["can_read", "can_push", "can_merge_protected"]
  for q = 0; q < 140; q = q + 1 {
    let ri = rng.next_int(32)
    let oi = ri / 8
    let uid = if rng.next_int(5) < 4 {
      oi * 12 + rng.next_int(12)
    } else {
      rng.next_int(48)
    }
    let rel = repo_rels[q % repo_rels.length()]
    let (res, hops) = ev.check(repo_ref(ri), rel, user_name(uid))
    h = mix64(h, (outcome_code(res) << 16) | hops.to_uint64())
  }

  // 3. Service deployment checks: can_deploy_staging, can_deploy_prod
  let svc_rels = ["can_deploy_staging", "can_deploy_prod"]
  for q = 0; q < 120; q = q + 1 {
    let si = rng.next_int(24)
    let oi = si / 6
    let uid = oi * 12 + rng.next_int(12)
    let rel = svc_rels[q % svc_rels.length()]
    let (res, hops) = ev.check(svc_ref(si), rel, user_name(uid))
    h = mix64(h, (outcome_code(res) << 16) | hops.to_uint64())
  }

  // 4. Folder & Team checks specifically targeting deep cycles
  for q = 0; q < 80; q = q + 1 {
    let fi = (q * 7) % 60
    let uid = (q * 5) % 48
    let (r1, h1) = ev.check(folder_ref(fi), "effective_viewer", user_name(uid))
    let (r2, h2) = ev.check(
      team_ref(q % 24),
      "active_member",
      user_name(uid),
    )
    h = mix64(h, (outcome_code(r1) << 24) ^ (outcome_code(r2) << 16) ^ (h1 + h2).to_uint64())
  }

  // 5. Expand API over documents, repositories, and services
  for i = 0; i < 8; i = i + 1 {
    let t1 = ev.expand(doc_ref(i * 13 % 120), "can_view_confidential", 5)
    let (eh1, ec1) = hash_expand_tree(t1, h)
    h = mix64(eh1, ec1.to_uint64())
    let t2 = ev.expand(svc_ref(i * 3 % 24), "can_deploy_prod", 5)
    let (eh2, ec2) = hash_expand_tree(t2, h)
    h = mix64(eh2, ec2.to_uint64())
  }

  // 6. LookupResources (reverse graph reachability + verified check)
  for u = 0; u < 16; u = u + 1 {
    let uid = (u * 3) % 48
    let docs = ev.lookup_resources("document", "can_view", user_name(uid))
    let svcs = ev.lookup_resources("service", "can_deploy_staging", user_name(uid))
    h = mix64(h, (docs.length().to_uint64() << 12) | svcs.length().to_uint64())
    for k = 0; k < docs.length(); k = k + 1 {
      h = mix64(h, docs[k].id.length().to_uint64())
    }
  }

  if allow_cnt.val == 0 || deny_cnt.val == 0 || ev.stats.cycle_cutoffs == 0 || ev.stats.cache_hits == 0 || ev.stats.caveat_evals == 0 {
    abort("expected diverse ReBAC outcomes, cycles, memo hits, and caveats")
  }
  // Record audit counters into binary buffer
  audit_buf.write_int_le(ev.stats.checks_executed)
  audit_buf.write_int_le(ev.stats.cache_hits)
  audit_buf.write_int_le(ev.stats.cycle_cutoffs)
  audit_buf.write_int_le(allow_cnt.val)
  audit_buf.write_int_le(deny_cnt.val)

  h = mix64(h, audit_acc.val)
  h = mix64(h, ev.stats.cache_hits.to_uint64())
  h = mix64(h, ev.stats.cache_misses.to_uint64())
  h = mix64(h, ev.stats.cycle_cutoffs.to_uint64())
  h = mix64(h, ev.stats.caveat_evals.to_uint64())
  h = mix64(h, ev.stats.caveat_denies.to_uint64())
  h = mix64(h, ev.stats.ttu_hops.to_uint64())
  h
}

pub fn benchmark() -> UInt64 {
  let schema = build_enterprise_schema()
  let (graph, rng) = populate_enterprise_graph()
  let audit_buf = @buffer.Buffer(capacity=256)
  let mut h : UInt64 = 0xcbf29ce484222325UL

  // Snapshot 1 (zookie=1): Corporate office, MFA verified, low risk
  let ctx1 : CheckContext = {
    region: "us-west",
    ip_prefix: 10,
    timestamp: 14,
    mfa_verified: true,
    risk_score: 22,
  }
  h = run_snapshot_suite(schema, graph, 1, ctx1, rng, h, audit_buf)

  // Live Zanzibar tuple mutations -> bump to Zookie 2:
  // Suspend 2 previously active users, grant emergency oncall/editor access, revoke a block
  let z2 = graph.bump_zookie()
  graph.write_tuple(org_ref(0), "suspended", DirectUser(user_name(3)), Always)
  graph.write_tuple(org_ref(1), "suspended", DirectUser(user_name(14)), Always)
  let _ = graph.delete_tuple(
    org_ref(0),
    "suspended",
    DirectUser(user_name(11)),
  )
  graph.write_tuple(
    svc_ref(0),
    "prod_approved",
    DirectUser(user_name(6)),
    MfaRequired,
  )
  graph.write_tuple(
    doc_ref(7),
    "clearance_holder",
    DirectUser(user_name(5)),
    RegionMatch("eu-central"),
  )

  // Snapshot 2 (zookie=2): Remote EU login, no MFA, elevated risk
  let ctx2 : CheckContext = {
    region: "eu-central",
    ip_prefix: 192,
    timestamp: 21,
    mfa_verified: false,
    risk_score: 55,
  }
  h = run_snapshot_suite(schema, graph, z2, ctx2, rng, h, audit_buf)

  // Snapshot 3 (historical MVCC read back at zookie=1 with high-trust APAC context)
  let ctx3 : CheckContext = {
    region: "ap-south",
    ip_prefix: 10,
    timestamp: 10,
    mfa_verified: true,
    risk_score: 18,
  }
  h = run_snapshot_suite(schema, graph, 1, ctx3, rng, h, audit_buf)

  let bytes = audit_buf.to_bytes()
  for i = 0; i < bytes.length(); i = i + 1 {
    h = mix64(h, bytes[i].to_uint64())
  }
  h = mix64(h, graph.total_tuples.to_uint64())
  h
}
