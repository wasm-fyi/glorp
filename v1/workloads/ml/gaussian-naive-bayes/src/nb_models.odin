package main

GNB_MAX_CLASSES :: 4
GNB_MAX_FEATS :: 12

MNB_MAX_CLASSES :: 3
MNB_VOCAB :: 64

GaussianNB :: struct {
	n_classes: u32,
	n_feats:   u32,
	total_n:   u32,
	counts:    [GNB_MAX_CLASSES]u32,
	mean:      [GNB_MAX_CLASSES][GNB_MAX_FEATS]f64,
	m2:        [GNB_MAX_CLASSES][GNB_MAX_FEATS]f64,
	variance:  [GNB_MAX_CLASSES][GNB_MAX_FEATS]f64,
	log_prior: [GNB_MAX_CLASSES]f64,
	const_ll:  [GNB_MAX_CLASSES]f64,
}

gnb_reset :: proc "contextless" (m: ^GaussianNB, n_classes, n_feats: u32) {
	m.n_classes = n_classes
	m.n_feats = n_feats
	m.total_n = 0
	for c: u32 = 0; c < GNB_MAX_CLASSES; c += 1 {
		m.counts[c] = 0
		m.log_prior[c] = 0.0
		m.const_ll[c] = 0.0
		for f: u32 = 0; f < GNB_MAX_FEATS; f += 1 {
			m.mean[c][f] = 0.0
			m.m2[c][f] = 0.0
			m.variance[c][f] = 1.0
		}
	}
}

/// Single-pass streaming Welford sufficient statistics update.
gnb_partial_fit :: proc "contextless" (m: ^GaussianNB, x: []f64, cls: u32) {
	m.counts[cls] += 1
	m.total_n += 1
	n_f := f64(m.counts[cls])
	for f: u32 = 0; f < m.n_feats; f += 1 {
		val := x[f]
		delta := val - m.mean[cls][f]
		new_mean := m.mean[cls][f] + delta / n_f
		delta2 := val - new_mean
		m.mean[cls][f] = new_mean
		m.m2[cls][f] += delta * delta2
	}
}

gnb_finalize :: proc "contextless" (m: ^GaussianNB, var_smoothing: f64) {
	// Find max feature variance across global sufficient stats (like scikit-learn var_smoothing)
	max_var := 1e-12
	for c: u32 = 0; c < m.n_classes; c += 1 {
		if m.counts[c] == 0 do continue
		inv_n := 1.0 / f64(m.counts[c])
		for f: u32 = 0; f < m.n_feats; f += 1 {
			v := m.m2[c][f] * inv_n
			if v > max_var do max_var = v
		}
	}
	eps := var_smoothing * max_var
	tot := f64(m.total_n)

	for c: u32 = 0; c < m.n_classes; c += 1 {
		if m.counts[c] == 0 {
			m.log_prior[c] = -1e9
			continue
		}
		m.log_prior[c] = ln_d(f64(m.counts[c]) / tot)
		inv_n := 1.0 / f64(m.counts[c])
		sum_log_var := 0.0
		for f: u32 = 0; f < m.n_feats; f += 1 {
			v := m.m2[c][f] * inv_n + eps
			m.variance[c][f] = v
			sum_log_var += ln_d(TWO_PI * v)
		}
		m.const_ll[c] = m.log_prior[c] - 0.5 * sum_log_var
	}
}

gnb_predict_proba :: proc "contextless" (m: ^GaussianNB, x: []f64, probs: []f64) -> u32 {
	jll: [GNB_MAX_CLASSES]f64
	best_c: u32 = 0
	max_ll: f64 = -1.0e300

	for c: u32 = 0; c < m.n_classes; c += 1 {
		s := m.const_ll[c]
		for f: u32 = 0; f < m.n_feats; f += 1 {
			d := x[f] - m.mean[c][f]
			s -= 0.5 * (d * d) / m.variance[c][f]
		}
		jll[c] = s
		if s > max_ll {
			max_ll = s
			best_c = c
		}
	}

	sum_exp := 0.0
	for c: u32 = 0; c < m.n_classes; c += 1 {
		probs[c] = exp_d(jll[c] - max_ll)
		sum_exp += probs[c]
	}
	inv_sum := 1.0 / sum_exp
	for c: u32 = 0; c < m.n_classes; c += 1 {
		probs[c] *= inv_sum
	}
	return best_c
}

MultinomialNB :: struct {
	n_classes:       u32,
	vocab_size:      u32,
	total_docs:      u32,
	doc_counts:      [MNB_MAX_CLASSES]u32,
	token_counts:    [MNB_MAX_CLASSES][MNB_VOCAB]u32,
	class_tok_sum:   [MNB_MAX_CLASSES]u32,
	log_prior:       [MNB_MAX_CLASSES]f64,
	feat_log_prob:   [MNB_MAX_CLASSES][MNB_VOCAB]f64,
}

mnb_reset :: proc "contextless" (m: ^MultinomialNB, n_classes, vocab_size: u32) {
	m.n_classes = n_classes
	m.vocab_size = vocab_size
	m.total_docs = 0
	for c: u32 = 0; c < MNB_MAX_CLASSES; c += 1 {
		m.doc_counts[c] = 0
		m.class_tok_sum[c] = 0
		m.log_prior[c] = 0.0
		for w: u32 = 0; w < MNB_VOCAB; w += 1 {
			m.token_counts[c][w] = 0
			m.feat_log_prob[c][w] = 0.0
		}
	}
}

mnb_partial_fit :: proc "contextless" (m: ^MultinomialNB, bow: []u32, cls: u32) {
	m.doc_counts[cls] += 1
	m.total_docs += 1
	for w: u32 = 0; w < m.vocab_size; w += 1 {
		cnt := bow[w]
		if cnt > 0 {
			m.token_counts[cls][w] += cnt
			m.class_tok_sum[cls] += cnt
		}
	}
}

mnb_finalize :: proc "contextless" (m: ^MultinomialNB, alpha: f64) {
	tot := f64(m.total_docs)
	alpha_v := alpha * f64(m.vocab_size)
	for c: u32 = 0; c < m.n_classes; c += 1 {
		m.log_prior[c] = ln_d(f64(m.doc_counts[c]) / tot)
		denom := f64(m.class_tok_sum[c]) + alpha_v
		for w: u32 = 0; w < m.vocab_size; w += 1 {
			m.feat_log_prob[c][w] = ln_d((f64(m.token_counts[c][w]) + alpha) / denom)
		}
	}
}

mnb_predict_proba :: proc "contextless" (m: ^MultinomialNB, bow: []u32, probs: []f64) -> u32 {
	jll: [MNB_MAX_CLASSES]f64
	best_c: u32 = 0
	max_ll: f64 = -1.0e300

	for c: u32 = 0; c < m.n_classes; c += 1 {
		s := m.log_prior[c]
		for w: u32 = 0; w < m.vocab_size; w += 1 {
			cnt := bow[w]
			if cnt > 0 {
				s += f64(cnt) * m.feat_log_prob[c][w]
			}
		}
		jll[c] = s
		if s > max_ll {
			max_ll = s
			best_c = c
		}
	}

	sum_exp := 0.0
	for c: u32 = 0; c < m.n_classes; c += 1 {
		probs[c] = exp_d(jll[c] - max_ll)
		sum_exp += probs[c]
	}
	inv_sum := 1.0 / sum_exp
	for c: u32 = 0; c < m.n_classes; c += 1 {
		probs[c] *= inv_sum
	}
	return best_c
}
