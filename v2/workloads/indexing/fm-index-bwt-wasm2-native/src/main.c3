module main;
import suffix;
import fmindex;

char[suffix::MAX_TEXT_LEN] g_text;
uint[suffix::MAX_TEXT_LEN] g_sa;
suffix::SuffixWorkspace g_ws;
fmindex::FMIndex g_fm;

fn uint xorshift32(uint* s) @inline
{
	uint x = *s;
	x ^= x << 13;
	x ^= x >> 17;
	x ^= x << 5;
	*s = x;
	return x;
}

fn ulong fnv64(ulong h, ulong v) @inline
{
	return (h ^ v) * 1099511628211;
}

fn void synth_corpus(uint n)
{
	uint rng = 0xF017_8192;
	char[12] motif_a = { 1, 2, 3, 4, 1, 2, 3, 4, 5, 1, 4, 2 };
	char[10] motif_b = { 4, 3, 2, 1, 6, 7, 4, 3, 2, 1 };

	uint i = 0;
	while (i + 1 < n)
	{
		uint r = xorshift32(&rng);
		uint roll = r & 31;
		if (roll < 7 && i + 12 < n)
		{
			for (uint k = 0; k < 12; k++) g_text[i + k] = motif_a[k];
			i += 12;
		}
		else if (roll < 13 && i + 10 < n)
		{
			for (uint k = 0; k < 10; k++) g_text[i + k] = motif_b[k];
			i += 10;
		}
		else
		{
			// Symbols 1..7 (0 reserved exclusively for terminal '$' sentinel)
			g_text[i] = (char)(1 + ((r >> 5) % 7));
			i++;
		}
	}
	g_text[n - 1] = (char)0;
}

fn ulong benchmark() @export("benchmark")
{
	uint n = suffix::MAX_TEXT_LEN;
	synth_corpus(n);

	suffix::build_suffix_array(&g_text[0], n, &g_sa[0], &g_ws);
	fmindex::build_fm_index(&g_fm, &g_text[0], n, &g_sa[0]);

	// Verify exact lossless BWT inversion
	if (!fmindex::invert_bwt_verify(&g_fm, &g_text[0]))
	{
		return 0xDEAD0001;
	}

	ulong h = 14695981039346656037;
	h = fnv64(h, (ulong)g_fm.num_samples);
	for (uint c = 0; c <= suffix::SIGMA; c++)
	{
		h = fnv64(h, (ulong)g_fm.c_table[c]);
	}

	// Execute 160 count & locate queries (present motifs + random substrings + non-matching)
	uint rng = 0x5EED_F301;
	char[16] pat;
	ulong total_hits = 0;
	ulong total_located = 0;

	for (uint q = 0; q < 160; q++)
	{
		uint plen = 3 + (q % 10);
		if ((q % 4) == 3)
		{
			// Random synthetic pattern (mostly absent or rare)
			for (uint k = 0; k < plen; k++)
			{
				pat[k] = (char)(1 + (xorshift32(&rng) % 7));
			}
		}
		else
		{
			// Extract genuine substring from corpus
			uint start = xorshift32(&rng) % (n - plen - 1);
			for (uint k = 0; k < plen; k++)
			{
				pat[k] = g_text[start + k];
			}
		}

		uint lo = 0;
		uint hi = 0;
		uint cnt = fmindex::count_pattern(&g_fm, &pat[0], plen, &lo, &hi);
		total_hits += (ulong)cnt;
		h = fnv64(h, (ulong)cnt);

		// Verify located offsets actually match pat in g_text
		uint locate_limit = cnt > 24 ? 24 : cnt;
		for (uint i = 0; i < locate_limit; i++)
		{
			uint off = fmindex::locate_at(&g_fm, lo + i);
			if (off + plen >= n) return 0xDEAD0002;
			for (uint k = 0; k < plen; k++)
			{
				if (g_text[off + k] != pat[k]) return 0xDEAD0003;
			}
			total_located++;
			h = fnv64(h, (ulong)off);
		}

		// Cross-check exact count against brute-force scan on first 32 queries
		if (q < 32)
		{
			uint brute = 0;
			for (uint pos = 0; pos + plen < n; pos++)
			{
				bool eq = true;
				for (uint k = 0; k < plen; k++)
				{
					if (g_text[pos + k] != pat[k])
					{
						eq = false;
						break;
					}
				}
				if (eq) brute++;
			}
			if (brute != cnt) return 0xDEAD0004;
		}
	}

	h = fnv64(h, total_hits);
	h = fnv64(h, total_located);
	return h;
}
