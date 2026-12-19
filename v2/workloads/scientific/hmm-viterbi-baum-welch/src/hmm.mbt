/// Hidden Markov Model engine:
/// - Log-space Viterbi decoder with backpointer path reconstruction
/// - Log-space Forward-Backward (exact log-sum-exp reference)
/// - Rabiner scaled Forward-Backward (alpha/beta/c_t scaling)
/// - Multi-sequence Baum-Welch EM parameter estimation with Dirichlet smoothing

pub struct Hmm {
  n_states : Int
  n_obs : Int
  pi : FixedArray[Double]       // [N]
  trans : FixedArray[Double]    // [N * N] row-major A[i, j]
  emit : FixedArray[Double]     // [N * M] row-major B[i, k]
  log_pi : FixedArray[Double]   // [N]
  log_trans : FixedArray[Double]
  log_emit : FixedArray[Double]
}

pub fn Hmm::new(n_states : Int, n_obs : Int) -> Hmm {
  {
    n_states,
    n_obs,
    pi: FixedArray::make(n_states, 0.0),
    trans: FixedArray::make(n_states * n_states, 0.0),
    emit: FixedArray::make(n_states * n_obs, 0.0),
    log_pi: FixedArray::make(n_states, NEG_INF),
    log_trans: FixedArray::make(n_states * n_states, NEG_INF),
    log_emit: FixedArray::make(n_states * n_obs, NEG_INF),
  }
}

pub fn Hmm::sync_logs(self : Hmm) -> Unit {
  let n = self.n_states
  let m = self.n_obs
  for i = 0; i < n; i = i + 1 {
    self.log_pi[i] = pure_ln(self.pi[i])
    let row_a = i * n
    for j = 0; j < n; j = j + 1 {
      self.log_trans[row_a + j] = pure_ln(self.trans[row_a + j])
    }
    let row_b = i * m
    for k = 0; k < m; k = k + 1 {
      self.log_emit[row_b + k] = pure_ln(self.emit[row_b + k])
    }
  }
}

/// Normalize all probability rows with optional floor smoothing.
pub fn Hmm::normalize(self : Hmm, floor_prob : Double) -> Unit {
  let n = self.n_states
  let m = self.n_obs
  let mut sum_pi = 0.0
  for i = 0; i < n; i = i + 1 {
    let v = if self.pi[i] < floor_prob { floor_prob } else { self.pi[i] }
    self.pi[i] = v
    sum_pi = sum_pi + v
  }
  for i = 0; i < n; i = i + 1 {
    self.pi[i] = self.pi[i] / sum_pi
  }
  for i = 0; i < n; i = i + 1 {
    let row_a = i * n
    let mut sum_a = 0.0
    for j = 0; j < n; j = j + 1 {
      let v = if self.trans[row_a + j] < floor_prob {
        floor_prob
      } else {
        self.trans[row_a + j]
      }
      self.trans[row_a + j] = v
      sum_a = sum_a + v
    }
    for j = 0; j < n; j = j + 1 {
      self.trans[row_a + j] = self.trans[row_a + j] / sum_a
    }
    let row_b = i * m
    let mut sum_b = 0.0
    for k = 0; k < m; k = k + 1 {
      let v = if self.emit[row_b + k] < floor_prob {
        floor_prob
      } else {
        self.emit[row_b + k]
      }
      self.emit[row_b + k] = v
      sum_b = sum_b + v
    }
    for k = 0; k < m; k = k + 1 {
      self.emit[row_b + k] = self.emit[row_b + k] / sum_b
    }
  }
  self.sync_logs()
}

/// Log-space Viterbi decoder returning (best_log_prob, decoded_path).
pub fn viterbi_decode(hmm : Hmm, obs : FixedArray[Int], t_len : Int) -> (Double, FixedArray[Int]) {
  let n = hmm.n_states
  let m = hmm.n_obs
  let mut dp_prev = FixedArray::make(n, NEG_INF)
  let mut dp_curr = FixedArray::make(n, NEG_INF)
  let psi = FixedArray::make(t_len * n, 0)

  let o0 = obs[0]
  for i = 0; i < n; i = i + 1 {
    dp_prev[i] = hmm.log_pi[i] + hmm.log_emit[i * m + o0]
  }

  for t = 1; t < t_len; t = t + 1 {
    let ot = obs[t]
    let psi_row = t * n
    for j = 0; j < n; j = j + 1 {
      let mut best_val = NEG_INF
      let mut best_idx = 0
      for i = 0; i < n; i = i + 1 {
        let cand = dp_prev[i] + hmm.log_trans[i * n + j]
        if cand > best_val {
          best_val = cand
          best_idx = i
        }
      }
      dp_curr[j] = best_val + hmm.log_emit[j * m + ot]
      psi[psi_row + j] = best_idx
    }
    let tmp = dp_prev
    dp_prev = dp_curr
    dp_curr = tmp
  }

  let mut best_final = NEG_INF
  let mut last_state = 0
  for i = 0; i < n; i = i + 1 {
    if dp_prev[i] > best_final {
      best_final = dp_prev[i]
      last_state = i
    }
  }

  let path = FixedArray::make(t_len, 0)
  path[t_len - 1] = last_state
  let mut cur = last_state
  for t = t_len - 1; t >= 1; t = t - 1 {
    cur = psi[t * n + cur]
    path[t - 1] = cur
  }
  (best_final, path)
}

/// Pure log-domain Forward-Backward returning log P(O | hmm).
/// Used as numerical oracle against scaled Forward-Backward.
pub fn log_forward_likelihood(hmm : Hmm, obs : FixedArray[Int], t_len : Int) -> Double {
  let n = hmm.n_states
  let m = hmm.n_obs
  let mut alpha_prev = FixedArray::make(n, NEG_INF)
  let mut alpha_curr = FixedArray::make(n, NEG_INF)
  let terms = FixedArray::make(n, NEG_INF)

  let o0 = obs[0]
  for i = 0; i < n; i = i + 1 {
    alpha_prev[i] = hmm.log_pi[i] + hmm.log_emit[i * m + o0]
  }

  for t = 1; t < t_len; t = t + 1 {
    let ot = obs[t]
    for j = 0; j < n; j = j + 1 {
      for i = 0; i < n; i = i + 1 {
        terms[i] = alpha_prev[i] + hmm.log_trans[i * n + j]
      }
      alpha_curr[j] = log_sum_exp(terms, 0, n) + hmm.log_emit[j * m + ot]
    }
    let tmp = alpha_prev
    alpha_prev = alpha_curr
    alpha_curr = tmp
  }
  log_sum_exp(alpha_prev, 0, n)
}

pub struct FbWorkspace {
  alpha : FixedArray[Double]   // [T * N]
  beta : FixedArray[Double]    // [T * N]
  scale : FixedArray[Double]   // [T] (c_t = 1 / sum alpha_tilde_t)
  gamma : FixedArray[Double]   // [T * N]
}

pub fn FbWorkspace::new(max_t : Int, max_n : Int) -> FbWorkspace {
  {
    alpha: FixedArray::make(max_t * max_n, 0.0),
    beta: FixedArray::make(max_t * max_n, 0.0),
    scale: FixedArray::make(max_t, 1.0),
    gamma: FixedArray::make(max_t * max_n, 0.0),
  }
}

/// Rabiner scaled Forward-Backward pass returning log P(O | hmm).
pub fn scaled_forward_backward(
  hmm : Hmm,
  obs : FixedArray[Int],
  t_len : Int,
  ws : FbWorkspace,
) -> Double {
  let n = hmm.n_states
  let m = hmm.n_obs

  // Forward pass t = 0
  let o0 = obs[0]
  let mut c0_sum = 0.0
  for i = 0; i < n; i = i + 1 {
    let v = hmm.pi[i] * hmm.emit[i * m + o0]
    ws.alpha[i] = v
    c0_sum = c0_sum + v
  }
  let c0 = if c0_sum > 1.0e-300 { 1.0 / c0_sum } else { 1.0e300 }
  ws.scale[0] = c0
  for i = 0; i < n; i = i + 1 {
    ws.alpha[i] = ws.alpha[i] * c0
  }

  // Forward pass t = 1..T-1
  for t = 1; t < t_len; t = t + 1 {
    let ot = obs[t]
    let row = t * n
    let prev = (t - 1) * n
    let mut sum = 0.0
    for j = 0; j < n; j = j + 1 {
      let mut acc = 0.0
      for i = 0; i < n; i = i + 1 {
        acc = acc + ws.alpha[prev + i] * hmm.trans[i * n + j]
      }
      let v = acc * hmm.emit[j * m + ot]
      ws.alpha[row + j] = v
      sum = sum + v
    }
    let ct = if sum > 1.0e-300 { 1.0 / sum } else { 1.0e300 }
    ws.scale[t] = ct
    for j = 0; j < n; j = j + 1 {
      ws.alpha[row + j] = ws.alpha[row + j] * ct
    }
  }

  // Backward pass t = T-1 down to 0
  let last_row = (t_len - 1) * n
  let c_last = ws.scale[t_len - 1]
  for i = 0; i < n; i = i + 1 {
    ws.beta[last_row + i] = c_last
  }
  for t = t_len - 2; t >= 0; t = t - 1 {
    let ot1 = obs[t + 1]
    let row = t * n
    let next = (t + 1) * n
    let ct = ws.scale[t]
    for i = 0; i < n; i = i + 1 {
      let row_a = i * n
      let mut acc = 0.0
      for j = 0; j < n; j = j + 1 {
        acc = acc + hmm.trans[row_a + j] * hmm.emit[j * m + ot1] * ws.beta[next + j]
      }
      ws.beta[row + i] = acc * ct
    }
  }

  // Posterior marginals gamma_t(i) = alpha_hat_t(i) * beta_hat_t(i) / c_t
  let mut log_lik = 0.0
  for t = 0; t < t_len; t = t + 1 {
    let ct = ws.scale[t]
    log_lik = log_lik - pure_ln(ct)
    let row = t * n
    let mut g_sum = 0.0
    for i = 0; i < n; i = i + 1 {
      let g = ws.alpha[row + i] * ws.beta[row + i] / ct
      ws.gamma[row + i] = g
      g_sum = g_sum + g
    }
    if g_sum > 1.0e-300 {
      for i = 0; i < n; i = i + 1 {
        ws.gamma[row + i] = ws.gamma[row + i] / g_sum
      }
    }
  }
  log_lik
}

/// Multi-sequence Baum-Welch EM training for `iters` epochs.
/// Returns (final_log_lik, prev_log_lik, monotonic_ok).
pub fn baum_welch_train(
  hmm : Hmm,
  seqs : Array[FixedArray[Int]],
  seq_len : Int,
  iters : Int,
  dirichlet_prior : Double,
) -> (Double, Double, Bool) {
  let n = hmm.n_states
  let m = hmm.n_obs
  let num_seqs = seqs.length()
  let ws = FbWorkspace::new(seq_len, n)

  let pi_acc = FixedArray::make(n, 0.0)
  let a_num = FixedArray::make(n * n, 0.0)
  let a_den = FixedArray::make(n, 0.0)
  let b_num = FixedArray::make(n * m, 0.0)
  let b_den = FixedArray::make(n, 0.0)

  let mut prev_ll = NEG_INF
  let mut curr_ll = NEG_INF
  let mut monotonic_ok = true

  for iter = 0; iter < iters; iter = iter + 1 {
    for i = 0; i < n; i = i + 1 {
      pi_acc[i] = dirichlet_prior
      a_den[i] = dirichlet_prior * n.to_double()
      b_den[i] = dirichlet_prior * m.to_double()
      for j = 0; j < n; j = j + 1 {
        a_num[i * n + j] = dirichlet_prior
      }
      for k = 0; k < m; k = k + 1 {
        b_num[i * m + k] = dirichlet_prior
      }
    }

    let mut total_ll = 0.0
    for s = 0; s < num_seqs; s = s + 1 {
      let obs = seqs[s]
      total_ll = total_ll + scaled_forward_backward(hmm, obs, seq_len, ws)

      // Accumulate pi from t = 0
      for i = 0; i < n; i = i + 1 {
        pi_acc[i] = pi_acc[i] + ws.gamma[i]
      }

      // Accumulate transition expectations xi_t(i, j) for t = 0..T-2
      for t = 0; t < seq_len - 1; t = t + 1 {
        let ot1 = obs[t + 1]
        let row_t = t * n
        let row_t1 = (t + 1) * n
        for i = 0; i < n; i = i + 1 {
          let gi = ws.gamma[row_t + i]
          a_den[i] = a_den[i] + gi
          let ai = ws.alpha[row_t + i]
          let row_a = i * n
          for j = 0; j < n; j = j + 1 {
            // Note: with Rabiner scaling, alpha_hat[t,i] * A[i,j] * B[j,o_{t+1}] * beta_hat[t+1,j] == xi_t(i, j)!
            let xi = ai * hmm.trans[row_a + j] * hmm.emit[j * m + ot1] * ws.beta[row_t1 + j]
            a_num[row_a + j] = a_num[row_a + j] + xi
          }
        }
      }

      // Accumulate emission expectations across all t = 0..T-1
      for t = 0; t < seq_len; t = t + 1 {
        let ot = obs[t]
        let row_t = t * n
        for i = 0; i < n; i = i + 1 {
          let g = ws.gamma[row_t + i]
          b_den[i] = b_den[i] + g
          b_num[i * m + ot] = b_num[i * m + ot] + g
        }
      }
    }

    if iter > 0 && total_ll < prev_ll - 1.0e-5 {
      monotonic_ok = false
    }
    prev_ll = curr_ll
    curr_ll = total_ll

    // M-step update
    let mut pi_sum = 0.0
    for i = 0; i < n; i = i + 1 {
      pi_sum = pi_sum + pi_acc[i]
    }
    for i = 0; i < n; i = i + 1 {
      hmm.pi[i] = pi_acc[i] / pi_sum
      let row_a = i * n
      let da = a_den[i]
      for j = 0; j < n; j = j + 1 {
        hmm.trans[row_a + j] = a_num[row_a + j] / da
      }
      let row_b = i * m
      let db = b_den[i]
      for k = 0; k < m; k = k + 1 {
        hmm.emit[row_b + k] = b_num[row_b + k] / db
      }
    }
    hmm.normalize(1.0e-12)
  }

  // Final evaluation after last M-step
  let mut final_ll = 0.0
  for s = 0; s < num_seqs; s = s + 1 {
    final_ll = final_ll + scaled_forward_backward(hmm, seqs[s], seq_len, ws)
  }
  (final_ll, curr_ll, monotonic_ok)
}
