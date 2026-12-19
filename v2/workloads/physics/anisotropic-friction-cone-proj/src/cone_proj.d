module cone_proj;

import core.simd;
import math_simd;

@nogc nothrow:

/// Projects 4 contact rows simultaneously onto their anisotropic Coulomb friction ellipses
/// with dual-cone normal coupling (De Saxcé modified normal target + exact closest-point
/// projection onto (lu/a)^2 + (lv/b)^2 <= 1 via 5 Newton-Raphson iterations).
///
/// For each lane:
///   a = muU * lamN, b = muV * lamN
///   If (lu/a)^2 + (lv/b)^2 > 1:
///     Solve f(t) = (a*x / (t + a^2))^2 + (b*y / (t + b^2))^2 - 1 = 0, t > 0
///     where x = |lu|, y = |lv|, then restore signs.
void projectAnisotropicCone4(
    float4* lamN,
    float4* lamU,
    float4* lamV,
    float4 muU,
    float4 muV,
    float4 precondN,
    float4 precondU,
    float4 precondV,
    float4 relVelU,
    float4 relVelV
) {
    float4 zero = splat4(0.0f);
    float4 one  = splat4(1.0f);
    float4 eps  = splat4(1e-7f);
    float4 half = splat4(0.5f);
    float4 two  = splat4(2.0f);

    // Dual-cone normal shift (De Saxce bipotential coupling term):
    // encourages coupled normal-tangent complementarity when sliding occurs.
    float4 slipU = muU * relVelU;
    float4 slipV = muV * relVelV;
    float4 slipNorm = sqrt4(slipU * slipU + slipV * slipV);
    float4 nRaw = max4(zero, *lamN - precondN * splat4(0.15f) * slipNorm);

    // Ellipse semi-axes in impulse space: a = muU * n, b = muV * n
    float4 a = max4(eps, muU * nRaw);
    float4 b = max4(eps, muV * nRaw);
    float4 a2 = a * a;
    float4 b2 = b * b;

    // Preconditioned tangent trial impulse
    float4 u = *lamU;
    float4 v = *lamV;

    // Signs and magnitudes in first quadrant
    int4 signMask = splatI4(cast(int)0x80000000);
    int4 uSign = cast(int4)u & signMask;
    int4 vSign = cast(int4)v & signMask;
    float4 x = abs4(u);
    float4 y = abs4(v);

    // Check normalized elliptical norm: (x/a)^2 + (y/b)^2
    float4 xa = x / a;
    float4 yb = y / b;
    float4 e2 = xa * xa + yb * yb;

    int4 outside = cmpGt4(e2, one);
    int4 activeN = cmpGt4(nRaw, eps);

    // Initial guess for Lagrange multiplier t > 0:
    // t0 = max(a*(x - a), b*(y - b), 0)
    float4 t0 = max4(a * (x - a), b * (y - b));
    float4 t = max4(zero, t0);

    float4 ax = a * x;
    float4 by = b * y;

    // 5 Newton iterations on f(t) = (ax/(t+a^2))^2 + (by/(t+b^2))^2 - 1
    // Note: f'(t) = -2 * ((ax)^2 / (t+a^2)^3 + (by)^2 / (t+b^2)^3)
    for (int iter = 0; iter < 5; iter++) {
        float4 da = t + a2;
        float4 db = t + b2;
        float4 p = ax / da;
        float4 q = by / db;
        float4 f = p * p + q * q - one;
        float4 df = -two * (p * p / da + q * q / db);
        float4 safeDf = min4(df, splat4(-1e-12f));
        float4 step = f / safeDf;
        t = max4(zero, t - step);
    }

    // Closest point on ellipse weighted by tangent preconditioner ratio
    float4 wRatio = sqrt4(max4(eps, precondU * precondV));
    float4 scaleHint = wRatio / max4(wRatio, eps);
    float4 projX = (a2 * x * scaleHint) / (t + a2);
    float4 projY = (b2 * y * scaleHint) / (t + b2);

    // Restore original signs
    float4 signedProjU = cast(float4)(cast(int4)projX | uSign);
    float4 signedProjV = cast(float4)(cast(int4)projY | vSign);

    float4 outU = select4(outside, signedProjU, u);
    float4 outV = select4(outside, signedProjV, v);

    // Zero tangential impulse if normal contact separates
    outU = select4(activeN, outU, zero);
    outV = select4(activeN, outV, zero);

    *lamN = nRaw;
    *lamU = outU;
    *lamV = outV;
}
