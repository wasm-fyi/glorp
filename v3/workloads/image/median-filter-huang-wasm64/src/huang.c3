module huang;

fn int clamp_int(int v, int lo, int hi) @inline
{
	if (v < lo) return lo;
	if (v > hi) return hi;
	return v;
}

// Huang (1979) O(r) sliding-column histogram median filter with cumulative ltmed tracker.
// Supports arbitrary odd kernel size (2*r + 1) x (2*r + 1) with clamped border padding.
fn void median_filter_huang(char* src, char* dst, int w, int h, int radius)
{
	int side = 2 * radius + 1;
	int win_area = side * side;
	int thresh = (win_area >> 1) + 1;

	int[256] hist;

	for (int y = 0; y < h; y++)
	{
		// Precompute clamped row base offsets for this scanline's vertical window
		int[15] row_offs; // supports up to radius 7 (15x15)
		for (int dy = -radius; dy <= radius; dy++)
		{
			int sy = clamp_int(y + dy, 0, h - 1);
			row_offs[dy + radius] = sy * w;
		}

		// Reset 256-bin histogram at start of row
		for (int i = 0; i < 256; i++) hist[i] = 0;

		// Populate initial (2*r + 1) x (2*r + 1) neighborhood centered at x = 0
		for (int k = 0; k < side; k++)
		{
			int roff = row_offs[k];
			for (int dx = -radius; dx <= radius; dx++)
			{
				int sx = clamp_int(dx, 0, w - 1);
				int v = (int)src[roff + sx];
				hist[v] += 1;
			}
		}

		// Find initial median and cumulative count strictly less than median
		int median = 0;
		int ltmed = 0;
		while (ltmed + hist[median] < thresh)
		{
			ltmed += hist[median];
			median += 1;
		}
		dst[y * w] = (char)median;

		// Slide window across scanline: O(2*r + 1) updates per pixel
		for (int x = 1; x < w; x++)
		{
			int x_out = clamp_int(x - 1 - radius, 0, w - 1);
			int x_in = clamp_int(x + radius, 0, w - 1);

			if (x_out != x_in)
			{
				for (int k = 0; k < side; k++)
				{
					int roff = row_offs[k];
					int p_out = (int)src[roff + x_out];
					hist[p_out] -= 1;
					if (p_out < median) ltmed -= 1;

					int p_in = (int)src[roff + x_in];
					hist[p_in] += 1;
					if (p_in < median) ltmed += 1;
				}

				if (ltmed >= thresh)
				{
					while (ltmed >= thresh)
					{
						median -= 1;
						ltmed -= hist[median];
					}
				}
				else
				{
					while (ltmed + hist[median] < thresh)
					{
						ltmed += hist[median];
						median += 1;
					}
				}
			}

			dst[y * w + x] = (char)median;
		}
	}
}

// Reference insertion-sort median on small test window for self-checking Huang's invariant
fn char exact_window_median(char* src, int w, int h, int cx, int cy, int radius)
{
	int[49] buf; // up to 7x7
	int n = 0;
	for (int dy = -radius; dy <= radius; dy++)
	{
		int sy = clamp_int(cy + dy, 0, h - 1);
		for (int dx = -radius; dx <= radius; dx++)
		{
			int sx = clamp_int(cx + dx, 0, w - 1);
			buf[n] = (int)src[sy * w + sx];
			n += 1;
		}
	}
	for (int i = 1; i < n; i++)
	{
		int key = buf[i];
		int j = i - 1;
		while (j >= 0 && buf[j] > key)
		{
			buf[j + 1] = buf[j];
			j -= 1;
		}
		buf[j + 1] = key;
	}
	return (char)buf[n >> 1];
}
