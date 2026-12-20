module main;
import lanczos;
import test_image;

const int MAX_W = 256;
const int MAX_H = 192;
const int BUF_BYTES = MAX_W * MAX_H * 4;

lanczos::LanczosLut g_lut;
char[BUF_BYTES] g_src;
char[BUF_BYTES] g_tmp;
char[BUF_BYTES] g_dst;

fn ulong fnv64_u64(ulong h, ulong v) @inline
{
	return (h ^ v) * 1099511628211;
}

fn ulong hash_bytes(ulong h, char* data, int n)
{
	for (int i = 0; i < n; i++)
	{
		h = (h ^ (ulong)data[i]) * 1099511628211;
	}
	return h;
}

fn bool verify_constant_field(lanczos::LanczosLut* lut)
{
	// A constant RGBA frame must survive 2-pass Lanczos-3 resampling bit-for-bit
	const int W = 32;
	const int H = 24;
	const int DW = 48;
	const int DH = 36;
	for (int i = 0; i < W * H; i++)
	{
		g_src[i * 4 + 0] = 173;
		g_src[i * 4 + 1] = 89;
		g_src[i * 4 + 2] = 211;
		g_src[i * 4 + 3] = 144;
	}
	lanczos::resample_rgba_2pass(lut, &g_src[0], W, H, &g_tmp[0], &g_dst[0], DW, DH, true);
	for (int i = 0; i < DW * DH; i++)
	{
		if (g_dst[i * 4 + 0] != 173 || g_dst[i * 4 + 1] != 89 ||
			g_dst[i * 4 + 2] != 211 || g_dst[i * 4 + 3] != 144)
		{
			return false;
		}
	}
	return true;
}

fn ulong benchmark() @export("benchmark")
{
	lanczos::init_lut(&g_lut);
	ulong h = 14695981039346656037;

	// Hash LUT weights to lock phase table accuracy
	for (int p = 0; p < lanczos::PHASE_COUNT; p++)
	{
		int row_sum = 0;
		for (int k = 0; k < lanczos::LANCZOS_TAPS; k++)
		{
			int w = g_lut.taps[p][k];
			row_sum += w;
			h = fnv64_u64(h, (ulong)(long)w);
		}
		if (row_sum != lanczos::Q14_ONE) return 0xDEAD000000000001;
	}

	if (!verify_constant_field(&g_lut)) return 0xDEAD000000000002;

	// Pass A: 128x96 -> 192x144 (1.5x upsample with anti-ringing clamping)
	test_image::generate_test_rgba(&g_src[0], 128, 96, 0x13579BDF);
	lanczos::resample_rgba_2pass(&g_lut, &g_src[0], 128, 96, &g_tmp[0], &g_dst[0], 192, 144, true);
	h = hash_bytes(h, &g_dst[0], 192 * 144 * 4);

	// Pass B: 160x120 -> 240x180 (1.5x upsample with anti-ringing clamping)
	test_image::generate_test_rgba(&g_src[0], 160, 120, 0x2468ACE0);
	lanczos::resample_rgba_2pass(&g_lut, &g_src[0], 160, 120, &g_tmp[0], &g_dst[0], 240, 180, true);
	h = hash_bytes(h, &g_dst[0], 240 * 180 * 4);

	// Pass C: 192x144 -> 256x192 (1.333x upsample, unclamped Lanczos-3 for ringing delta comparison)
	test_image::generate_test_rgba(&g_src[0], 192, 144, 0xCAFEBABE);
	lanczos::resample_rgba_2pass(&g_lut, &g_src[0], 192, 144, &g_tmp[0], &g_dst[0], 256, 192, false);
	h = hash_bytes(h, &g_dst[0], 256 * 192 * 4);

	return h;
}
