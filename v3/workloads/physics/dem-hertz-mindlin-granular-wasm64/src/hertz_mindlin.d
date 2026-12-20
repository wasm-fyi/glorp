module hertz_mindlin;

import core.simd;
import vec3;
import tangential_map;

@nogc nothrow:

struct GrainMaterial {
    float youngModulus;   // E (Pa)
    float poisson;        // nu
    float restitution;    // e in (0, 1]
    float frictionStatic; // mu_s
    float frictionRoll;   // mu_r
    float density;        // kg/m^3
    float betaDamp;       // ln(e) / sqrt(ln(e)^2 + pi^2)
    float shearModulus;   // G = E / (2 * (1 + nu))
}

// 3 granular material types: 0 = Silica Sand, 1 = Crushed Gravel, 2 = Pharmaceutical Pellet
__gshared GrainMaterial[3] gMaterials = [
    // Silica Sand
    GrainMaterial(2.4e7f, 0.25f, 0.65f, 0.52f, 0.08f, 2650.0f, -0.13567f, 9.6e6f),
    // Crushed Gravel
    GrainMaterial(4.5e7f, 0.22f, 0.52f, 0.66f, 0.14f, 2780.0f, -0.20366f, 1.84426e7f),
    // Pharmaceutical Pellet (smooth polymer-coated)
    GrainMaterial(1.4e7f, 0.34f, 0.80f, 0.26f, 0.03f, 1380.0f, -0.07084f, 5.22388e6f)
];

// Evaluates nonlinear Hertz-Mindlin normal & tangential forces + rolling resistance
// between a grain i and a partner (either grain j or wall surface with invMass=0).
// Returns normal force magnitude for diagnostics.
float resolveHertzMindlinPair(
    size_t i,
    ulong contactKey,
    uint step,
    float dt,
    float4 pA, float4 vA, float4 wA, float rA, float mA, ubyte matA,
    float4 pB, float4 vB, float4 wB, float rB, float mB, ubyte matB,
    bool bIsWall,
    float4 wallNormal,
    float wallPenetration,
    ref float4 forceA,
    ref float4 torqueA,
    ref float4 forceB,
    ref float4 torqueB,
    TangentialMap* tmap
) {
    float4 n;
    float deltaN;

    if (bIsWall) {
        // wallNormal points INTO the domain (from wall toward grain A)
        n = wallNormal;
        deltaN = wallPenetration;
    } else {
        float4 diff = pA - pB;
        float distSq = lenSq3(diff);
        float sumR = rA + rB;
        if (distSq >= sumR * sumR || distSq < 1e-16f) {
            return 0.0f;
        }
        float dist = sqrtf32(distSq);
        deltaN = sumR - dist;
        n = diff * splat4(1.0f / dist);
    }

    if (deltaN <= 0.0f) return 0.0f;

    const GrainMaterial* m0 = &gMaterials[matA];
    const GrainMaterial* m1 = &gMaterials[matB];

    // Effective radius, mass, Young's modulus, and shear modulus
    float rEff = bIsWall ? rA : ((rA * rB) / (rA + rB));
    float mEff = bIsWall ? mA : ((mA * mB) / (mA + mB));

    float invE = (1.0f - m0.poisson * m0.poisson) / m0.youngModulus +
                 (1.0f - m1.poisson * m1.poisson) / m1.youngModulus;
    float eEff = 1.0f / invE;

    float invG = (2.0f - m0.poisson) / m0.shearModulus +
                 (2.0f - m1.poisson) / m1.shearModulus;
    float gEff = 1.0f / invG;

    float beta = 0.5f * (m0.betaDamp + m1.betaDamp);
    float muS = 0.5f * (m0.frictionStatic + m1.frictionStatic);
    float muR = 0.5f * (m0.frictionRoll + m1.frictionRoll);

    float sqrtRD = sqrtf32(rEff * deltaN);
    // Hertz normal stiffness & nonlinear normal force: Fn_el = (4/3) * E* * sqrt(R*) * deltaN^(3/2)
    float sN = 2.0f * eEff * sqrtRD;
    float kN = (2.0f / 3.0f) * sN; // = (4/3) * E* * sqrt(R* * deltaN)
    float fnEl = kN * deltaN;

    // Contact point radii relative to centers
    float armA = rA - 0.5f * deltaN;
    float armB = bIsWall ? 0.0f : (rB - 0.5f * deltaN);
    float4 rVecA = n * splat4(-armA);
    float4 rVecB = n * splat4(armB);

    // Relative velocity at contact point: v_rel = (vA + wA x rA) - (vB + wB x rB)
    float4 vContactA = vA + cross3(wA, rVecA);
    float4 vContactB = bIsWall ? make4(0.0f, 0.0f, 0.0f) : (vB + cross3(wB, rVecB));
    float4 vRel = vContactA - vContactB;

    float vn = dot3(vRel, n);
    // Tsuji normal viscous damping: gammaN = -2 * sqrt(5/6) * beta * sqrt(S_n * mEff)
    // Note: beta <= 0, so -2 * sqrt(5/6) * beta >= 0
    enum float SQRT_5_6 = 0.91287093f;
    float gammaN = -2.0f * SQRT_5_6 * beta * sqrtf32(sN * mEff);
    float fn = fnEl - gammaN * vn;
    if (fn < 0.0f) fn = 0.0f;

    float4 fNormal = n * splat4(fn);

    // Tangential Mindlin shear spring + Coulomb friction cap
    float4 vTang = vRel - n * splat4(vn);
    float4 fTang = make4(0.0f, 0.0f, 0.0f);

    size_t slot = acquireContactSlot(tmap, contactKey, step);
    if (slot < TMAP_CAP) {
        float4 deltaT = tmap.disp[slot];
        // Rotate/project previous tangential displacement onto current tangent plane
        deltaT = deltaT - n * splat4(dot3(deltaT, n));
        deltaT = deltaT + vTang * splat4(dt);

        float sT = 8.0f * gEff * sqrtRD;
        float gammaT = -2.0f * SQRT_5_6 * beta * sqrtf32(sT * mEff);

        fTang = deltaT * splat4(-sT) - vTang * splat4(gammaT);
        float ftMagSq = lenSq3(fTang);
        float maxFt = muS * fn;

        if (ftMagSq > maxFt * maxFt && ftMagSq > 1e-18f) {
            float ftMag = sqrtf32(ftMagSq);
            float scale = maxFt / ftMag;
            fTang = fTang * splat4(scale);
            // Clamp stored tangential spring displacement to stay on Coulomb yield surface
            if (sT > 1e-6f) {
                deltaT = fTang * splat4(-1.0f / sT);
            }
        }
        tmap.disp[slot] = deltaT;
    }

    float4 fTotal = fNormal + fTang;
    forceA += fTotal;
    torqueA += cross3(rVecA, fTang);

    // Rolling resistance torque opposing relative angular velocity
    float4 relW = bIsWall ? wA : (wA - wB);
    float relWSq = lenSq3(relW);
    if (relWSq > 1e-12f && fn > 0.0f) {
        float relWLen = sqrtf32(relWSq);
        float4 rollTau = relW * splat4(-(muR * fn * rEff) / relWLen);
        torqueA += rollTau;
        if (!bIsWall) {
            torqueB -= rollTau;
        }
    }

    if (!bIsWall) {
        forceB -= fTotal;
        torqueB -= cross3(rVecB, fTang);
    }

    return fn;
}
