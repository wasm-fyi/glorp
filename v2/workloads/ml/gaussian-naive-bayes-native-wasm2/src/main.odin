package main

g_gnb: GaussianNB
g_mnb: MultinomialNB

verify_kat :: proc "contextless" () -> bool {
	// Verify Welford variance on known sequence [2, 4, 4, 4, 5, 5, 7, 9] -> mean=5, var=4
	gnb_reset(&g_gnb, 2, 1)
	vals := [8]f64{2.0, 4.0, 4.0, 4.0, 5.0, 5.0, 7.0, 9.0}
	x: [1]f64
	for i := 0; i < 8; i += 1 {
		x[0] = vals[i]
		gnb_partial_fit(&g_gnb, x[:], 0)
	}
	x[0] = 20.0
	gnb_partial_fit(&g_gnb, x[:], 1)
	gnb_finalize(&g_gnb, 1e-9)

	if fabs_d(g_gnb.mean[0][0] - 5.0) > 1e-10 do return false
	if fabs_d(g_gnb.variance[0][0] - 4.0) > 1e-7 do return false

	probs: [GNB_MAX_CLASSES]f64
	x[0] = 5.2
	pred := gnb_predict_proba(&g_gnb, x[:], probs[:])
	if pred != 0 do return false
	if fabs_d((probs[0] + probs[1]) - 1.0) > 1e-10 do return false
	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_kat() do return 0xDEAD0001

	h: u64 = 14695981039346656037

	// 1. Streaming Gaussian Naive Bayes (4 classes, 8 continuous features)
	gnb_reset(&g_gnb, 4, 8)
	rng: u64 = 0x9B00_6A05_0001_0001
	x: [GNB_MAX_FEATS]f64
	probs: [GNB_MAX_CLASSES]f64

	// True per-class feature centroids & stddevs
	for i: u32 = 0; i < 400; i += 1 {
		cls := i % 4
		for f: u32 = 0; f < 8; f += 1 {
			mu := (f % 4 == cls) ? 2.4 : -0.4
			sd := 0.55 + 0.1 * f64((f + cls) % 3)
			x[f] = mu + sd * next_normal(&rng)
		}
		gnb_partial_fit(&g_gnb, x[:8], cls)
	}
	gnb_finalize(&g_gnb, 1e-6)

	for c: u32 = 0; c < 4; c += 1 {
		h = fnv64_f64_quant(h, g_gnb.log_prior[c], 1e6)
		for f: u32 = 0; f < 8; f += 1 {
			h = fnv64_f64_quant(h, g_gnb.mean[c][f], 1e5)
			h = fnv64_f64_quant(h, g_gnb.variance[c][f], 1e5)
		}
	}

	gnb_correct: u32 = 0
	for i: u32 = 0; i < 120; i += 1 {
		cls := i % 4
		for f: u32 = 0; f < 8; f += 1 {
			mu := (f % 4 == cls) ? 2.4 : -0.4
			sd := 0.55 + 0.1 * f64((f + cls) % 3)
			x[f] = mu + sd * next_normal(&rng)
		}
		pred := gnb_predict_proba(&g_gnb, x[:8], probs[:4])
		if pred == cls do gnb_correct += 1
		if fabs_d((probs[0] + probs[1] + probs[2] + probs[3]) - 1.0) > 1e-9 do return 0xDEAD0002
		h = fnv64(h, u64(pred))
		h = fnv64_f64_quant(h, probs[pred], 1e5)
	}
	if gnb_correct < 108 do return 0xDEAD0003
	h = fnv64(h, u64(gnb_correct))

	// 2. Streaming Multinomial Naive Bayes (3 document topics, 64-token vocabulary)
	mnb_reset(&g_mnb, 3, 64)
	bow: [MNB_VOCAB]u32
	m_probs: [MNB_MAX_CLASSES]f64

	for d: u32 = 0; d < 300; d += 1 {
		cls := d % 3
		for w: u32 = 0; w < 64; w += 1 { bow[w] = 0 }
		// Draw 28 tokens per synthetic document from topic-biased distribution
		for t: u32 = 0; t < 28; t += 1 {
			u := next_uniform(&rng)
			tok: u32
			if u < 0.65 {
				// Topic-specific core vocabulary block
				tok = cls * 18 + u32(splitmix64(&rng) % 18)
			} else {
				// Shared background words
				tok = u32(splitmix64(&rng) % 64)
			}
			bow[tok] += 1
		}
		mnb_partial_fit(&g_mnb, bow[:], cls)
	}
	mnb_finalize(&g_mnb, 1.0)

	for c: u32 = 0; c < 3; c += 1 {
		for w: u32 = 0; w < 64; w += 4 {
			h = fnv64_f64_quant(h, g_mnb.feat_log_prob[c][w], 1e5)
		}
	}

	mnb_correct: u32 = 0
	for d: u32 = 0; d < 90; d += 1 {
		cls := d % 3
		for w: u32 = 0; w < 64; w += 1 { bow[w] = 0 }
		for t: u32 = 0; t < 28; t += 1 {
			u := next_uniform(&rng)
			tok: u32
			if u < 0.65 {
				tok = cls * 18 + u32(splitmix64(&rng) % 18)
			} else {
				tok = u32(splitmix64(&rng) % 64)
			}
			bow[tok] += 1
		}
		pred := mnb_predict_proba(&g_mnb, bow[:], m_probs[:3])
		if pred == cls do mnb_correct += 1
		if fabs_d((m_probs[0] + m_probs[1] + m_probs[2]) - 1.0) > 1e-9 do return 0xDEAD0004
		h = fnv64(h, u64(pred))
		h = fnv64_f64_quant(h, m_probs[pred], 1e5)
	}
	if mnb_correct < 80 do return 0xDEAD0005
	h = fnv64(h, u64(mnb_correct))

	return h
}
