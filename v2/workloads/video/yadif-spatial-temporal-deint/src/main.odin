package main

// Static sliding-window buffers (zero dynamic allocation, 100% idempotent)
g_interlaced: [NUM_FRAMES]YuvFrame
g_ref_top:    [NUM_FRAMES]YuvFrame
g_ref_bot:    [NUM_FRAMES]YuvFrame
g_out_frame:  YuvFrame

@(export)
benchmark :: proc "c" () -> u64 #no_bounds_check {
	// 1. Synthesize 10 interlaced frames (20 half-frame fields) + ground-truth progressive refs
	for i := 0; i < NUM_FRAMES; i += 1 {
		build_interlaced_pair(i, &g_interlaced[i], &g_ref_top[i], &g_ref_bot[i])
	}

	stats := DeintStats{}
	h := u64(14695981039346656037)

	// 2. Run double-rate Field2x YADIF across interior frames [1 .. NUM_FRAMES-2]
	// Producing both Top-field progressive frame and Bottom-field progressive frame per input frame
	for i := 1; i < NUM_FRAMES - 1; i += 1 {
		prev_f := &g_interlaced[i - 1]
		cur_f  := &g_interlaced[i]
		next_f := &g_interlaced[i + 1]

		stats.comb_before += compute_comb_metric(cur_f)

		// Pass A: Top field kept, Bottom lines reconstructed via spatial-temporal YADIF
		yadif_deinterlace_frame(prev_f, cur_f, next_f, &g_out_frame, .Top, .Field2x, &stats)
		stats.comb_after += compute_comb_metric(&g_out_frame)
		stats.sad_vs_ref += compute_sad_vs_ref(&g_out_frame, &g_ref_top[i])
		h = hash_yuv_frame(h, &g_out_frame)

		// Pass B: Bottom field kept, Top lines reconstructed via spatial-temporal YADIF
		yadif_deinterlace_frame(prev_f, cur_f, next_f, &g_out_frame, .Bottom, .Field2x, &stats)
		stats.comb_after += compute_comb_metric(&g_out_frame)
		stats.sad_vs_ref += compute_sad_vs_ref(&g_out_frame, &g_ref_bot[i])
		h = hash_yuv_frame(h, &g_out_frame)
	}

	// 3. Also run FrameNoSpatial mode on middle frame to exercise mode-2 temporal-only path
	yadif_deinterlace_frame(&g_interlaced[3], &g_interlaced[4], &g_interlaced[5], &g_out_frame, .Top, .FrameNoSpatial, &stats)
	h = hash_yuv_frame(h, &g_out_frame)

	// Mix 5-angle histogram, temporal clamp count, comb reduction, and reference SAD
	for a := 0; a < 5; a += 1 {
		h = fnv1a64(h, stats.angle_counts[a])
	}
	h = fnv1a64(h, stats.temporal_clamps)
	h = fnv1a64(h, stats.comb_before)
	h = fnv1a64(h, stats.comb_after)
	h = fnv1a64(h, stats.sad_vs_ref)
	return h
}
