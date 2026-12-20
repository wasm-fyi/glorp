module main;
import huang;

const int IMG_W = 160;
const int IMG_H = 120;
const int IMG_PIX = IMG_W * IMG_H;

char[IMG_PIX] g_clean;
char[IMG_PIX] g_noisy;
char[IMG_PIX] g_out5;
char[IMG_PIX] g_out7;

fn uint xorshift32(uint* s) @inline
{
	uint x = *s;
	x ^= x << 13;
	x ^= x >> 17;
	x ^= x << 5;
	*s = x;
	return x;
}

fn ulong fnv64_u64(ulong h, ulong v) @inline
{
	return (h ^ v) * 1099511628211;
}

fn ulong hash_bytes(ulong h, char* p, int n)
{
	for (int i = 0; i < n; i++)
	{
		h = (h ^ (ulong)p[i]) * 1099511628211;
	}
	return h;
}

fn void build_noisy_image(uint seed)
{
	uint rng = seed;
	for (int y = 0; y < IMG_H; y++)
	{
		for (int x = 0; x < IMG_W; x++)
		{
			int idx = y * IMG_W + x;
			// Smooth shading + sharp rectangular & circular features
			int val = 40 + ((x * 110) / IMG_W) + ((y * 65) / IMG_H);
			int dx = x - 80;
			int dy = y - 60;
			if (dx * dx + dy * dy < 625) val = 210 - ((dx + dy) >> 1);
			if (x >= 20 && x < 55 && y >= 20 && y < 50) val = 35;
			if (x >= 110 && x < 145 && y >= 70 && y < 105) val = 230;
			if (val < 0) val = 0;
			if (val > 255) val = 255;

			g_clean[idx] = (char)val;

			// Inject ~12% salt-and-pepper impulse noise
			uint r = xorshift32(&rng);
			uint p = r % 100;
			if (p < 6)
			{
				g_noisy[idx] = 0;
			}
			else if (p < 12)
			{
				g_noisy[idx] = 255;
			}
			else
			{
				int jitter = (int)((r >> 8) & 3) - 1;
				int nv = val + jitter;
				if (nv < 0) nv = 0;
				if (nv > 255) nv = 255;
				g_noisy[idx] = (char)nv;
			}
		}
	}
}

fn uint total_abs_error(char* a, char* b, int n)
{
	uint err = 0;
	for (int i = 0; i < n; i++)
	{
		int d = (int)a[i] - (int)b[i];
		err += (uint)(d < 0 ? -d : d);
	}
	return err;
}

fn ulong benchmark() @export("benchmark")
{
	build_noisy_image(0x9E3779B9);

	// 5x5 Huang O(r) median filter (radius = 2)
	huang::median_filter_huang(&g_noisy[0], &g_out5[0], IMG_W, IMG_H, 2);

	// 7x7 Huang O(r) median filter (radius = 3)
	huang::median_filter_huang(&g_noisy[0], &g_out7[0], IMG_W, IMG_H, 3);

	// Spot-verify Huang O(r) against exact sorting ground truth at borders, corners, and interior
	for (int y = 0; y < 8; y++)
	{
		for (int x = 0; x < 8; x++)
		{
			if (g_out5[y * IMG_W + x] != huang::exact_window_median(&g_noisy[0], IMG_W, IMG_H, x, y, 2))
			{
				return 0xDEAD000000000001;
			}
			if (g_out7[y * IMG_W + x] != huang::exact_window_median(&g_noisy[0], IMG_W, IMG_H, x, y, 3))
			{
				return 0xDEAD000000000002;
			}
		}
	}
	for (int y = IMG_H - 4; y < IMG_H; y++)
	{
		for (int x = IMG_W - 4; x < IMG_W; x++)
		{
			if (g_out5[y * IMG_W + x] != huang::exact_window_median(&g_noisy[0], IMG_W, IMG_H, x, y, 2))
			{
				return 0xDEAD000000000003;
			}
		}
	}

	uint noisy_err = total_abs_error(&g_noisy[0], &g_clean[0], IMG_PIX);
	uint err5 = total_abs_error(&g_out5[0], &g_clean[0], IMG_PIX);
	uint err7 = total_abs_error(&g_out7[0], &g_clean[0], IMG_PIX);
	if (err5 >= noisy_err || err7 >= noisy_err) return 0xDEAD000000000004;

	ulong h = 14695981039346656037;
	h = fnv64_u64(h, (ulong)noisy_err);
	h = fnv64_u64(h, (ulong)err5);
	h = fnv64_u64(h, (ulong)err7);
	h = hash_bytes(h, &g_out5[0], IMG_PIX);
	h = hash_bytes(h, &g_out7[0], IMG_PIX);
	return h;
}
