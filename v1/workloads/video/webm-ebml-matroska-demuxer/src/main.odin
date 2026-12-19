package main

g_stream_buf: [16384]u8
g_demux: Demuxer

verify_ebml_kat :: proc "contextless" () -> bool {
	// 1. VINT ID decoding (1..4 bytes)
	b1 := [1]u8{0xA3}
	id1, n1, st1 := decode_vint_id(b1[:])
	if st1 != 1 || n1 != 1 || id1 != 0xA3 do return false

	b4 := [4]u8{0x1A, 0x45, 0xDF, 0xA3}
	id4, n4, st4 := decode_vint_id(b4[:])
	if st4 != 1 || n4 != 4 || id4 != 0x1A45DFA3 do return false

	// 2. VINT unknown-size sentinel (8 bytes: 0x01FFFFFFFFFFFFFF)
	bu := [8]u8{0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF}
	_, nu, unk, stu := decode_vint_size(bu[:])
	if stu != 1 || nu != 8 || !unk do return false

	// 3. Signed VINT delta (-500 -> biased 8191 - 500 = 7691 -> 0x4000 | 7691)
	bs := [2]u8{0x5E, 0x0B}
	sv, ns, sts := decode_vint_signed(bs[:])
	if sts != 1 || ns != 2 || sv != -500 do return false

	return true
}

run_demux_chunked :: proc "contextless" (data: []u8, chunk_size: int) -> (DemuxStats, bool) {
	demux_init(&g_demux)
	off := 0
	for off < len(data) {
		end := off + chunk_size
		if end > len(data) do end = len(data)
		if !demux_feed(&g_demux, data[off:end]) {
			return g_demux.stats, false
		}
		off = end
	}
	demux_finish(&g_demux)
	return g_demux.stats, true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_ebml_kat() do return 0xDEAD0001

	h: u64 = 14695981039346656037

	// Stream A: WebM with unknown-size Segment and Cluster
	len_webm := build_container_stream(&g_stream_buf, "webm", true)
	st_webm_full, ok1 := run_demux_chunked(g_stream_buf[:len_webm], len_webm)
	if !ok1 || g_demux.track_count != 2 do return 0xDEAD0002
	if st_webm_full.xiph_laced_blks != 4 || st_webm_full.fixed_laced_blks != 4 || st_webm_full.ebml_laced_blks != 4 {
		return 0xDEAD0003
	}
	// Each of 4 clusters: 1 + 3 (xiph) + 4 (fixed) + 3 (ebml) + 1 (BlockGroup) = 12 frames -> 48 packets
	if st_webm_full.packets != 48 || st_webm_full.keyframes != 4 do return 0xDEAD0004

	// Incremental chunking invariance test (13-byte and 37-byte chunks splitting headers/VINTs/lacing)
	for cs in ([2]int{13, 37}) {
		st_inc, ok_inc := run_demux_chunked(g_stream_buf[:len_webm], cs)
		if !ok_inc || st_inc.checksum != st_webm_full.checksum || st_inc.packets != st_webm_full.packets {
			return 0xDEAD0005
		}
	}
	h = fnv1a_u64(h, st_webm_full.checksum)
	h = fnv1a_u64(h, st_webm_full.total_payload)

	// Stream B: Matroska with explicit Segment size and 19-byte incremental feed
	len_mkv := build_container_stream(&g_stream_buf, "matroska", false)
	st_mkv, ok2 := run_demux_chunked(g_stream_buf[:len_mkv], 19)
	if !ok2 || g_demux.track_count != 2 || st_mkv.packets != 48 do return 0xDEAD0006

	h = fnv1a_u64(h, st_mkv.checksum)
	h = fnv1a_u64(h, u64(st_mkv.cue_points))
	h = fnv1a_u64(h, u64(st_mkv.block_groups))

	return h
}
