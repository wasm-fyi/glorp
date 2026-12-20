module main;
import sais;
import bwt;
import corpus;

char[bwt::MAX_BLOCK] g_src;
char[bwt::MAX_BLOCK + 1] g_bwt;
char[bwt::MAX_BLOCK] g_mtf;
char[bwt::MAX_RLE] g_rle;
char[bwt::MAX_BLOCK] g_mtf_dec;
char[bwt::MAX_BLOCK + 1] g_bwt_dec;
char[bwt::MAX_BLOCK] g_dec;

fn ulong fnv64_u64(ulong h, ulong v) @inline
{
	return (h ^ v) * 1099511628211;
}

fn ulong fnv64_bytes(ulong h0, char* data, int n)
{
	ulong h = h0;
	for (int i = 0; i < n; i++)
	{
		h = (h ^ (ulong)data[i]) * 1099511628211;
	}
	return h;
}

fn void verify_sa_order(char* src, int* sa, int n)
{
	// Verify SA[0] is the sentinel position n and adjacent suffixes satisfy first-char monotonicity
	if (sa[0] != n) $$trap();
	for (int i = 1; i < n; i++)
	{
		int a = sa[i];
		int b = sa[i + 1];
		int ca = (a < n) ? ((int)src[a] + 1) : 0;
		int cb = (b < n) ? ((int)src[b] + 1) : 0;
		if (ca > cb) $$trap();
	}
}

fn ulong run_bwt_pipeline(int n, ulong h0)
{
	int sent_row = 0;
	bwt::forward_bwt(&g_src[0], n, &g_bwt[0], &sent_row);
	verify_sa_order(&g_src[0], &bwt::g_sa[0], n);

	bwt::mtf_encode(&g_bwt[0], n + 1, sent_row, &g_mtf[0]);
	int zero_runs = 0;
	int rle_len = bwt::rle0_encode(&g_mtf[0], n, &g_rle[0], &zero_runs);

	int mtf_dec_len = bwt::rle0_decode(&g_rle[0], rle_len, &g_mtf_dec[0]);
	if (mtf_dec_len != n) $$trap();

	bwt::mtf_decode(&g_mtf_dec[0], n, sent_row, &g_bwt_dec[0]);
	bwt::inverse_bwt(&g_bwt_dec[0], n, sent_row, &g_dec[0]);

	for (int i = 0; i < n; i++)
	{
		if (g_dec[i] != g_src[i]) $$trap();
	}

	ulong h = h0;
	h = fnv64_u64(h, (ulong)sent_row);
	h = fnv64_u64(h, (ulong)rle_len);
	h = fnv64_u64(h, (ulong)zero_runs);
	h = fnv64_bytes(h, &g_rle[0], rle_len);
	h = fnv64_bytes(h, &g_dec[0], n);
	return h;
}

fn ulong benchmark() @export("benchmark")
{
	ulong h = 14695981039346656037;

	corpus::fill_fibonacci_word(&g_src[0], bwt::MAX_BLOCK);
	h = run_bwt_pipeline(bwt::MAX_BLOCK, h);

	corpus::fill_structured_xml(&g_src[0], bwt::MAX_BLOCK);
	h = run_bwt_pipeline(bwt::MAX_BLOCK, h);

	corpus::fill_periodic_binary(&g_src[0], bwt::MAX_BLOCK);
	h = run_bwt_pipeline(bwt::MAX_BLOCK, h);

	return h;
}
