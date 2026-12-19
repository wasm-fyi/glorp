// ============================================================================
// Exported Benchmark Entrypoint: CART Gini/MSE Trainer & Cost-Complexity Pruner
// ============================================================================

fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn fnv_mix_int(h : UInt64, v : Int) -> UInt64 {
  fnv_mix(h, v.to_uint64())
}

fn quantize(v : Double, scale : Double) -> UInt64 {
  let s = v * scale
  let r = if s >= 0.0 { s + 0.5 } else { s - 0.5 }
  r.to_int64().reinterpret_as_uint64()
}

fn hash_prune_steps(h0 : UInt64, steps : Array[PruneStep]) -> UInt64 {
  let mut h = fnv_mix_int(h0, steps.length())
  for i = 0; i < steps.length(); i = i + 1 {
    let st = steps[i]
    if i > 0 && st.leaf_count >= steps[i - 1].leaf_count {
      abort("pruned leaf count must strictly decrease")
    }
    if i > 0 && st.train_risk < steps[i - 1].train_risk - 1.0e-9 {
      abort("training risk cannot decrease after pruning")
    }
    h = fnv_mix_int(h, st.leaf_count)
    h = fnv_mix_int(h, st.pruned_node)
    h = fnv_mix(h, quantize(st.alpha, 100000.0))
    h = fnv_mix(h, quantize(st.train_risk, 100000.0))
    h = fnv_mix(h, quantize(st.val_metric, 100000.0))
  }
  h
}

pub fn benchmark() -> UInt64 {
  let mut hash = 14695981039346656037UL

  // 1. Classification Dataset A (3 classes, 180 train + 90 val, 6 features)
  let cls1 = make_nonlinear_cls(180, 90, 6, 3, 0xCA710001UL)
  let tree1 = fit_cart_classification(cls1, 10, 4, 2)
  let (steps1, best1) = cost_complexity_prune_cls(tree1, cls1)
  hash = fnv_mix_int(hash, tree1.nodes.length())
  hash = fnv_mix_int(hash, collect_active_nodes(best1))
  hash = hash_prune_steps(hash, steps1)

  // 2. Classification Dataset B (4 classes, 160 train + 80 val, 8 features)
  let cls2 = make_nonlinear_cls(160, 80, 8, 4, 0xCA710002UL)
  let tree2 = fit_cart_classification(cls2, 9, 4, 2)
  let (steps2, best2) = cost_complexity_prune_cls(tree2, cls2)
  hash = fnv_mix_int(hash, tree2.nodes.length())
  hash = fnv_mix_int(hash, collect_active_nodes(best2))
  hash = hash_prune_steps(hash, steps2)

  // 3. Regression Dataset (Friedman non-linear, 180 train + 90 val, 5 features)
  let reg1 = make_friedman_reg(180, 90, 5, 0xCA710003UL)
  let rtree = fit_cart_regression(reg1, 9, 5, 2)
  let (rsteps, rbest) = cost_complexity_prune_reg(rtree, reg1)
  hash = fnv_mix_int(hash, rtree.nodes.length())
  hash = fnv_mix_int(hash, collect_active_nodes(rbest))
  hash = hash_prune_steps(hash, rsteps)

  // Verify best pruned regression tree beats constant mean baseline
  let val_mse = eval_reg_mse(rbest, reg1, reg1.n_train, reg1.n_train + reg1.n_val)
  let root_mse = eval_reg_mse(
    {
      task: rbest.task,
      n_train: rbest.n_train,
      nodes: [
        {
          is_leaf: true,
          feature: -1,
          threshold: 0.0,
          left: -1,
          right: -1,
          pred_class: 0,
          pred_value: rbest.nodes[rbest.root].pred_value,
          n_samples: rbest.nodes[rbest.root].n_samples,
          node_risk: rbest.nodes[rbest.root].node_risk,
        },
      ],
      root: 0,
    },
    reg1,
    reg1.n_train,
    reg1.n_train + reg1.n_val,
  )
  if val_mse >= root_mse {
    abort("pruned CART regression tree failed to beat root baseline")
  }
  hash = fnv_mix(hash, quantize(val_mse, 10000.0))

  hash
}
