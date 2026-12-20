module test_image;

fn uint xorshift32(uint* s) @inline
{
	uint x = *s;
	x ^= x << 13;
	x ^= x >> 17;
	x ^= x << 5;
	*s = x;
	return x;
}

fn int clamp_u8(int v) @inline
{
	if (v < 0) return 0;
	if (v > 255) return 255;
	return v;
}

// Generates a multi-region test RGBA image with zone-plate chirps, sharp step edges,
// diagonal bars, and smooth alpha gradients to stress ringing & high-frequency response.
fn void generate_test_rgba(char* buf, int w, int h, uint seed)
{
	uint rng = seed;
	int cx = w / 2;
	int cy = h / 2;

	for (int y = 0; y < h; y++)
	{
		for (int x = 0; x < w; x++)
		{
			int idx = (y * w + x) * 4;
			int dx = x - cx;
			int dy = y - cy;
			int r2 = dx * dx + dy * dy;

			int r;
			int g;
			int b;
			int a;

			if (x < w / 2 && y < h / 2)
			{
				// Quadrant 1: Zone-plate radial frequency chirp
				int ring = (r2 * 5) >> 4;
				int wave = (ring & 255);
				int tri = wave < 128 ? (wave * 2) : ((255 - wave) * 2);
				r = tri;
				g = (tri * 3 + ((x * 255) / w)) >> 2;
				b = 255 - tri;
				a = 255;
			}
			else if (x >= w / 2 && y < h / 2)
			{
				// Quadrant 2: High-contrast checkerboard + sharp diagonal bar
				bool chk = (((x >> 3) ^ (y >> 3)) & 1) != 0;
				bool bar = ((x - y) & 15) < 3;
				int base = chk ? 235 : 20;
				if (bar)
				{
					r = 240;
					g = 64;
					b = 32;
				}
				else
				{
					r = base;
					g = base;
					b = clamp_u8(base + (chk ? -15 : 25));
				}
				a = 220;
			}
			else if (x < w / 2 && y >= h / 2)
			{
				// Quadrant 3: Smooth bilinear gradient + subtle deterministic texture
				int noise = (int)(xorshift32(&rng) & 7) - 3;
				r = clamp_u8((x * 510) / w + noise);
				g = clamp_u8(((y - h / 2) * 510) / h + noise);
				b = clamp_u8(200 - ((x + y) % 180));
				a = clamp_u8(128 + ((x * 127) / w));
			}
			else
			{
				// Quadrant 4: Concentric circles and sharp color blocks
				int d2 = (x - (3 * w) / 4) * (x - (3 * w) / 4) + (y - (3 * h) / 4) * (y - (3 * h) / 4);
				if (d2 < 144)
				{
					r = 255; g = 215; b = 40; a = 255;
				}
				else if (d2 < 360)
				{
					r = 24; g = 90; b = 210; a = 240;
				}
				else
				{
					r = 16 + ((x * 3) & 63);
					g = 40 + ((y * 5) & 63);
					b = 64 + (((x ^ y) * 7) & 63);
					a = 192;
				}
			}

			buf[idx + 0] = (char)r;
			buf[idx + 1] = (char)g;
			buf[idx + 2] = (char)b;
			buf[idx + 3] = (char)a;
		}
	}
}
