module lpc;

@nogc nothrow:

enum uint MAX_LPC_ORDER = 12;
enum uint QLP_PRECISION = 12; // Q12 quantized LPC coefficients

enum PredictorKind : uint
{
    Verbatim = 0,
    Fixed = 1,
    Lpc = 2,
}

struct SubframeModel
{
    PredictorKind kind;
    uint order;
    uint qlpPrecision;
    int qlpShift;
    int[MAX_LPC_ORDER] qlpCoeffs;
    ulong estimatedBits;
}

double pureCos(double x)
{
    enum double PI = 3.14159265358979323846;
    enum double TWO_PI = 2.0 * PI;
    while (x > PI) x -= TWO_PI;
    while (x < -PI) x += TWO_PI;
    double x2 = x * x;
    return 1.0 - x2 / 2.0 * (1.0 - x2 / 12.0 * (1.0 - x2 / 30.0 * (1.0 - x2 / 56.0 * (1.0 - x2 / 90.0))));
}

double pureAbs(double x)
{
    return x < 0.0 ? -x : x;
}

double pureLog2(double x)
{
    if (x <= 1.0)
        return 0.0;
    // Fast integer+mantissa log2 approximation
    int exp = 0;
    double m = x;
    while (m >= 2.0) { m *= 0.5; exp++; }
    double t = (m - 1.0) / (m + 1.0);
    double t2 = t * t;
    double ln_m = 2.0 * t * (1.0 + t2 / 3.0 + t2 * t2 / 5.0);
    return cast(double) exp + ln_m * 1.4426950408889634;
}

void computeFixedResiduals(const(int)* samples, size_t n, uint order, int* res)
{
    for (size_t i = order; i < n; i++)
    {
        int pred = 0;
        if (order == 0)
            pred = 0;
        else if (order == 1)
            pred = samples[i - 1];
        else if (order == 2)
            pred = 2 * samples[i - 1] - samples[i - 2];
        else if (order == 3)
            pred = 3 * samples[i - 1] - 3 * samples[i - 2] + samples[i - 3];
        else
            pred = 4 * samples[i - 1] - 6 * samples[i - 2] + 4 * samples[i - 3] - samples[i - 4];
        res[i - order] = samples[i] - pred;
    }
}

void reconstructFixed(int* samples, size_t n, uint order, const(int)* res)
{
    for (size_t i = order; i < n; i++)
    {
        int pred = 0;
        if (order == 0)
            pred = 0;
        else if (order == 1)
            pred = samples[i - 1];
        else if (order == 2)
            pred = 2 * samples[i - 1] - samples[i - 2];
        else if (order == 3)
            pred = 3 * samples[i - 1] - 3 * samples[i - 2] + samples[i - 3];
        else
            pred = 4 * samples[i - 1] - 6 * samples[i - 2] + 4 * samples[i - 3] - samples[i - 4];
        samples[i] = res[i - order] + pred;
    }
}

void computeAutocorrelation(const(int)* samples, size_t n, uint maxOrder, double* rOut)
{
    enum size_t MAX_BLK = 512;
    double[MAX_BLK] win = void;
    double denom = cast(double)(n - 1);
    enum double TWO_PI = 6.28318530717958647692;

    for (size_t i = 0; i < n; i++)
    {
        // Hann window
        double w = 0.5 * (1.0 - pureCos(TWO_PI * cast(double) i / denom));
        win[i] = cast(double) samples[i] * w;
    }

    for (uint lag = 0; lag <= maxOrder; lag++)
    {
        double acc = 0.0;
        for (size_t i = lag; i < n; i++)
        {
            acc += win[i] * win[i - lag];
        }
        rOut[lag] = acc;
    }
}

void levinsonDurbin(
    const(double)* r,
    uint maxOrder,
    double[MAX_LPC_ORDER][MAX_LPC_ORDER]* coeffsByOrder,
    double* errByOrder
)
{
    double[MAX_LPC_ORDER] a = 0.0;
    double[MAX_LPC_ORDER] aPrev = 0.0;

    if (r[0] <= 1e-12)
    {
        for (uint p = 0; p < maxOrder; p++)
        {
            errByOrder[p] = 0.0;
            for (uint j = 0; j < maxOrder; j++)
                (*coeffsByOrder)[p][j] = 0.0;
        }
        return;
    }

    double err = r[0];
    for (uint order = 1; order <= maxOrder; order++)
    {
        double sum = r[order];
        for (uint j = 0; j < order - 1; j++)
        {
            sum -= aPrev[j] * r[order - 1 - j];
        }
        double k = (err > 1e-12) ? (sum / err) : 0.0;
        if (k > 0.999) k = 0.999;
        if (k < -0.999) k = -0.999;

        a[order - 1] = k;
        for (uint j = 0; j < order - 1; j++)
        {
            a[j] = aPrev[j] - k * aPrev[order - 2 - j];
        }

        err *= (1.0 - k * k);
        if (err < 1e-12)
            err = 1e-12;

        errByOrder[order - 1] = err;
        for (uint j = 0; j < order; j++)
        {
            (*coeffsByOrder)[order - 1][j] = a[j];
            aPrev[j] = a[j];
        }
    }
}

bool quantizeLpcCoeffs(
    const(double)* floatCoeffs,
    uint order,
    uint precision,
    int* qlpCoeffs,
    int* shiftOut
)
{
    double maxAbs = 0.0;
    for (uint i = 0; i < order; i++)
    {
        double v = pureAbs(floatCoeffs[i]);
        if (v > maxAbs)
            maxAbs = v;
    }

    if (maxAbs < 1e-9)
    {
        for (uint i = 0; i < order; i++)
            qlpCoeffs[i] = 0;
        *shiftOut = 0;
        return true;
    }

    int log2Max = cast(int) pureLog2(maxAbs);
    if (maxAbs >= 1.0 && cast(double)(1 << log2Max) <= maxAbs)
        log2Max++;
    else if (maxAbs < 1.0)
        log2Max = 0;

    int maxVal = (1 << (precision - 1)) - 1;
    int minVal = -(1 << (precision - 1));

    int shift = cast(int)(precision - 1) - log2Max;
    if (shift < 0) shift = 0;
    if (shift > 15) shift = 15;

    // Ensure no quantized coefficient overflows [-2^(P-1), 2^(P-1)-1]
    while (shift > 0)
    {
        double scale = cast(double)(1 << shift);
        bool ok = true;
        for (uint i = 0; i < order; i++)
        {
            double s = floatCoeffs[i] * scale;
            long q = cast(long)(s >= 0.0 ? s + 0.5 : s - 0.5);
            if (q > maxVal || q < minVal)
            {
                ok = false;
                break;
            }
        }
        if (ok) break;
        shift--;
    }

    double scale = cast(double)(1 << shift);
    for (uint i = 0; i < order; i++)
    {
        double s = floatCoeffs[i] * scale;
        long q = cast(long)(s >= 0.0 ? s + 0.5 : s - 0.5);
        if (q > maxVal) q = maxVal;
        if (q < minVal) q = minVal;
        qlpCoeffs[i] = cast(int) q;
    }
    *shiftOut = shift;
    return true;
}

void computeLpcResiduals(
    const(int)* samples,
    size_t n,
    uint order,
    const(int)* qlpCoeffs,
    int qlpShift,
    int* res
)
{
    for (size_t i = order; i < n; i++)
    {
        long sum = 0;
        for (uint j = 0; j < order; j++)
        {
            sum += cast(long) qlpCoeffs[j] * cast(long) samples[i - 1 - j];
        }
        int pred = cast(int)(sum >> qlpShift);
        res[i - order] = samples[i] - pred;
    }
}

void reconstructLpc(
    int* samples,
    size_t n,
    uint order,
    const(int)* qlpCoeffs,
    int qlpShift,
    const(int)* res
)
{
    for (size_t i = order; i < n; i++)
    {
        long sum = 0;
        for (uint j = 0; j < order; j++)
        {
            sum += cast(long) qlpCoeffs[j] * cast(long) samples[i - 1 - j];
        }
        int pred = cast(int)(sum >> qlpShift);
        samples[i] = res[i - order] + pred;
    }
}

ulong estimateResidualBits(const(int)* res, size_t count)
{
    if (count == 0)
        return 0;
    ulong absSum = 0;
    for (size_t i = 0; i < count; i++)
    {
        int v = res[i];
        absSum += cast(ulong)(v < 0 ? -v : v);
    }
    double mean = cast(double) absSum / cast(double) count;
    double bitsPerSample = (mean < 0.5) ? 1.5 : (2.3 + pureLog2(mean + 1.0));
    return cast(ulong)(bitsPerSample * cast(double) count);
}

SubframeModel selectBestModel(
    const(int)* samples,
    size_t n,
    uint bps,
    int* bestResOut
)
{
    enum size_t MAX_BLK = 512;
    int[MAX_BLK] tmpRes = void;
    SubframeModel best = SubframeModel.init;
    best.estimatedBits = ulong.max;

    // 1. Evaluate Fixed predictors (orders 0..4)
    for (uint ord = 0; ord <= 4; ord++)
    {
        computeFixedResiduals(samples, n, ord, tmpRes.ptr);
        ulong bits = cast(ulong) ord * bps + estimateResidualBits(tmpRes.ptr, n - ord);
        if (bits < best.estimatedBits)
        {
            best.kind = PredictorKind.Fixed;
            best.order = ord;
            best.qlpPrecision = 0;
            best.qlpShift = 0;
            best.estimatedBits = bits;
            for (size_t i = 0; i < n - ord; i++)
                bestResOut[i] = tmpRes[i];
        }
    }

    // 2. Evaluate Levinson-Durbin LPC predictors (orders 1..MAX_LPC_ORDER)
    double[MAX_LPC_ORDER + 1] r = 0.0;
    double[MAX_LPC_ORDER][MAX_LPC_ORDER] coeffsByOrder = 0.0;
    double[MAX_LPC_ORDER] errByOrder = 0.0;
    computeAutocorrelation(samples, n, MAX_LPC_ORDER, r.ptr);
    levinsonDurbin(r.ptr, MAX_LPC_ORDER, &coeffsByOrder, errByOrder.ptr);

    for (uint ord = 1; ord <= MAX_LPC_ORDER; ord++)
    {
        if (ord >= n)
            break;
        int[MAX_LPC_ORDER] qCoeffs = 0;
        int qShift = 0;
        quantizeLpcCoeffs(coeffsByOrder[ord - 1].ptr, ord, QLP_PRECISION, qCoeffs.ptr, &qShift);
        computeLpcResiduals(samples, n, ord, qCoeffs.ptr, qShift, tmpRes.ptr);

        ulong headerBits = cast(ulong) ord * (bps + QLP_PRECISION) + 9;
        ulong bits = headerBits + estimateResidualBits(tmpRes.ptr, n - ord);
        if (bits < best.estimatedBits)
        {
            best.kind = PredictorKind.Lpc;
            best.order = ord;
            best.qlpPrecision = QLP_PRECISION;
            best.qlpShift = qShift;
            best.estimatedBits = bits;
            for (uint j = 0; j < ord; j++)
                best.qlpCoeffs[j] = qCoeffs[j];
            for (size_t i = 0; i < n - ord; i++)
                bestResOut[i] = tmpRes[i];
        }
    }

    return best;
}
