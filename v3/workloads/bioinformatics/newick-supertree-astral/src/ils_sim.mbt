///|
pub struct SpeciesBranch {
  id : Int
  parent : Int // -1 for root
  left_child : Int
  right_child : Int
  taxon : Int // >= 0 for leaf
  length_cu : Double // coalescent units (short = strong ILS!)
  clade_mask : UInt
}

///|
pub struct SpeciesModel {
  branches : Array[SpeciesBranch]
  root_id : Int
  leaf_branch_ids : FixedArray[Int]
}

///|
pub fn build_reference_species_tree() -> SpeciesModel {
  // Build a balanced-with-pectinate-subclade 18-taxon species tree with short
  // internal coalescent lengths (0.35 - 1.1 CU) inducing substantial ILS.
  let branches : Array[SpeciesBranch] = []
  let leaf_branch_ids = FixedArray::make(N_TAXA, 0)

  fn mk_leaf(taxon : Int, len_cu : Double) -> Int {
    let id = branches.length()
    branches.push({
      id,
      parent: -1,
      left_child: -1,
      right_child: -1,
      taxon,
      length_cu: len_cu,
      clade_mask: 1U << taxon,
    })
    leaf_branch_ids[taxon] = id
    id
  }

  fn mk_internal(l : Int, r : Int, len_cu : Double) -> Int {
    let id = branches.length()
    let mask = branches[l].clade_mask | branches[r].clade_mask
    branches.push({
      id,
      parent: -1,
      left_child: l,
      right_child: r,
      taxon: -1,
      length_cu: len_cu,
      clade_mask: mask,
    })
    id
  }

  // Clade A: ((T0,T1),(T2,(T3,T4)))
  let c01 = mk_internal(mk_leaf(0, 1.0), mk_leaf(1, 1.0), 0.45)
  let c34 = mk_internal(mk_leaf(3, 1.0), mk_leaf(4, 1.0), 0.40)
  let c234 = mk_internal(mk_leaf(2, 1.0), c34, 0.55)
  let clade_a = mk_internal(c01, c234, 0.70)

  // Clade B: (((T5,T6),T7),(T8,T9))
  let c56 = mk_internal(mk_leaf(5, 1.0), mk_leaf(6, 1.0), 0.50)
  let c567 = mk_internal(c56, mk_leaf(7, 1.0), 0.42)
  let c89 = mk_internal(mk_leaf(8, 1.0), mk_leaf(9, 1.0), 0.60)
  let clade_b = mk_internal(c567, c89, 0.65)

  let clade_ab = mk_internal(clade_a, clade_b, 0.50)

  // Clade C: ((T10,T11),(T12,T13))
  let c1011 = mk_internal(mk_leaf(10, 1.0), mk_leaf(11, 1.0), 0.48)
  let c1213 = mk_internal(mk_leaf(12, 1.0), mk_leaf(13, 1.0), 0.52)
  let clade_c = mk_internal(c1011, c1213, 0.62)

  // Clade D: ((T14,T15),(T16,T17))
  let c1415 = mk_internal(mk_leaf(14, 1.0), mk_leaf(15, 1.0), 0.44)
  let c1617 = mk_internal(mk_leaf(16, 1.0), mk_leaf(17, 1.0), 0.58)
  let clade_d = mk_internal(c1415, c1617, 0.68)

  let clade_cd = mk_internal(clade_c, clade_d, 0.55)
  let root_id = mk_internal(clade_ab, clade_cd, 100.0)

  // Link parents
  for i = 0; i < branches.length(); i = i + 1 {
    let br = branches[i]
    if br.left_child >= 0 {
      let lc = branches[br.left_child]
      branches[br.left_child] = { ..lc, parent: i }
    }
    if br.right_child >= 0 {
      let rc = branches[br.right_child]
      branches[br.right_child] = { ..rc, parent: i }
    }
  }

  { branches, root_id, leaf_branch_ids }
}

///|
priv struct CoalLineage {
  newick : String
  time : Double
}

///|
fn format_len(v : Double) -> String {
  let millis = (v * 1000.0 + 0.5).to_int()
  let clamped = if millis < 1 { 1 } else { millis }
  let whole = clamped / 1000
  let frac = clamped % 1000
  let buf = StringBuilder::new()
  buf.write_string(whole.to_string())
  buf.write_char('.')
  if frac < 100 {
    buf.write_char('0')
  }
  if frac < 10 {
    buf.write_char('0')
  }
  buf.write_string(frac.to_string())
  buf.to_string()
}

///|
/// Simulate a gene tree under the multispecies coalescent along `model`
/// (with optional taxon dropout) and return its Newick string.
pub fn simulate_ils_gene_tree_newick(
  model : SpeciesModel,
  rng : SplitMix,
  allow_dropout : Bool,
) -> String {
  let n_br = model.branches.length()
  let active : Array[Array[CoalLineage]] = []
  for _i = 0; _i < n_br; _i = _i + 1 {
    active.push([])
  }

  // Sample leaves (drop ~8% of taxa on half the loci for realistic supertree incomplete taxa)
  let mut present_cnt = 0
  for t = 0; t < N_TAXA; t = t + 1 {
    let drop = allow_dropout && rng.next_f64() < 0.08
    if not(drop) {
      let br_id = model.leaf_branch_ids[t]
      active[br_id].push({ newick: "T" + t.to_string(), time: 0.0 })
      present_cnt = present_cnt + 1
    }
  }
  if present_cnt < 5 {
    for t = 0; t < 6; t = t + 1 {
      let br_id = model.leaf_branch_ids[t]
      if active[br_id].length() == 0 {
        active[br_id].push({ newick: "T" + t.to_string(), time: 0.0 })
      }
    }
  }

  // Process branches bottom-up (leaves were appended before parents in build_reference_species_tree)
  for b = 0; b < n_br; b = b + 1 {
    let br = model.branches[b]
    let lin = active[b]
    // First receive from children if internal (children already pushed to parent!)
    let mut elapsed = 0.0
    let max_t = br.length_cu
    while lin.length() > 1 {
      let k = lin.length()
      let rate = (k * (k - 1)).to_double() * 0.5
      let u = rng.next_f64()
      let safe_u = if u < 1.0e-12 { 1.0e-12 } else { u }
      let dt = -@math.ln(safe_u) / rate
      if br.parent >= 0 && elapsed + dt >= max_t {
        break
      }
      elapsed = elapsed + dt
      let i1 = rng.next_int(k)
      let mut i2 = rng.next_int(k - 1)
      if i2 >= i1 {
        i2 = i2 + 1
      }
      let lo = if i1 < i2 { i1 } else { i2 }
      let hi = if i1 < i2 { i2 } else { i1 }
      let b_node = lin.remove(hi)
      let a_node = lin.remove(lo)
      let len_a = elapsed - a_node.time
      let len_b = elapsed - b_node.time
      let merged = "(" +
        a_node.newick +
        ":" +
        format_len(len_a) +
        "," +
        b_node.newick +
        ":" +
        format_len(len_b) +
        ")"
      lin.push({ newick: merged, time: elapsed })
    }

    if br.parent >= 0 {
      for i = 0; i < lin.length(); i = i + 1 {
        let item = lin[i]
        active[br.parent].push({ newick: item.newick, time: item.time - max_t })
      }
    }
  }

  let root_lin = active[model.root_id]
  if root_lin.length() > 0 {
    root_lin[0].newick + ";"
  } else {
    "(T0:1.0,T1:1.0);"
  }
}
