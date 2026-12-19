module geo_mcc;
import fraud_types;

struct MccProfile
{
    float base_risk;
    float cnp_mult;
    float vel_sensitivity;
}

fn MccProfile get_mcc_profile(ushort mcc) @inline
{
    // Realistic risk tiers across 32 MCC categories:
    // 0..7: low-risk everyday retail (grocery, transit, utility, pharmacy)
    // 8..15: general dining/apparel/travel
    // 16..23: elevated electronics/jewelry/cross-border e-com
    // 24..31: high-risk MCCs (crypto, wire transfer, quasi-cash, gaming, gift cards)
    int tier = (int)(mcc & 31) >> 3;
    switch (tier)
    {
        case 0: return { 0.08f, 1.05f, 0.70f };
        case 1: return { 0.18f, 1.20f, 0.95f };
        case 2: return { 0.42f, 1.45f, 1.25f };
        default: return { 0.78f, 1.75f, 1.65f };
    }
}

fn float cos_approx(float x) @inline
{
    float x2 = x * x;
    return 1.0f - 0.5f * x2 + (1.0f / 24.0f) * x2 * x2;
}

fn float sqrt_fast(float v) @inline
{
    if (v <= 0.0f) return 0.0f;
    float x = v;
    for (int i = 0; i < 6; i++)
    {
        x = 0.5f * (x + v / x);
    }
    return x;
}

fn float compute_geo_speed_kmh(float lat1, float lon1, float lat2, float lon2, uint dt_sec)
{
    const float DEG_TO_RAD = 0.017453292519943295f;
    const float EARTH_R_KM = 6371.0f;
    float p1 = lat1 * DEG_TO_RAD;
    float p2 = lat2 * DEG_TO_RAD;
    float dlat = p2 - p1;
    float dlon = (lon2 - lon1) * DEG_TO_RAD;
    float cos_mid = cos_approx(0.5f * (p1 + p2));
    float dx = dlon * cos_mid;
    float dist_km = EARTH_R_KM * sqrt_fast(dlat * dlat + dx * dx);
    if (dist_km < 5.0f) return 0.0f;
    float dt_hr = (dt_sec > 30) ? ((float)dt_sec / 3600.0f) : (30.0f / 3600.0f);
    return dist_km / dt_hr;
}
