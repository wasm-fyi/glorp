module suffix;

const uint MAX_TEXT_LEN = 8192;
const uint SIGMA = 8;

struct SuffixWorkspace
{
	uint[MAX_TEXT_LEN] p;
	uint[MAX_TEXT_LEN] pn;
	uint[MAX_TEXT_LEN] c;
	uint[MAX_TEXT_LEN] cn;
	uint[MAX_TEXT_LEN] cnt;
}

// Prefix-doubling O(n log n) cyclic suffix array construction.
// Assumes text[n - 1] is the unique smallest sentinel (0).
fn void build_suffix_array(char* text, uint n, uint* sa, SuffixWorkspace* ws)
{
	for (uint i = 0; i < SIGMA; i++) ws.cnt[i] = 0;
	for (uint i = 0; i < n; i++) ws.cnt[(uint)text[i]]++;
	for (uint i = 1; i < SIGMA; i++) ws.cnt[i] += ws.cnt[i - 1];
	for (uint i = n; i > 0; i--)
	{
		uint idx = i - 1;
		uint ch = (uint)text[idx];
		ws.cnt[ch]--;
		ws.p[ws.cnt[ch]] = idx;
	}

	ws.c[ws.p[0]] = 0;
	uint classes = 1;
	for (uint i = 1; i < n; i++)
	{
		if (text[ws.p[i]] != text[ws.p[i - 1]]) classes++;
		ws.c[ws.p[i]] = classes - 1;
	}

	uint h = 1;
	while (h < n && classes < n)
	{
		for (uint i = 0; i < n; i++)
		{
			uint v = ws.p[i];
			if (v >= h)
			{
				ws.pn[i] = v - h;
			}
			else
			{
				ws.pn[i] = v + n - h;
			}
		}

		for (uint i = 0; i < classes; i++) ws.cnt[i] = 0;
		for (uint i = 0; i < n; i++) ws.cnt[ws.c[ws.pn[i]]]++;
		for (uint i = 1; i < classes; i++) ws.cnt[i] += ws.cnt[i - 1];
		for (uint i = n; i > 0; i--)
		{
			uint idx = i - 1;
			uint cl = ws.c[ws.pn[idx]];
			ws.cnt[cl]--;
			ws.p[ws.cnt[cl]] = ws.pn[idx];
		}

		ws.cn[ws.p[0]] = 0;
		classes = 1;
		for (uint i = 1; i < n; i++)
		{
			uint cur0 = ws.p[i];
			uint prev0 = ws.p[i - 1];
			uint cur1 = cur0 + h;
			if (cur1 >= n) cur1 -= n;
			uint prev1 = prev0 + h;
			if (prev1 >= n) prev1 -= n;

			if (ws.c[cur0] != ws.c[prev0] || ws.c[cur1] != ws.c[prev1])
			{
				classes++;
			}
			ws.cn[cur0] = classes - 1;
		}
		for (uint i = 0; i < n; i++) ws.c[i] = ws.cn[i];
		h <<= 1;
	}

	for (uint i = 0; i < n; i++)
	{
		sa[i] = ws.p[i];
	}
}
