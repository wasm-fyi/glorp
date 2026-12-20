module corpus;

fn ulong splitmix64(ulong* state) @inline
{
	*state += 0x9e3779b97f4a7c15;
	ulong z = *state;
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
	return z ^ (z >> 31);
}

fn void fill_fibonacci_word(char* dst, int n)
{
	// Classic Fibonacci-like / Thue-Morse substitution stream (stress-tests deep SA-IS recursion)
	if (n <= 0) return;
	dst[0] = 'a';
	if (n == 1) return;
	dst[1] = 'b';
	int a = 1;
	int b = 1;
	int pos = 2;
	while (pos < n)
	{
		int copy_len = a;
		for (int i = 0; i < copy_len && pos < n; i++)
		{
			dst[pos] = dst[i];
			pos++;
		}
		int next = a + b;
		a = b;
		b = next;
		if (pos < n && (pos & 255) == 0)
		{
			// Inject small perturbation every 256 bytes so all 256-byte contexts vary
			dst[pos] = (char)('c' + ((pos >> 8) & 7));
			pos++;
		}
	}
}

fn void fill_structured_xml(char* dst, int n)
{
	char[64] tmpl = "<rec id=\"000\" state=\"OK\" code=\"200\" node=\"az-1\"/>\n\0\0\0\0\0\0\0\0\0\0\0\0\0\0";
	int tlen = 50;
	int pos = 0;
	int seq = 0;
	while (pos < n)
	{
		for (int i = 0; i < tlen && pos < n; i++)
		{
			char c = tmpl[i];
			if (i == 9) { c = (char)('0' + ((seq / 100) % 10)); }
			else if (i == 10) { c = (char)('0' + ((seq / 10) % 10)); }
			else if (i == 11) { c = (char)('0' + (seq % 10)); }
			else if (i == 45) { c = (char)('1' + (seq & 3)); }
			dst[pos] = c;
			pos++;
		}
		seq++;
	}
}

fn void fill_periodic_binary(char* dst, int n)
{
	ulong rng = 0x6A09E667F3BCC908;
	for (int i = 0; i < n; i++)
	{
		if ((i & 63) < 40)
		{
			dst[i] = (char)(0x41 + (i & 3));
		}
		else
		{
			ulong r = splitmix64(&rng);
			dst[i] = (char)((r >> 16) & 0x3F);
		}
	}
}
