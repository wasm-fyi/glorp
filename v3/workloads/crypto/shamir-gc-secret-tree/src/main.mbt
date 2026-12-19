fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

fn hash_bigint(h : UInt64, x : @bigint.BigInt) -> UInt64 {
  let mask64 = @bigint.BigInt::from_uint64(0xffffffffffffffffUL)
  let lo = (x & mask64).to_uint64()
  let hi = ((x >> 64) & mask64).to_uint64()
  fnv_mix(fnv_mix(h, lo), hi)
}

fn build_org_policy() -> AccessNode {
  let exec = Threshold(2, [
    Leaf(1, "CEO"),
    Leaf(2, "CFO"),
    Leaf(3, "CTO"),
  ])
  let sec_ops = Threshold(2, [
    Leaf(4, "OpsLead"),
    Leaf(5, "SecEng1"),
    Leaf(6, "SecEng2"),
  ])
  let security = Threshold(2, [
    Leaf(7, "CISO"),
    sec_ops,
  ])
  let board = Threshold(3, [
    Leaf(8, "BoardA"),
    Leaf(9, "BoardB"),
    Leaf(10, "BoardC"),
    Leaf(11, "BoardD"),
    Leaf(12, "BoardE"),
  ])
  let audit = Threshold(2, [
    Leaf(13, "Auditor1"),
    Leaf(14, "Auditor2"),
    Leaf(15, "LegalCounsel"),
  ])
  Threshold(3, [exec, security, board, audit])
}

fn subset_map(
  shares : Array[Share],
  allowed_ids : Array[Int],
) -> @hashmap.HashMap[Int, @bigint.BigInt] {
  let m : @hashmap.HashMap[Int, @bigint.BigInt] = @hashmap.new()
  for i = 0; i < shares.length(); i = i + 1 {
    let s = shares[i]
    for j = 0; j < allowed_ids.length(); j = j + 1 {
      if s.id == allowed_ids[j] {
        m.set(s.id, s.value)
      }
    }
  }
  m
}

pub fn benchmark() -> UInt64 {
  let field = FieldCtx::new_mersenne127()
  let rng = SplitMix64::new(0x5368616d69724743UL)
  let tree = build_org_policy()

  let master_secret = rng.next_field(field)
  let shares : Array[Share] = []
  deal_tree(field, rng, tree, master_secret, shares)

  if shares.length() != count_leaves(tree) {
    return 0UL
  }

  let allow_all : (Int, @bigint.BigInt) -> Bool = fn(id, v) {
    id > 0 && v.compare_int(0) >= 0
  }

  // Case 1: Exec (1,3) + Security (7, 4,5) + Board (8,10,12) -> valid 3-of-4 top quorum
  let q1 = subset_map(shares, [1, 3, 7, 4, 5, 8, 10, 12])
  let r1 = match reconstruct_tree(field, tree, q1, allow_all) {
    Some(s) => s
    None => return 0UL
  }
  if r1 != master_secret {
    return 0UL
  }

  // Case 2: Exec (2,3) + Board (9,11,12) + Audit (13,15) -> alternate valid quorum
  let q2 = subset_map(shares, [2, 3, 9, 11, 12, 13, 15])
  let r2 = match reconstruct_tree(field, tree, q2, allow_all) {
    Some(s) => s
    None => return 0UL
  }
  if r2 != master_secret {
    return 0UL
  }

  // Case 3: Insufficient quorum (Exec 1/2, Security missing CISO, Board 3/5, Audit 2/3 -> only 2 top branches!)
  let q_bad = subset_map(shares, [1, 4, 5, 8, 9, 10, 13, 14])
  match reconstruct_tree(field, tree, q_bad, allow_all) {
    Some(_) => return 0UL
    None => ()
  }

  // Case 4: Policy revocation filter (block BoardA id=8, leaving only 2 board shares -> fails; with BoardD added -> succeeds)
  let no_board_a : (Int, @bigint.BigInt) -> Bool = fn(id, _v) { id != 8 }
  let q_revoked = subset_map(shares, [1, 2, 7, 5, 6, 8, 9, 10])
  match reconstruct_tree(field, tree, q_revoked, no_board_a) {
    Some(_) => return 0UL
    None => ()
  }

  // Case 5: Proactive secret re-sharing (add zero-secret tree shares Z_i, reconstruct == master_secret)
  let zero_shares : Array[Share] = []
  deal_tree(field, rng, tree, @bigint.BigInt::from_int(0), zero_shares)
  let refreshed : Array[Share] = []
  for i = 0; i < shares.length(); i = i + 1 {
    let s = shares[i]
    let z = zero_shares[i]
    refreshed.push({ id: s.id, role: s.role, value: field.add(s.value, z.value) })
  }
  let q_ref = subset_map(refreshed, [1, 2, 7, 4, 6, 13, 14])
  let r_ref = match reconstruct_tree(field, tree, q_ref, allow_all) {
    Some(s) => s
    None => return 0UL
  }
  if r_ref != master_secret {
    return 0UL
  }

  let mut h = 14695981039346656037UL
  h = hash_bigint(h, master_secret)
  for i = 0; i < refreshed.length(); i = i + 1 {
    h = fnv_mix(h, refreshed[i].id.to_uint64())
    h = hash_bigint(h, refreshed[i].value)
  }
  h
}
