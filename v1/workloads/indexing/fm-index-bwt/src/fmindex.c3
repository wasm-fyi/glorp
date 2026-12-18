module fmindex;
import suffix;

const uint OCC_BLOCK = 32;
const uint MAX_OCC_BLOCKS = (suffix::MAX_TEXT_LEN / OCC_BLOCK) + 2;
const uint SA_SAMPLE_STEP = 8;
const uint MAX_SA_SAMPLES = (suffix::MAX_TEXT_LEN / SA_SAMPLE_STEP) + 2;
const uint BITSET_WORDS = (suffix::MAX_TEXT_LEN + 31) / 32;

struct FMIndex
{
	uint n;
	char[suffix::MAX_TEXT_LEN] bwt;
	uint[suffix::SIGMA + 1] c_table;
	ushort[MAX_OCC_BLOCKS * suffix::SIGMA] occ_blocks;

	// Text-order sampled SA: stores SA[i] whenever (SA[i] & 7) == 0
	uint[BITSET_WORDS] sampled_bits;
	ushort[BITSET_WORDS] sampled_prefix;
	ushort[MAX_SA_SAMPLES] sampled_sa;
	uint num_samples;
}

fn uint popcnt32(uint x) @inline
{
	x = x - ((x >> 1) & 0x55555555);
	x = (x & 0x33333333) + ((x >> 2) & 0x33333333);
	x = (x + (x >> 4)) & 0x0F0F0F0F;
	return (x * 0x01010101) >> 24;
}

fn void build_fm_index(FMIndex* fm, char* text, uint n, uint* sa)
{
	fm.n = n;
	for (uint i = 0; i <= suffix::SIGMA; i++) fm.c_table[i] = 0;
	for (uint i = 0; i < BITSET_WORDS; i++)
	{
		fm.sampled_bits[i] = 0;
		fm.sampled_prefix[i] = 0;
	}

	// Build BWT and symbol frequencies
	uint[suffix::SIGMA] running;
	for (uint c = 0; c < suffix::SIGMA; c++) running[c] = 0;

	uint num_blocks = (n + OCC_BLOCK - 1) / OCC_BLOCK;
	for (uint b = 0; b <= num_blocks; b++)
	{
		for (uint c = 0; c < suffix::SIGMA; c++)
		{
			fm.occ_blocks[b * suffix::SIGMA + c] = 0;
		}
	}

	uint scount = 0;
	for (uint i = 0; i < n; i++)
	{
		if ((i & (OCC_BLOCK - 1)) == 0)
		{
			uint blk = i >> 5;
			for (uint c = 0; c < suffix::SIGMA; c++)
			{
				fm.occ_blocks[blk * suffix::SIGMA + c] = (ushort)running[c];
			}
		}

		uint pos = sa[i];
		char ch = pos == 0 ? text[n - 1] : text[pos - 1];
		fm.bwt[i] = ch;
		running[(uint)ch]++;
		fm.c_table[(uint)ch + 1]++;

		if ((pos & (SA_SAMPLE_STEP - 1)) == 0)
		{
			fm.sampled_bits[i >> 5] |= (uint)(1 << (i & 31));
			fm.sampled_sa[scount] = (ushort)pos;
			scount++;
		}
	}
	fm.num_samples = scount;

	// Final sentinel checkpoint block
	uint last_blk = (n + OCC_BLOCK - 1) >> 5;
	for (uint c = 0; c < suffix::SIGMA; c++)
	{
		fm.occ_blocks[last_blk * suffix::SIGMA + c] = (ushort)running[c];
	}

	// Prefix sums for C-table
	for (uint c = 1; c <= suffix::SIGMA; c++)
	{
		fm.c_table[c] += fm.c_table[c - 1];
	}

	// Prefix popcounts for sampled SA rank queries
	uint words = (n + 31) >> 5;
	uint acc = 0;
	for (uint w = 0; w < words; w++)
	{
		fm.sampled_prefix[w] = (ushort)acc;
		acc += popcnt32(fm.sampled_bits[w]);
	}
}

// Occ(ch, pos): occurrences of symbol ch in bwt[0 .. pos - 1]
fn uint occ(FMIndex* fm, char ch, uint pos) @inline
{
	uint blk = pos >> 5;
	uint start = blk << 5;
	uint count = (uint)fm.occ_blocks[blk * suffix::SIGMA + (uint)ch];
	for (uint i = start; i < pos; i++)
	{
		if (fm.bwt[i] == ch) count++;
	}
	return count;
}

fn uint lf_step(FMIndex* fm, uint pos) @inline
{
	char ch = fm.bwt[pos];
	return fm.c_table[(uint)ch] + occ(fm, ch, pos);
}

fn uint count_pattern(FMIndex* fm, char* pat, uint pat_len, uint* out_lo, uint* out_hi)
{
	uint lo = 0;
	uint hi = fm.n;
	for (uint k = pat_len; k > 0; k--)
	{
		char ch = pat[k - 1];
		uint base = fm.c_table[(uint)ch];
		lo = base + occ(fm, ch, lo);
		hi = base + occ(fm, ch, hi);
		if (lo >= hi)
		{
			*out_lo = 0;
			*out_hi = 0;
			return 0;
		}
	}
	*out_lo = lo;
	*out_hi = hi;
	return hi - lo;
}

fn uint locate_at(FMIndex* fm, uint bwt_idx)
{
	uint pos = bwt_idx;
	uint steps = 0;
	while ((fm.sampled_bits[pos >> 5] & (uint)(1 << (pos & 31))) == 0)
	{
		pos = lf_step(fm, pos);
		steps++;
	}
	uint w = pos >> 5;
	uint bit = pos & 31;
	uint mask = bit == 0 ? 0 : (((uint)1 << bit) - 1);
	uint rank = (uint)fm.sampled_prefix[w] + popcnt32(fm.sampled_bits[w] & mask);
	uint sa_val = (uint)fm.sampled_sa[rank];
	uint res = sa_val + steps;
	if (res >= fm.n) res -= fm.n;
	return res;
}

// Reconstruct original text backwards from BWT[0] via LF-mapping
fn bool invert_bwt_verify(FMIndex* fm, char* expected_text)
{
	// SA[0] = n - 1 (the unique '$' sentinel), so pos = 0 holds text[n - 2] in BWT[0]
	uint pos = 0;
	for (uint step = 0; step < fm.n - 1; step++)
	{
		char ch = fm.bwt[pos];
		uint text_idx = fm.n - 2 - step;
		if (expected_text[text_idx] != ch) return false;
		pos = fm.c_table[(uint)ch] + occ(fm, ch, pos);
	}
	return fm.bwt[pos] == (char)0;
}
