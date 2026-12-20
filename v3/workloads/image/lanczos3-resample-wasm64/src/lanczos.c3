module lanczos;

const int LANCZOS_A = 3;
const int LANCZOS_TAPS = 6;
const int PHASE_COUNT = 256;
const int PHASE_MASK = PHASE_COUNT - 1;
const int Q14_SHIFT = 14;
const int Q14_ONE = 1 << Q14_SHIFT;

const double PI = 3.14159265358979323846;
const double TWO_PI = 6.28318530717958647692;
const double HALF_PI = 1.57079632679489661923;

struct LanczosLut
{
	int[LANCZOS_TAPS][PHASE_COUNT] taps;
}

fn double abs_f64(double x) @inline
{
	return x < 0.0 ? -x : x;
}

fn double sin_f64(double x)
{
	// Range-reduce to [-PI, PI]
	while (x > PI) x -= TWO_PI;
	while (x < -PI) x += TWO_PI;

	// Fold into [-PI/2, PI/2]
	if (x > HALF_PI)
	{
		x = PI - x;
	}
	else if (x < -HALF_PI)
	{
		x = -PI - x;
	}

	double x2 = x * x;
	// 7-term odd Taylor series: accurate to < 1e-13 on [-PI/2, PI/2]
	double term = x;
	double sum = x;
	sum += (term *= -x2 / (2.0 * 3.0));
	sum += (term *= -x2 / (4.0 * 5.0));
	sum += (term *= -x2 / (6.0 * 7.0));
	sum += (term *= -x2 / (8.0 * 9.0));
	sum += (term *= -x2 / (10.0 * 11.0));
	sum += (term *= -x2 / (12.0 * 13.0));
	return sum;
}

fn double sinc_f64(double x) @inline
{
	double ax = abs_f64(x);
	if (ax < 1.0e-12) return 1.0;
	double px = PI * x;
	return sin_f64(px) / px;
}

fn double lanczos3_weight(double x) @inline
{
	double ax = abs_f64(x);
	if (ax >= 3.0) return 0.0;
	return sinc_f64(x) * sinc_f64(x / 3.0);
}

fn void init_lut(LanczosLut* lut)
{
	for (int p = 0; p < PHASE_COUNT; p++)
	{
		double phi = (double)p / (double)PHASE_COUNT;
		double[LANCZOS_TAPS] w;
		double wsum = 0.0;
		for (int k = 0; k < LANCZOS_TAPS; k++)
		{
			double offset = (double)(k - 2) - phi;
			double val = lanczos3_weight(offset);
			w[k] = val;
			wsum += val;
		}

		int isum = 0;
		int max_idx = 2;
		int max_val = -2147483647;
		for (int k = 0; k < LANCZOS_TAPS; k++)
		{
			double scaled = (w[k] / wsum) * (double)Q14_ONE;
			int q = (int)(scaled >= 0.0 ? (scaled + 0.5) : (scaled - 0.5));
			lut.taps[p][k] = q;
			isum += q;
			if (q > max_val)
			{
				max_val = q;
				max_idx = k;
			}
		}
		// Exact Q14 normalization so constant fields suffer zero DC drift
		lut.taps[p][max_idx] += (Q14_ONE - isum);
	}
}

fn int clamp_int(int v, int lo, int hi) @inline
{
	if (v < lo) return lo;
	if (v > hi) return hi;
	return v;
}

fn char finalize_sample(int sum_q14, int s2, int s3, bool anti_ring) @inline
{
	int rounded = (sum_q14 >= 0)
		? ((sum_q14 + (Q14_ONE >> 1)) >> Q14_SHIFT)
		: -(((-sum_q14) + (Q14_ONE >> 1) - 1) >> Q14_SHIFT);

	if (anti_ring)
	{
		int lo = s2 < s3 ? s2 : s3;
		int hi = s2 > s3 ? s2 : s3;
		if (rounded < lo) rounded = lo;
		if (rounded > hi) rounded = hi;
	}
	return (char)clamp_int(rounded, 0, 255);
}

fn void resample_rgba_2pass(
	LanczosLut* lut,
	char* src, int src_w, int src_h,
	char* tmp,
	char* dst, int dst_w, int dst_h,
	bool anti_ring
)
{
	// Pass 1: Horizontal resampling (src_w x src_h -> dst_w x src_h)
	// Center-aligned pixel coordinate mapping: src_x = (dx + 0.5) * (src_w / dst_w) - 0.5
	long scale_x_q16 = (((long)src_w << 16) + (long)(dst_w >> 1)) / (long)dst_w;

	for (int y = 0; y < src_h; y++)
	{
		int src_row_off = y * src_w * 4;
		int tmp_row_off = y * dst_w * 4;

		for (int dx = 0; dx < dst_w; dx++)
		{
			long sx_q16 = (((long)dx * 2 + 1) * scale_x_q16 >> 1) - (1 << 15);
			int ix;
			int frac_q16;
			if (sx_q16 >= 0)
			{
				ix = (int)(sx_q16 >> 16);
				frac_q16 = (int)(sx_q16 & 0xFFFF);
			}
			else
			{
				ix = (int)((sx_q16 - 0xFFFF) >> 16);
				frac_q16 = (int)(sx_q16 - ((long)ix << 16));
			}

			int phase = ((frac_q16 + 128) >> 8);
			if (phase >= PHASE_COUNT)
			{
				phase = 0;
				ix += 1;
			}

			int[LANCZOS_TAPS] sx_clamped;
			for (int k = 0; k < LANCZOS_TAPS; k++)
			{
				sx_clamped[k] = clamp_int(ix + k - 2, 0, src_w - 1);
			}

			int dst_off = tmp_row_off + dx * 4;
			for (int c = 0; c < 4; c++)
			{
				int acc = 0;
				for (int k = 0; k < LANCZOS_TAPS; k++)
				{
					int px = (int)src[src_row_off + sx_clamped[k] * 4 + c];
					acc += px * lut.taps[phase][k];
				}
				int s2 = (int)src[src_row_off + sx_clamped[2] * 4 + c];
				int s3 = (int)src[src_row_off + sx_clamped[3] * 4 + c];
				tmp[dst_off + c] = finalize_sample(acc, s2, s3, anti_ring);
			}
		}
	}

	// Pass 2: Vertical resampling (dst_w x src_h -> dst_w x dst_h)
	long scale_y_q16 = (((long)src_h << 16) + (long)(dst_h >> 1)) / (long)dst_h;
	int row_stride = dst_w * 4;

	for (int dy = 0; dy < dst_h; dy++)
	{
		long sy_q16 = (((long)dy * 2 + 1) * scale_y_q16 >> 1) - (1 << 15);
		int iy;
		int frac_q16;
		if (sy_q16 >= 0)
		{
			iy = (int)(sy_q16 >> 16);
			frac_q16 = (int)(sy_q16 & 0xFFFF);
		}
		else
		{
			iy = (int)((sy_q16 - 0xFFFF) >> 16);
			frac_q16 = (int)(sy_q16 - ((long)iy << 16));
		}

		int phase = ((frac_q16 + 128) >> 8);
		if (phase >= PHASE_COUNT)
		{
			phase = 0;
			iy += 1;
		}

		int[LANCZOS_TAPS] sy_offs;
		for (int k = 0; k < LANCZOS_TAPS; k++)
		{
			sy_offs[k] = clamp_int(iy + k - 2, 0, src_h - 1) * row_stride;
		}

		int dst_row_off = dy * row_stride;
		for (int x = 0; x < dst_w; x++)
		{
			int x_off = x * 4;
			for (int c = 0; c < 4; c++)
			{
				int acc = 0;
				for (int k = 0; k < LANCZOS_TAPS; k++)
				{
					int px = (int)tmp[sy_offs[k] + x_off + c];
					acc += px * lut.taps[phase][k];
				}
				int s2 = (int)tmp[sy_offs[2] + x_off + c];
				int s3 = (int)tmp[sy_offs[3] + x_off + c];
				dst[dst_row_off + x_off + c] = finalize_sample(acc, s2, s3, anti_ring);
			}
		}
	}
}
