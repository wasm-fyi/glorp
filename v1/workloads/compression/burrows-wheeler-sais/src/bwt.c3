module bwt;
import sais;

const int MAX_BLOCK = 4096;
const int MAX_RLE = 16384;

int[MAX_BLOCK + 1] g_sa;
int[MAX_BLOCK + 1] g_lf;
int[257] g_c_table;

struct BwtResult
{
	int sentinel_row;
	int mtf_len;
	int rle_len;
	int zero_runs;
}

fn void forward_bwt(char* src, int n, char* bwt_out, int* sentinel_row_out)
{
	sais::build_sa_u8(src, &g_sa[0], n);

	int sent_row = -1;
	for (int i = 0; i <= n; i++)
	{
		int pos = g_sa[i];
		if (pos == 0)
		{
			bwt_out[i] = 0;
			sent_row = i;
		}
		else
		{
			bwt_out[i] = src[pos - 1];
		}
	}
	*sentinel_row_out = sent_row;
}

fn void inverse_bwt(char* bwt_in, int n, int sentinel_row, char* dst_out)
{
	// Build 256-entry C-count table (index 0 reserved for virtual sentinel)
	int[256] counts;
	for (int i = 0; i < 256; i++) counts[i] = 0;

	for (int i = 0; i <= n; i++)
	{
		if (i != sentinel_row)
		{
			counts[(int)bwt_in[i]]++;
		}
	}

	// Row 0 in F corresponds to sentinel '$'; byte c starts at offset 1 + sum_{k < c} counts[k]
	int sum = 1;
	for (int i = 0; i < 256; i++)
	{
		g_c_table[i] = sum;
		sum += counts[i];
	}

	// Precompute O(n) LF-mapping table
	for (int i = 0; i <= n; i++)
	{
		if (i == sentinel_row)
		{
			g_lf[i] = 0;
		}
		else
		{
			int c = (int)bwt_in[i];
			g_lf[i] = g_c_table[c];
			g_c_table[c]++;
		}
	}

	// Reconstruct original input backwards starting from row 0 (where SA[0] == n)
	int row = 0;
	for (int pos = n - 1; pos >= 0; pos--)
	{
		dst_out[pos] = bwt_in[row];
		row = g_lf[row];
	}
}

fn void mtf_encode(char* bwt_in, int len, int sentinel_row, char* mtf_out)
{
	char[256] list;
	for (int i = 0; i < 256; i++) list[i] = (char)i;

	int out_idx = 0;
	for (int i = 0; i < len; i++)
	{
		if (i == sentinel_row) continue;
		char target = bwt_in[i];
		int pos = 0;
		while (list[pos] != target) pos++;
		mtf_out[out_idx] = (char)pos;
		out_idx++;
		for (int k = pos; k > 0; k--)
		{
			list[k] = list[k - 1];
		}
		list[0] = target;
	}
}

fn void mtf_decode(char* mtf_in, int n, int sentinel_row, char* bwt_out)
{
	char[256] list;
	for (int i = 0; i < 256; i++) list[i] = (char)i;

	int in_idx = 0;
	for (int i = 0; i <= n; i++)
	{
		if (i == sentinel_row)
		{
			bwt_out[i] = 0;
			continue;
		}
		int pos = (int)mtf_in[in_idx];
		in_idx++;
		char val = list[pos];
		bwt_out[i] = val;
		for (int k = pos; k > 0; k--)
		{
			list[k] = list[k - 1];
		}
		list[0] = val;
	}
}

// Bijective RLE0 (bzip2-style RUNA/RUNB binary-coding of zero runs: 0x00=RUNA, 0x01=RUNB, sym+1 shifted)
fn int rle0_encode(char* mtf_in, int n, char* rle_out, int* zero_runs_out)
{
	int out_len = 0;
	int runs = 0;
	int i = 0;
	while (i < n)
	{
		if (mtf_in[i] == 0)
		{
			int run = 0;
			while (i < n && mtf_in[i] == 0)
			{
				run++;
				i++;
			}
			runs++;
			// Bijective base-2 encoding of run >= 1 using tokens 0 (RUNA) and 1 (RUNB)
			int r = run;
			while (r > 0)
			{
				r--;
				rle_out[out_len] = (char)(r & 1);
				out_len++;
				r >>= 1;
			}
		}
		else
		{
			int v = (int)mtf_in[i];
			if (v == 255)
			{
				rle_out[out_len] = 255;
				out_len++;
				rle_out[out_len] = 1;
				out_len++;
			}
			else
			{
				rle_out[out_len] = (char)(v + 1);
				out_len++;
			}
			i++;
		}
	}
	*zero_runs_out = runs;
	return out_len;
}

fn int rle0_decode(char* rle_in, int rle_len, char* mtf_out)
{
	int out_len = 0;
	int i = 0;
	while (i < rle_len)
	{
		int tok = (int)rle_in[i];
		if (tok <= 1)
		{
			int run = 0;
			int weight = 1;
			while (i < rle_len && (int)rle_in[i] <= 1)
			{
				run += ((int)rle_in[i] + 1) * weight;
				weight <<= 1;
				i++;
			}
			for (int k = 0; k < run; k++)
			{
				mtf_out[out_len] = 0;
				out_len++;
			}
		}
		else if (tok == 255)
		{
			i += 2;
			mtf_out[out_len] = 255;
			out_len++;
		}
		else
		{
			mtf_out[out_len] = (char)(tok - 1);
			out_len++;
			i++;
		}
	}
	return out_len;
}
