module main;
import fsm;
import corpus;

fn ulong fnv_u64(ulong h, ulong v) @inline
{
	for (int i = 0; i < 8; i++)
	{
		h ^= (v & 0xFF);
		h *= 1099511628211;
		v >>= 8;
	}
	return h;
}

fn ulong fnv_span(ulong h, char* buf, fsm::Span sp) @inline
{
	h = fnv_u64(h, (ulong)sp.len);
	for (uint i = 0; i < sp.len; i++)
	{
		h ^= (ulong)buf[sp.off + i];
		h *= 1099511628211;
	}
	return h;
}

fn ulong hash_msg(ulong h, char* buf, fsm::HttpFsm* f)
{
	h = fnv_u64(h, (ulong)f.state);
	h = fnv_u64(h, (ulong)f.err);
	h = fnv_span(h, buf, f.method);
	h = fnv_span(h, buf, f.target);
	h = fnv_span(h, buf, f.version);
	h = fnv_u64(h, (ulong)f.hdr_total);
	h = fnv_u64(h, (ulong)f.trailer_total);
	h = fnv_u64(h, (ulong)f.chunk_count);
	h = fnv_u64(h, f.body_hash);
	uint stored = f.hdr_total < fsm::HEADER_RING_CAP ? f.hdr_total : fsm::HEADER_RING_CAP;
	for (uint i = 0; i < stored; i++)
	{
		h = fnv_span(h, buf, f.hdr_ring[i].name);
		h = fnv_span(h, buf, f.hdr_ring[i].value);
	}
	return h;
}

fn ulong parse_pipelined_stream(char* buf, uint total_len, uint step, uint* out_msgs)
{
	fsm::HttpFsm f;
	fsm::fsm_reset_message(&f);
	ulong h = 14695981039346656037;
	uint off = 0;
	uint msgs = 0;

	while (off < total_len)
	{
		uint avail = total_len - off;
		uint n = avail < step ? avail : step;
		uint consumed = fsm::fsm_feed(&f, buf, off, n);
		off += consumed;

		if (f.state == fsm::HttpState.MSG_DONE)
		{
			msgs++;
			h = hash_msg(h, buf, &f);
			fsm::fsm_reset_message(&f);
		}
		else if (f.state == fsm::HttpState.MSG_ERROR)
		{
			h = fnv_u64(h, (ulong)f.err);
			break;
		}
		else if (consumed == 0)
		{
			break;
		}
	}
	*out_msgs = msgs;
	return h;
}

fn ulong run_bad_case(char* s, ulong h)
{
	uint len = corpus::cstrlen(s);
	fsm::HttpFsm f;
	fsm::fsm_reset_message(&f);
	fsm::fsm_feed(&f, s, 0, len);
	h = fnv_u64(h, (ulong)f.state);
	h = fnv_u64(h, (ulong)f.err);
	return h;
}

fn ulong benchmark() @export("benchmark")
{
	uint plen = corpus::cstrlen(corpus::PIPELINED_STREAM);
	ulong h = 14695981039346656037;

	for (uint iter = 0; iter < 80; iter++)
	{
		uint m1 = 0;
		uint m2 = 0;
		uint m3 = 0;
		ulong d1 = parse_pipelined_stream(corpus::PIPELINED_STREAM, plen, plen, &m1);
		ulong d2 = parse_pipelined_stream(corpus::PIPELINED_STREAM, plen, 7, &m2);
		ulong d3 = parse_pipelined_stream(corpus::PIPELINED_STREAM, plen, 1, &m3);

		// Streaming chunk size invariance check
		if (m1 != 4 || d1 != d2 || d1 != d3) return 0xDEAD0001;

		h = fnv_u64(h, d1);
		h = fnv_u64(h, (ulong)m1);
		h = run_bad_case(corpus::BAD_OBS_FOLD, h);
		h = run_bad_case(corpus::BAD_CL_TE, h);
		h = run_bad_case(corpus::BAD_CONFLICT_CL, h);
		h = run_bad_case(corpus::BAD_HDR_SPACE, h);
		h = run_bad_case(corpus::BAD_BARE_LF, h);
		h = run_bad_case(corpus::BAD_CHUNK_CRLF, h);
	}

	return h;
}
