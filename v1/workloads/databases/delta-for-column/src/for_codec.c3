module for_codec;

const int FRAME_SIZE = 128;
const int NUM_ROWS = 4096;
const int NUM_FRAMES = NUM_ROWS / FRAME_SIZE;
const int MAX_PACKED_WORDS = NUM_ROWS + 64;

struct FrameHeader
{
	int base_val;
	int min_delta;
	int frame_min;
	int frame_max;
	uint word_offset;
	char bit_width;
	char is_delta;
}

struct PackedColumn
{
	FrameHeader[NUM_FRAMES] headers;
	uint[MAX_PACKED_WORDS] words;
	uint total_words;
	uint num_frames;
	uint num_rows;
}

fn char bit_width_u32(uint v) @inline
{
	char w = 0;
	while (v != 0)
	{
		w++;
		v >>= 1;
	}
	return w;
}

fn void pack_frame_residuals(uint* residuals, char bw, uint* dst, uint* io_word_pos)
{
	if (bw == 0) return;

	uint wp = *io_word_pos;
	if (bw == 32)
	{
		for (int i = 0; i < FRAME_SIZE; i++)
		{
			dst[wp++] = residuals[i];
		}
		*io_word_pos = wp;
		return;
	}

	ulong acc = 0;
	int bits = 0;
	ulong mask = ((ulong)1 << bw) - 1;
	for (int i = 0; i < FRAME_SIZE; i++)
	{
		acc |= ((ulong)residuals[i] & mask) << bits;
		bits += (int)bw;
		if (bits >= 32)
		{
			dst[wp++] = (uint)(acc & 0xFFFFFFFF);
			acc >>= 32;
			bits -= 32;
		}
	}
	if (bits > 0)
	{
		dst[wp++] = (uint)(acc & 0xFFFFFFFF);
	}
	*io_word_pos = wp;
}

fn void encode_column(int* src, int n, char use_delta, PackedColumn* col)
{
	col.num_rows = (uint)n;
	col.num_frames = (uint)((n + FRAME_SIZE - 1) / FRAME_SIZE);
	col.total_words = 0;

	uint[FRAME_SIZE] residuals;
	int[FRAME_SIZE] deltas;

	for (uint f = 0; f < col.num_frames; f++)
	{
		int start = (int)(f * FRAME_SIZE);
		int count = n - start;
		if (count > FRAME_SIZE) count = FRAME_SIZE;

		int fmin = src[start];
		int fmax = src[start];
		for (int i = 1; i < count; i++)
		{
			int v = src[start + i];
			if (v < fmin) fmin = v;
			if (v > fmax) fmax = v;
		}

		FrameHeader* hdr = &col.headers[f];
		hdr.frame_min = fmin;
		hdr.frame_max = fmax;
		hdr.word_offset = col.total_words;
		hdr.is_delta = use_delta;

		if (use_delta != 0)
		{
			int base = src[start];
			hdr.base_val = base;
			deltas[0] = 0;
			int min_d = 0;
			int max_d = 0;
			int prev = base;
			for (int i = 1; i < count; i++)
			{
				int cur = src[start + i];
				int d = cur - prev;
				deltas[i] = d;
				if (d < min_d) min_d = d;
				if (d > max_d) max_d = d;
				prev = cur;
			}
			for (int i = count; i < FRAME_SIZE; i++)
			{
				deltas[i] = min_d;
			}

			hdr.min_delta = min_d;
			uint max_res = (uint)((long)max_d - (long)min_d);
			char bw = bit_width_u32(max_res);
			hdr.bit_width = bw;

			for (int i = 0; i < FRAME_SIZE; i++)
			{
				residuals[i] = (uint)((long)deltas[i] - (long)min_d);
			}
			pack_frame_residuals(&residuals[0], bw, &col.words[0], &col.total_words);
		}
		else
		{
			hdr.base_val = fmin;
			hdr.min_delta = 0;
			uint max_res = (uint)((long)fmax - (long)fmin);
			char bw = bit_width_u32(max_res);
			hdr.bit_width = bw;

			for (int i = 0; i < count; i++)
			{
				residuals[i] = (uint)((long)src[start + i] - (long)fmin);
			}
			for (int i = count; i < FRAME_SIZE; i++)
			{
				residuals[i] = 0;
			}
			pack_frame_residuals(&residuals[0], bw, &col.words[0], &col.total_words);
		}
	}
}

fn void decode_column(PackedColumn* col, int* dst)
{
	int n = (int)col.num_rows;
	for (uint f = 0; f < col.num_frames; f++)
	{
		FrameHeader* hdr = &col.headers[f];
		int start = (int)(f * FRAME_SIZE);
		int count = n - start;
		if (count > FRAME_SIZE) count = FRAME_SIZE;

		char bw = hdr.bit_width;
		if (bw == 0)
		{
			if (hdr.is_delta != 0)
			{
				int val = hdr.base_val;
				dst[start] = val;
				for (int i = 1; i < count; i++)
				{
					val += hdr.min_delta;
					dst[start + i] = val;
				}
			}
			else
			{
				for (int i = 0; i < count; i++)
				{
					dst[start + i] = hdr.base_val;
				}
			}
			continue;
		}

		uint wp = hdr.word_offset;
		if (bw == 32)
		{
			if (hdr.is_delta != 0)
			{
				int prev = hdr.base_val;
				for (int i = 0; i < count; i++)
				{
					uint res = col.words[wp++];
					if (i == 0)
					{
						dst[start] = hdr.base_val;
					}
					else
					{
						prev += (int)((long)hdr.min_delta + (long)res);
						dst[start + i] = prev;
					}
				}
			}
			else
			{
				for (int i = 0; i < count; i++)
				{
					uint res = col.words[wp++];
					dst[start + i] = (int)((long)hdr.base_val + (long)res);
				}
			}
			continue;
		}

		ulong acc = 0;
		int bits = 0;
		ulong mask = ((ulong)1 << bw) - 1;
		int prev = hdr.base_val;

		for (int i = 0; i < count; i++)
		{
			while (bits < (int)bw)
			{
				acc |= (ulong)col.words[wp++] << bits;
				bits += 32;
			}
			uint res = (uint)(acc & mask);
			acc >>= bw;
			bits -= (int)bw;

			if (hdr.is_delta != 0)
			{
				if (i == 0)
				{
					dst[start] = hdr.base_val;
				}
				else
				{
					prev += (int)((long)hdr.min_delta + (long)res);
					dst[start + i] = prev;
				}
			}
			else
			{
				dst[start + i] = (int)((long)hdr.base_val + (long)res);
			}
		}
	}
}

fn uint range_filter_packed(PackedColumn* col, int lo, int hi, uint* out_rows, uint* out_pruned_frames)
{
	int n = (int)col.num_rows;
	uint matches = 0;
	uint pruned = 0;

	for (uint f = 0; f < col.num_frames; f++)
	{
		FrameHeader* hdr = &col.headers[f];
		int start = (int)(f * FRAME_SIZE);
		int count = n - start;
		if (count > FRAME_SIZE) count = FRAME_SIZE;

		// Zone-map skip
		if (hdr.frame_max < lo || hdr.frame_min > hi)
		{
			pruned++;
			continue;
		}

		// Zone-map full accept
		if (hdr.frame_min >= lo && hdr.frame_max <= hi)
		{
			for (int i = 0; i < count; i++)
			{
				out_rows[matches++] = (uint)(start + i);
			}
			continue;
		}

		char bw = hdr.bit_width;
		if (bw == 0)
		{
			int val = hdr.base_val;
			for (int i = 0; i < count; i++)
			{
				if (i > 0 && hdr.is_delta != 0) val += hdr.min_delta;
				if (val >= lo && val <= hi)
				{
					out_rows[matches++] = (uint)(start + i);
				}
			}
			continue;
		}

		uint wp = hdr.word_offset;
		if (bw == 32)
		{
			int prev = hdr.base_val;
			for (int i = 0; i < count; i++)
			{
				uint res = col.words[wp++];
				int val;
				if (hdr.is_delta != 0)
				{
					val = (i == 0) ? hdr.base_val : (prev + (int)((long)hdr.min_delta + (long)res));
					prev = val;
				}
				else
				{
					val = (int)((long)hdr.base_val + (long)res);
				}
				if (val >= lo && val <= hi)
				{
					out_rows[matches++] = (uint)(start + i);
				}
			}
			continue;
		}

		ulong acc = 0;
		int bits = 0;
		ulong mask = ((ulong)1 << bw) - 1;
		int prev = hdr.base_val;

		for (int i = 0; i < count; i++)
		{
			while (bits < (int)bw)
			{
				acc |= (ulong)col.words[wp++] << bits;
				bits += 32;
			}
			uint res = (uint)(acc & mask);
			acc >>= bw;
			bits -= (int)bw;

			int val;
			if (hdr.is_delta != 0)
			{
				val = (i == 0) ? hdr.base_val : (prev + (int)((long)hdr.min_delta + (long)res));
				prev = val;
			}
			else
			{
				val = (int)((long)hdr.base_val + (long)res);
			}
			if (val >= lo && val <= hi)
			{
				out_rows[matches++] = (uint)(start + i);
			}
		}
	}

	*out_pruned_frames = pruned;
	return matches;
}
