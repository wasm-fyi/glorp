module main;
import for_codec;

int[for_codec::NUM_ROWS] g_src;
int[for_codec::NUM_ROWS] g_dec;
uint[for_codec::NUM_ROWS] g_sel_packed;
uint[for_codec::NUM_ROWS] g_sel_ref;
for_codec::PackedColumn g_col;

fn ulong fnv64_u64(ulong h, ulong v) @inline
{
	return (h ^ v) * 1099511628211;
}

fn uint xorshift32(uint* state) @inline
{
	uint x = *state;
	x ^= x << 13;
	x ^= x >> 17;
	x ^= x << 5;
	*state = x;
	return x;
}

fn void gen_timestamp_column(int* dst, int n)
{
	uint rng = 0x13579BDF;
	int cur = 1700000000;
	for (int i = 0; i < n; i++)
	{
		int frame = i / for_codec::FRAME_SIZE;
		if ((frame & 7) == 3)
		{
			// Constant-delta plateau frame (bit_width == 0 in delta mode)
			cur += 10;
		}
		else if ((frame & 7) == 6)
		{
			// Burst with occasional out-of-order jitter
			uint r = xorshift32(&rng);
			int step = (int)(r & 63) - 12;
			cur += step;
		}
		else
		{
			// Monotonic event stream
			uint r = xorshift32(&rng);
			cur += 1 + (int)(r & 31);
		}
		dst[i] = cur;
	}
}

fn void gen_clustered_metric_column(int* dst, int n)
{
	uint rng = 0xCAFEBABE;
	for (int i = 0; i < n; i++)
	{
		int frame = i / for_codec::FRAME_SIZE;
		if ((frame % 5) == 0)
		{
			// Constant frame (bit_width == 0 in pure FOR)
			dst[i] = 50000 + frame * 1000;
		}
		else
		{
			uint r = xorshift32(&rng);
			int base = (frame / 4) * 20000 - 100000;
			int spread = ((frame & 1) == 0) ? (int)(r & 127) : (int)(r & 4095);
			dst[i] = base + spread;
		}
	}
}

fn uint reference_range_filter(int* src, int n, int lo, int hi, uint* out_rows)
{
	uint m = 0;
	for (int i = 0; i < n; i++)
	{
		int v = src[i];
		if (v >= lo && v <= hi)
		{
			out_rows[m++] = (uint)i;
		}
	}
	return m;
}

fn ulong run_pipeline(char use_delta, int lo1, int hi1, int lo2, int hi2, ulong h0)
{
	ulong h = h0;
	for_codec::encode_column(&g_src[0], for_codec::NUM_ROWS, use_delta, &g_col);
	for_codec::decode_column(&g_col, &g_dec[0]);

	for (int i = 0; i < for_codec::NUM_ROWS; i++)
	{
		if (g_dec[i] != g_src[i])
		{
			return 0xDEAD000000000000 + (ulong)i;
		}
	}

	h = fnv64_u64(h, (ulong)g_col.total_words);
	for (uint f = 0; f < g_col.num_frames; f++)
	{
		h = fnv64_u64(h, (ulong)(uint)g_col.headers[f].base_val);
		h = fnv64_u64(h, (ulong)(uint)g_col.headers[f].min_delta);
		h = fnv64_u64(h, (ulong)g_col.headers[f].bit_width);
	}
	for (uint w = 0; w < g_col.total_words; w++)
	{
		h = fnv64_u64(h, (ulong)g_col.words[w]);
	}

	uint pruned1 = 0;
	uint m1 = for_codec::range_filter_packed(&g_col, lo1, hi1, &g_sel_packed[0], &pruned1);
	uint r1 = reference_range_filter(&g_src[0], for_codec::NUM_ROWS, lo1, hi1, &g_sel_ref[0]);
	if (m1 != r1) return 0xDEAD100000000000 + (ulong)m1;
	for (uint i = 0; i < m1; i++)
	{
		if (g_sel_packed[i] != g_sel_ref[i]) return 0xDEAD200000000000 + (ulong)i;
		h = fnv64_u64(h, (ulong)g_sel_packed[i]);
	}
	h = fnv64_u64(h, (ulong)pruned1);

	uint pruned2 = 0;
	uint m2 = for_codec::range_filter_packed(&g_col, lo2, hi2, &g_sel_packed[0], &pruned2);
	uint r2 = reference_range_filter(&g_src[0], for_codec::NUM_ROWS, lo2, hi2, &g_sel_ref[0]);
	if (m2 != r2) return 0xDEAD300000000000 + (ulong)m2;
	for (uint i = 0; i < m2; i++)
	{
		if (g_sel_packed[i] != g_sel_ref[i]) return 0xDEAD400000000000 + (ulong)i;
		h = fnv64_u64(h, (ulong)g_sel_packed[i]);
	}
	h = fnv64_u64(h, (ulong)pruned2);

	return h;
}

fn ulong benchmark() @export("benchmark")
{
	ulong h = 14695981039346656037;

	gen_timestamp_column(&g_src[0], for_codec::NUM_ROWS);
	h = run_pipeline(1, 1700012000, 1700038000, 1700025000, 1700029500, h);

	gen_clustered_metric_column(&g_src[0], for_codec::NUM_ROWS);
	h = run_pipeline(0, -60000, 25000, 49000, 81000, h);

	return h;
}
