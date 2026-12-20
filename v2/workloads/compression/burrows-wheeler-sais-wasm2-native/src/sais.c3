module sais;

// Linear-time O(n) SA-IS (Nong-Zhang-Chan 2009) Suffix Array Induced Sorting.
// Uses a static flat workspace so recursion needs zero heap allocation.

const usz WORK_CAP = 131072;
int[WORK_CAP] g_iwork;
char[WORK_CAP] g_twork;

fn bool is_lms(char* t, int i) @inline
{
	return i > 0 && t[i] != 0 && t[i - 1] == 0;
}

fn void get_buckets(int* s, int* bkt, int n, int k, bool end)
{
	for (int i = 0; i < k; i++) bkt[i] = 0;
	for (int i = 0; i < n; i++) bkt[s[i]]++;
	int sum = 0;
	for (int i = 0; i < k; i++)
	{
		sum += bkt[i];
		bkt[i] = end ? sum : (sum - bkt[i]);
	}
}

fn void induce_sal(int* s, int* sa, char* t, int* bkt, int n, int k, bool end)
{
	get_buckets(s, bkt, n, k, end);
	for (int i = 0; i < n; i++)
	{
		int j = sa[i] - 1;
		if (j >= 0 && t[j] == 0)
		{
			int c = s[j];
			sa[bkt[c]] = j;
			bkt[c]++;
		}
	}
}

fn void induce_sas(int* s, int* sa, char* t, int* bkt, int n, int k, bool end)
{
	get_buckets(s, bkt, n, k, end);
	for (int i = n - 1; i >= 0; i--)
	{
		int j = sa[i] - 1;
		if (j >= 0 && t[j] != 0)
		{
			int c = s[j];
			bkt[c]--;
			sa[bkt[c]] = j;
		}
	}
}

fn void sais_rec(int* s, int* sa, int n, int k, int work_off, int t_off)
{
	char* t = &g_twork[t_off];
	int* bkt = &g_iwork[work_off];
	int next_work = work_off + k;
	int next_t = t_off + n;

	// 1. Classify L-type (0) and S-type (1) suffixes right-to-left
	t[n - 1] = 1;
	if (n >= 2)
	{
		t[n - 2] = 0;
		for (int i = n - 3; i >= 0; i--)
		{
			if (s[i] < s[i + 1] || (s[i] == s[i + 1] && t[i + 1] != 0))
			{
				t[i] = 1;
			}
			else
			{
				t[i] = 0;
			}
		}
	}

	// 2. Stage 1: place LMS suffixes at bucket tails and induce-sort
	for (int i = 0; i < n; i++) sa[i] = -1;
	get_buckets(s, bkt, n, k, true);
	for (int i = 1; i < n; i++)
	{
		if (is_lms(t, i))
		{
			int c = s[i];
			bkt[c]--;
			sa[bkt[c]] = i;
		}
	}
	induce_sal(s, sa, t, bkt, n, k, false);
	induce_sas(s, sa, t, bkt, n, k, true);

	// 3. Compact sorted LMS positions into sa[0 .. n1-1]
	int n1 = 0;
	for (int i = 0; i < n; i++)
	{
		if (is_lms(t, sa[i]))
		{
			sa[n1] = sa[i];
			n1++;
		}
	}

	// 4. Assign lexicographical names to LMS substrings
	for (int i = n1; i < n; i++) sa[i] = -1;
	int name = 0;
	int prev = -1;
	for (int i = 0; i < n1; i++)
	{
		int pos = sa[i];
		bool diff = false;
		for (int d = 0; d < n; d++)
		{
			if (prev == -1 || s[pos + d] != s[prev + d] || t[pos + d] != t[prev + d])
			{
				diff = true;
				break;
			}
			if (d > 0 && (is_lms(t, pos + d) || is_lms(t, prev + d)))
			{
				break;
			}
		}
		if (diff)
		{
			name++;
			prev = pos;
		}
		int half_pos = pos >> 1;
		sa[n1 + half_pos] = name - 1;
	}

	// Compact reduced string s1 into tail of sa[n - n1 .. n - 1]
	int j = n - 1;
	for (int i = n - 1; i >= n1; i--)
	{
		if (sa[i] >= 0)
		{
			sa[j] = sa[i];
			j--;
		}
	}

	int* s1 = &sa[n - n1];
	int* sa1 = sa;

	// 5. Stage 2: solve reduced problem (recurse if names are not all unique)
	if (name < n1)
	{
		sais_rec(s1, sa1, n1, name, next_work, next_t);
	}
	else
	{
		for (int i = 0; i < n1; i++)
		{
			sa1[s1[i]] = i;
		}
	}

	// 6. Stage 3: induce final suffix array from sorted LMS order
	// Store original LMS indices in s1[0 .. n1-1]
	j = 0;
	for (int i = 1; i < n; i++)
	{
		if (is_lms(t, i))
		{
			s1[j] = i;
			j++;
		}
	}
	for (int i = 0; i < n1; i++)
	{
		sa1[i] = s1[sa1[i]];
	}
	for (int i = n1; i < n; i++) sa[i] = -1;
	get_buckets(s, bkt, n, k, true);
	for (int i = n1 - 1; i >= 0; i--)
	{
		int pos = sa[i];
		sa[i] = -1;
		int c = s[pos];
		bkt[c]--;
		sa[bkt[c]] = pos;
	}
	induce_sal(s, sa, t, bkt, n, k, false);
	induce_sas(s, sa, t, bkt, n, k, true);
}

fn void build_sa_u8(char* input, int* sa, int n)
{
	// Shift bytes by +1 and append unique sentinel 0 at index n
	int* s = &g_iwork[0];
	for (int i = 0; i < n; i++)
	{
		s[i] = (int)input[i] + 1;
	}
	s[n] = 0;
	sais_rec(s, sa, n + 1, 257, n + 1, 0);
}
