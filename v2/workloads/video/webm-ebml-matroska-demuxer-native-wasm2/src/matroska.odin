package main

MAX_CONTAINER_DEPTH :: 8
MAX_TRACKS          :: 8
MAX_LACE_FRAMES     :: 32
DEMUX_BUF_CAP       :: 8192

ContainerFrame :: struct {
	id:      u64,
	end_pos: u64,
	unknown: bool,
}

TrackInfo :: struct {
	number:        u64,
	uid:           u64,
	track_type:    u8, // 1=video, 2=audio
	codec_id:      [32]u8,
	codec_len:     u8,
	codec_priv_h:  u64,
	width:         u32,
	height:        u32,
	sample_rate_q: u32,
	channels:      u8,
}

DemuxStats :: struct {
	packets:         u32,
	keyframes:       u32,
	xiph_laced_blks: u32,
	fixed_laced_blks:u32,
	ebml_laced_blks: u32,
	block_groups:    u32,
	cue_points:      u32,
	seek_entries:    u32,
	total_payload:   u64,
	checksum:        u64,
}

Demuxer :: struct {
	buf:               [DEMUX_BUF_CAP]u8,
	buf_len:           int,
	abs_pos:           u64,

	stack:             [MAX_CONTAINER_DEPTH]ContainerFrame,
	depth:             int,

	doc_type:          [16]u8,
	doc_type_len:      u8,
	timecode_scale:    u64,
	duration_q8:       u64,
	cluster_timecode:  u64,
	pending_block_dur: u64,
	has_pending_dur:   bool,
	has_pending_blk:   bool,
	pending_blk_buf:   [1024]u8,
	pending_blk_len:   int,

	tracks:            [MAX_TRACKS]TrackInfo,
	track_count:       int,
	cur_track:         TrackInfo,
	in_track:          bool,

	stats:             DemuxStats,
	error_code:        int,
}

fnv1a_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 1099511628211
	}
	return acc
}

fnv1a_bytes :: proc "contextless" (h: u64, data: []u8) -> u64 {
	acc := h
	for i := 0; i < len(data); i += 1 {
		acc ~= u64(data[i])
		acc *= 1099511628211
	}
	return acc
}

demux_init :: proc "contextless" (d: ^Demuxer) {
	d.buf_len = 0
	d.abs_pos = 0
	d.depth = 0
	d.doc_type_len = 0
	d.timecode_scale = 1000000
	d.duration_q8 = 0
	d.cluster_timecode = 0
	d.pending_block_dur = 0
	d.has_pending_dur = false
	d.has_pending_blk = false
	d.pending_blk_len = 0
	d.track_count = 0
	d.in_track = false
	d.stats = DemuxStats{
		checksum = 14695981039346656037,
	}
	d.error_code = 0
}

is_master_element :: proc "contextless" (id: u64) -> bool {
	switch id {
	case ID_EBML, ID_SEGMENT, ID_SEEK_HEAD, ID_SEEK, ID_INFO,
	     ID_TRACKS, ID_TRACK_ENTRY, ID_VIDEO, ID_AUDIO,
	     ID_CLUSTER, ID_BLOCK_GROUP, ID_CUES, ID_CUE_POINT, ID_CUE_TRACK_POS:
		return true
	}
	return false
}

is_top_level_or_segment_child :: proc "contextless" (id: u64) -> bool {
	switch id {
	case ID_EBML, ID_SEGMENT, ID_SEEK_HEAD, ID_INFO, ID_TRACKS, ID_CLUSTER, ID_CUES:
		return true
	}
	return false
}

is_cluster_child :: proc "contextless" (id: u64) -> bool {
	switch id {
	case ID_CLUSTER_TIMECODE, ID_SIMPLE_BLOCK, ID_BLOCK_GROUP:
		return true
	}
	return false
}

emit_packet :: proc "contextless" (d: ^Demuxer, track_num: u64, pts_ns: u64, flags: u8, dur_ns: u64, payload: []u8) {
	d.stats.packets += 1
	if (flags & 0x80) != 0 {
		d.stats.keyframes += 1
	}
	d.stats.total_payload += u64(len(payload))
	h := d.stats.checksum
	h = fnv1a_u64(h, track_num)
	h = fnv1a_u64(h, pts_ns)
	h = fnv1a_u64(h, u64(flags))
	h = fnv1a_u64(h, dur_ns)
	h = fnv1a_u64(h, u64(len(payload)))
	h = fnv1a_bytes(h, payload)
	d.stats.checksum = h
}

parse_block_and_unlace :: proc "contextless" (d: ^Demuxer, raw: []u8, is_simple: bool, block_dur_ticks: u64) -> bool {
	if len(raw) < 4 do return false
	track_num, tn_len, _, st := decode_vint_size(raw)
	if st != 1 do return false
	pos := tn_len
	if pos + 3 > len(raw) do return false

	rel_tc := i64(read_be_i16(raw[pos : pos + 2]))
	flags := raw[pos + 2]
	pos += 3

	pts_ticks := i64(d.cluster_timecode) + rel_tc
	if pts_ticks < 0 do pts_ticks = 0
	pts_ns := u64(pts_ticks) * d.timecode_scale
	dur_ns := block_dur_ticks * d.timecode_scale

	lacing := (flags >> 1) & 0x03
	if !is_simple {
		flags &= 0x7F // Block inside BlockGroup does not carry keyframe bit in header
	}

	if lacing == 0 {
		emit_packet(d, track_num, pts_ns, flags, dur_ns, raw[pos:])
		return true
	}

	if pos >= len(raw) do return false
	num_frames := int(raw[pos]) + 1
	pos += 1
	if num_frames <= 0 || num_frames > MAX_LACE_FRAMES do return false

	sizes: [MAX_LACE_FRAMES]int
	if lacing == 1 {
		// Xiph lacing
		d.stats.xiph_laced_blks += 1
		used := 0
		for i := 0; i < num_frames - 1; i += 1 {
			sz := 0
			for {
				if pos >= len(raw) do return false
				b := int(raw[pos])
				pos += 1
				sz += b
				if b < 255 do break
			}
			sizes[i] = sz
			used += sz
		}
		rem := len(raw) - pos - used
		if rem < 0 do return false
		sizes[num_frames - 1] = rem
	} else if lacing == 2 {
		// Fixed-size lacing
		d.stats.fixed_laced_blks += 1
		rem := len(raw) - pos
		if rem % num_frames != 0 do return false
		each := rem / num_frames
		for i := 0; i < num_frames; i += 1 {
			sizes[i] = each
		}
	} else {
		// EBML lacing (first unsigned VINT, middle signed VINT deltas)
		d.stats.ebml_laced_blks += 1
		first_u, fn, _, fst := decode_vint_size(raw[pos:])
		if fst != 1 do return false
		pos += fn
		cur_sz := i64(first_u)
		if cur_sz < 0 do return false
		sizes[0] = int(cur_sz)
		used := sizes[0]
		for i := 1; i < num_frames - 1; i += 1 {
			delta, dn, dst := decode_vint_signed(raw[pos:])
			if dst != 1 do return false
			pos += dn
			cur_sz += delta
			if cur_sz < 0 do return false
			sizes[i] = int(cur_sz)
			used += sizes[i]
		}
		rem := len(raw) - pos - used
		if rem < 0 do return false
		sizes[num_frames - 1] = rem
	}

	off := pos
	per_frame_dur := num_frames > 0 ? (dur_ns / u64(num_frames)) : 0
	for i := 0; i < num_frames; i += 1 {
		sz := sizes[i]
		if off + sz > len(raw) do return false
		frame_flags := i == 0 ? flags : (flags & 0x7F)
		emit_packet(d, track_num, pts_ns + u64(i) * per_frame_dur, frame_flags, per_frame_dur, raw[off : off + sz])
		off += sz
	}
	return true
}

flush_track_entry :: proc "contextless" (d: ^Demuxer) {
	if !d.in_track do return
	if d.track_count < MAX_TRACKS {
		d.tracks[d.track_count] = d.cur_track
		d.track_count += 1
	}
	h := d.stats.checksum
	h = fnv1a_u64(h, d.cur_track.number)
	h = fnv1a_u64(h, u64(d.cur_track.track_type))
	h = fnv1a_u64(h, u64(d.cur_track.width))
	h = fnv1a_u64(h, u64(d.cur_track.height))
	h = fnv1a_u64(h, u64(d.cur_track.sample_rate_q))
	h = fnv1a_u64(h, d.cur_track.codec_priv_h)
	h = fnv1a_bytes(h, d.cur_track.codec_id[:int(d.cur_track.codec_len)])
	d.stats.checksum = h
	d.in_track = false
}

flush_block_group :: proc "contextless" (d: ^Demuxer) {
	if d.has_pending_blk {
		dur := d.has_pending_dur ? d.pending_block_dur : 0
		if !parse_block_and_unlace(d, d.pending_blk_buf[:d.pending_blk_len], false, dur) {
			d.error_code = -3
		}
		d.stats.block_groups += 1
	}
	d.has_pending_blk = false
	d.has_pending_dur = false
	d.pending_block_dur = 0
	d.pending_blk_len = 0
}

on_master_exit :: proc "contextless" (d: ^Demuxer, id: u64) {
	if id == ID_TRACK_ENTRY {
		flush_track_entry(d)
	} else if id == ID_BLOCK_GROUP {
		flush_block_group(d)
	}
}

close_finished_containers :: proc "contextless" (d: ^Demuxer) {
	for d.depth > 0 {
		top := d.stack[d.depth - 1]
		if !top.unknown && d.abs_pos >= top.end_pos {
			d.depth -= 1
			on_master_exit(d, top.id)
		} else {
			break
		}
	}
}

// Handles unknown-size Cluster / Segment termination when a sibling element ID arrives.
close_unknown_on_next_id :: proc "contextless" (d: ^Demuxer, next_id: u64) {
	if d.depth > 0 {
		top := d.stack[d.depth - 1]
		if top.unknown && top.id == ID_CLUSTER && !is_cluster_child(next_id) {
			d.depth -= 1
			on_master_exit(d, top.id)
		}
	}
	if d.depth > 0 {
		top := d.stack[d.depth - 1]
		if top.unknown && top.id == ID_SEGMENT && (next_id == ID_EBML || next_id == ID_SEGMENT) {
			d.depth -= 1
			on_master_exit(d, top.id)
		}
	}
}

handle_leaf :: proc "contextless" (d: ^Demuxer, id: u64, payload: []u8) {
	switch id {
	case ID_DOC_TYPE:
		n := len(payload) < 16 ? len(payload) : 16
		d.doc_type_len = u8(n)
		for i := 0; i < n; i += 1 do d.doc_type[i] = payload[i]
		d.stats.checksum = fnv1a_bytes(d.stats.checksum, payload[:n])
	case ID_TIMECODE_SCALE:
		d.timecode_scale = read_be_uint(payload)
	case ID_DURATION:
		dur := read_be_f64(payload)
		d.duration_q8 = u64(dur * 256.0 + 0.5)
		d.stats.checksum = fnv1a_u64(d.stats.checksum, d.duration_q8)
	case ID_SEEK_ID, ID_SEEK_POSITION:
		d.stats.seek_entries += 1
		d.stats.checksum = fnv1a_u64(d.stats.checksum, read_be_uint(payload))
	case ID_TRACK_NUMBER:
		d.cur_track.number = read_be_uint(payload)
	case ID_TRACK_UID:
		d.cur_track.uid = read_be_uint(payload)
	case ID_TRACK_TYPE:
		d.cur_track.track_type = u8(read_be_uint(payload))
	case ID_CODEC_ID:
		n := len(payload) < 32 ? len(payload) : 32
		d.cur_track.codec_len = u8(n)
		for i := 0; i < n; i += 1 do d.cur_track.codec_id[i] = payload[i]
	case ID_CODEC_PRIVATE:
		d.cur_track.codec_priv_h = fnv1a_bytes(14695981039346656037, payload)
	case ID_PIXEL_WIDTH:
		d.cur_track.width = u32(read_be_uint(payload))
	case ID_PIXEL_HEIGHT:
		d.cur_track.height = u32(read_be_uint(payload))
	case ID_SAMPLING_FREQ:
		sr := read_be_f64(payload)
		d.cur_track.sample_rate_q = u32(sr + 0.5)
	case ID_CHANNELS:
		d.cur_track.channels = u8(read_be_uint(payload))
	case ID_CLUSTER_TIMECODE:
		d.cluster_timecode = read_be_uint(payload)
	case ID_SIMPLE_BLOCK:
		if !parse_block_and_unlace(d, payload, true, 0) {
			d.error_code = -2
		}
	case ID_BLOCK_DURATION:
		d.pending_block_dur = read_be_uint(payload)
		d.has_pending_dur = true
	case ID_BLOCK:
		n := len(payload) < len(d.pending_blk_buf) ? len(payload) : len(d.pending_blk_buf)
		for i := 0; i < n; i += 1 do d.pending_blk_buf[i] = payload[i]
		d.pending_blk_len = n
		d.has_pending_blk = true
	case ID_CUE_TIME, ID_CUE_TRACK, ID_CUE_CLUSTER_POS:
		if id == ID_CUE_TIME do d.stats.cue_points += 1
		d.stats.checksum = fnv1a_u64(d.stats.checksum, read_be_uint(payload))
	}
}

consume_bytes :: proc "contextless" (d: ^Demuxer, n: int) {
	rem := d.buf_len - n
	for i := 0; i < rem; i += 1 {
		d.buf[i] = d.buf[n + i]
	}
	d.buf_len = rem
	d.abs_pos += u64(n)
}

demux_feed :: proc "contextless" (d: ^Demuxer, chunk: []u8) -> bool {
	in_off := 0
	for in_off < len(chunk) || d.buf_len > 0 {
		// Top up staging buffer from incoming chunk
		space := DEMUX_BUF_CAP - d.buf_len
		avail := len(chunk) - in_off
		take := avail < space ? avail : space
		for i := 0; i < take; i += 1 {
			d.buf[d.buf_len + i] = chunk[in_off + i]
		}
		d.buf_len += take
		in_off += take

		progressed := false
		for d.buf_len > 0 {
			close_finished_containers(d)

			id, id_len, id_st := decode_vint_id(d.buf[:d.buf_len])
			if id_st == 0 do break
			if id_st < 0 {
				d.error_code = -10
				return false
			}

			size, sz_len, unknown, sz_st := decode_vint_size(d.buf[id_len:d.buf_len])
			if sz_st == 0 do break
			if sz_st < 0 {
				d.error_code = -11
				return false
			}

			hdr_len := id_len + sz_len
			if is_master_element(id) {
				close_unknown_on_next_id(d, id)
				consume_bytes(d, hdr_len)
				if d.depth < MAX_CONTAINER_DEPTH {
					end_pos := unknown ? u64(0xFFFFFFFFFFFFFFFF) : (d.abs_pos + size)
					d.stack[d.depth] = ContainerFrame{
						id = id,
						end_pos = end_pos,
						unknown = unknown,
					}
					d.depth += 1
				}
				if id == ID_TRACK_ENTRY {
					d.cur_track = TrackInfo{}
					d.in_track = true
				} else if id == ID_BLOCK_GROUP {
					d.has_pending_blk = false
					d.has_pending_dur = false
					d.pending_block_dur = 0
					d.pending_blk_len = 0
				}
				progressed = true
			} else {
				if unknown {
					d.error_code = -12
					return false
				}
				total_elem := hdr_len + int(size)
				if d.buf_len < total_elem {
					// Need more bytes for leaf payload
					break
				}
				close_unknown_on_next_id(d, id)
				payload := d.buf[hdr_len:total_elem]
				handle_leaf(d, id, payload)
				consume_bytes(d, total_elem)
				progressed = true
			}
		}

		if !progressed && in_off >= len(chunk) do break
	}
	return d.error_code == 0
}

demux_finish :: proc "contextless" (d: ^Demuxer) {
	for d.depth > 0 {
		d.depth -= 1
		on_master_exit(d, d.stack[d.depth].id)
	}
}
