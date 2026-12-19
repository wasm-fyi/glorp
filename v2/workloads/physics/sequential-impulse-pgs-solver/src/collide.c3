module collide;
import math3d;
import body;

const int MAX_CONTACTS = 512;
const int WARM_CACHE_SIZE = 1024; // power of 2
const int WARM_CACHE_MASK = 1023;
const int MAX_PAIRS = 512;

struct ContactPoint
{
    int body_a;      // -1 for static ground plane
    int body_b;
    Vec4 pos;        // World-space contact point
    Vec4 normal;     // Points from A to B
    float depth;     // Penetration depth (> 0 means overlapping)
    uint feature_id; // Persistent geometric feature ID for warm-starting
    int cache_slot;  // Slot in WarmCache
}

struct WarmEntry
{
    ulong key;       // (body_a, body_b, feature_id)
    float lambda_n;
    float lambda_t1;
    float lambda_t2;
    uint stamp;
}

struct BroadPair
{
    int a;
    int b;
}

struct CollisionSystem
{
    ContactPoint[MAX_CONTACTS] contacts;
    int contact_count;

    WarmEntry[WARM_CACHE_SIZE] cache;
    uint frame_stamp;

    int[body::MAX_BODIES] sap_order;
    BroadPair[MAX_PAIRS] pairs;
    int pair_count;
}

fn void collision_reset(CollisionSystem* cs)
{
    cs.contact_count = 0;
    cs.pair_count = 0;
    cs.frame_stamp = 1;
    for (int i = 0; i < WARM_CACHE_SIZE; i++)
    {
        cs.cache[i].key = 0;
        cs.cache[i].lambda_n = 0.0f;
        cs.cache[i].lambda_t1 = 0.0f;
        cs.cache[i].lambda_t2 = 0.0f;
        cs.cache[i].stamp = 0;
    }
}

fn ulong make_contact_key(int a, int b, uint fid) @inline
{
    ulong ua = (ulong)(uint)(a + 1);
    ulong ub = (ulong)(uint)(b + 1);
    return (ua << 48) | (ub << 32) | (ulong)fid | 1;
}

fn int warm_cache_lookup(CollisionSystem* cs, int a, int b, uint fid)
{
    ulong key = make_contact_key(a, b, fid);
    uint h = (uint)(math3d::mix64(key) & WARM_CACHE_MASK);
    int empty_slot = -1;
    int stale_slot = -1;

    for (int probe = 0; probe < 16; probe++)
    {
        int idx = (int)((h + (uint)probe) & WARM_CACHE_MASK);
        if (cs.cache[idx].key == key)
        {
            cs.cache[idx].stamp = cs.frame_stamp;
            return idx;
        }
        if (cs.cache[idx].key == 0 && empty_slot < 0)
        {
            empty_slot = idx;
            break;
        }
        if (cs.cache[idx].stamp + 2 < cs.frame_stamp && stale_slot < 0)
        {
            stale_slot = idx;
        }
    }

    int slot = empty_slot >= 0 ? empty_slot : (stale_slot >= 0 ? stale_slot : (int)h);
    cs.cache[slot].key = key;
    cs.cache[slot].lambda_n = 0.0f;
    cs.cache[slot].lambda_t1 = 0.0f;
    cs.cache[slot].lambda_t2 = 0.0f;
    cs.cache[slot].stamp = cs.frame_stamp;
    return slot;
}

fn void add_contact(CollisionSystem* cs, int a, int b, Vec4 pos, Vec4 normal, float depth, uint fid)
{
    if (cs.contact_count >= MAX_CONTACTS) return;
    int slot = warm_cache_lookup(cs, a, b, fid);
    int c = cs.contact_count++;
    cs.contacts[c].body_a = a;
    cs.contacts[c].body_b = b;
    cs.contacts[c].pos = pos;
    cs.contacts[c].normal = normal;
    cs.contacts[c].depth = depth;
    cs.contacts[c].feature_id = fid;
    cs.contacts[c].cache_slot = slot;
}

// Sweep-and-Prune on X-axis AABB intervals
fn void broadphase_sap(CollisionSystem* cs, BodyWorld* w)
{
    int n = w.count;
    for (int i = 0; i < n; i++) cs.sap_order[i] = i;

    // Insertion sort by aabb.min.x (near O(N) on coherent physics frames)
    for (int i = 1; i < n; i++)
    {
        int key_idx = cs.sap_order[i];
        float key_x = w.aabb[key_idx].min[0];
        int j = i - 1;
        while (j >= 0 && w.aabb[cs.sap_order[j]].min[0] > key_x)
        {
            cs.sap_order[j + 1] = cs.sap_order[j];
            j--;
        }
        cs.sap_order[j + 1] = key_idx;
    }

    cs.pair_count = 0;
    for (int i = 0; i < n; i++)
    {
        int a = cs.sap_order[i];
        Aabb ba = w.aabb[a];
        for (int j = i + 1; j < n; j++)
        {
            int b = cs.sap_order[j];
            Aabb bb = w.aabb[b];
            if (bb.min[0] > ba.max[0]) break;
            // Skip static-static pairs
            if (w.inv_mass[a] == 0.0f && w.inv_mass[b] == 0.0f) continue;
            // Y and Z overlap check
            if (ba.max[1] < bb.min[1] || ba.min[1] > bb.max[1]) continue;
            if (ba.max[2] < bb.min[2] || ba.min[2] > bb.max[2]) continue;

            if (cs.pair_count < MAX_PAIRS)
            {
                int lo = a < b ? a : b;
                int hi = a < b ? b : a;
                cs.pairs[cs.pair_count].a = lo;
                cs.pairs[cs.pair_count].b = hi;
                cs.pair_count++;
            }
        }
    }
}

// Box vs Static Ground Plane (y = 0)
fn void collide_box_ground(CollisionSystem* cs, BodyWorld* w, int b)
{
    if (w.inv_mass[b] <= 0.0f) return;
    if (w.aabb[b].min[1] > 0.01f) return;

    Vec4 pos = w.pos[b];
    Mat3 r = w.rot[b];
    Vec4 h = w.half_extents[b];
    Vec4 n = math3d::vec3(0.0f, 1.0f, 0.0f);

    Vec4 ax = math3d::vec4_scale(r.c0, h[0]);
    Vec4 ay = math3d::vec4_scale(r.c1, h[1]);
    Vec4 az = math3d::vec4_scale(r.c2, h[2]);

    // Check all 8 box corners; keep deepest 4
    Vec4[8] pts;
    float[8] depths;
    uint[8] fids;
    int hit = 0;

    for (int corner = 0; corner < 8; corner++)
    {
        float sgn_x = (corner & 1) != 0 ? 1.0f : -1.0f;
        float sgn_y = (corner & 2) != 0 ? 1.0f : -1.0f;
        float sgn_z = (corner & 4) != 0 ? 1.0f : -1.0f;
        Vec4 p = pos + math3d::vec4_scale(ax, sgn_x) + math3d::vec4_scale(ay, sgn_y) + math3d::vec4_scale(az, sgn_z);
        float depth = -p[1];
        if (depth > -0.005f)
        {
            pts[hit] = math3d::vec3(p[0], 0.0f, p[2]);
            depths[hit] = depth > 0.0f ? depth : 0.0f;
            fids[hit] = 0x1000u + (uint)corner;
            hit++;
        }
    }

    // If more than 4 corners hit, select the 4 deepest
    if (hit > 4)
    {
        for (int i = 0; i < 4; i++)
        {
            int best = i;
            for (int j = i + 1; j < hit; j++)
            {
                if (depths[j] > depths[best]) best = j;
            }
            if (best != i)
            {
                Vec4 tp = pts[i]; pts[i] = pts[best]; pts[best] = tp;
                float td = depths[i]; depths[i] = depths[best]; depths[best] = td;
                uint tf = fids[i]; fids[i] = fids[best]; fids[best] = tf;
            }
        }
        hit = 4;
    }

    for (int i = 0; i < hit; i++)
    {
        add_contact(cs, -1, b, pts[i], n, depths[i], fids[i]);
    }
}

struct ClipVert
{
    Vec4 p;
    uint fid;
}

// Clip polygon against plane dot(p, normal) <= offset
fn int clip_poly_plane(ClipVert* in_verts, int in_count, ClipVert* out_verts, Vec4 plane_n, float plane_d, uint clip_id)
{
    if (in_count <= 0) return 0;
    int out_count = 0;
    ClipVert prev = in_verts[in_count - 1];
    float prev_d = math3d::vec3_dot(prev.p, plane_n) - plane_d;

    for (int i = 0; i < in_count; i++)
    {
        ClipVert cur = in_verts[i];
        float cur_d = math3d::vec3_dot(cur.p, plane_n) - plane_d;

        bool prev_in = prev_d <= 0.0f;
        bool cur_in  = cur_d <= 0.0f;

        if (prev_in != cur_in)
        {
            float denom = prev_d - cur_d;
            float t = math3d::f32_abs(denom) > 1e-8f ? prev_d / denom : 0.0f;
            t = math3d::f32_clamp(t, 0.0f, 1.0f);
            if (out_count < 16)
            {
                out_verts[out_count].p = prev.p + math3d::vec4_scale(cur.p - prev.p, t);
                out_verts[out_count].fid = (prev.fid * 31u + clip_id) ^ (cur.fid * 17u);
                out_count++;
            }
        }
        if (cur_in && out_count < 16)
        {
            out_verts[out_count] = cur;
            out_count++;
        }

        prev = cur;
        prev_d = cur_d;
    }
    return out_count;
}

fn float box_proj_radius(Mat3* r, Vec4 h, Vec4 axis) @inline
{
    return math3d::f32_abs(math3d::vec3_dot(r.c0, axis)) * h[0]
         + math3d::f32_abs(math3d::vec3_dot(r.c1, axis)) * h[1]
         + math3d::f32_abs(math3d::vec3_dot(r.c2, axis)) * h[2];
}

// Compute closest points on two 3D line segments (for edge-edge SAT contacts)
fn Vec4 closest_point_edges(Vec4 p1, Vec4 d1, float len1, Vec4 p2, Vec4 d2, float len2)
{
    Vec4 r = p1 - p2;
    float a = math3d::vec3_dot(d1, d1);
    float e = math3d::vec3_dot(d2, d2);
    float f = math3d::vec3_dot(d2, r);
    float b = math3d::vec3_dot(d1, d2);
    float c = math3d::vec3_dot(d1, r);
    float denom = a * e - b * b;

    float s = 0.0f;
    if (math3d::f32_abs(denom) > 1e-7f)
    {
        s = math3d::f32_clamp((b * f - c * e) / denom, -len1, len1);
    }
    float t = math3d::f32_clamp((b * s + f) / (e + 1e-8f), -len2, len2);
    s = math3d::f32_clamp((b * t - c) / (a + 1e-8f), -len1, len1);

    Vec4 c1 = p1 + math3d::vec4_scale(d1, s);
    Vec4 c2 = p2 + math3d::vec4_scale(d2, t);
    return math3d::vec4_scale(c1 + c2, 0.5f);
}

// Full 3D Box-Box SAT + Sutherland-Hodgman face clipping manifold generation
fn void collide_box_box(CollisionSystem* cs, BodyWorld* w, int a, int b)
{
    Vec4 pa = w.pos[a];
    Vec4 pb = w.pos[b];
    Mat3 ra = w.rot[a];
    Mat3 rb = w.rot[b];
    Vec4 ha = w.half_extents[a];
    Vec4 hb = w.half_extents[b];
    Vec4 delta = pb - pa;

    float best_pen = 1e30f;
    int best_axis_id = -1;
    Vec4 best_normal = math3d::vec3(0.0f, 1.0f, 0.0f);

    // 1) Test 3 face axes of A (ids 0..2)
    for (int i = 0; i < 3; i++)
    {
        Vec4 axis = math3d::mat3_col(&ra, i);
        float dist = math3d::f32_abs(math3d::vec3_dot(delta, axis));
        float pen = math3d::vec_lane(ha, i) + box_proj_radius(&rb, hb, axis) - dist;
        if (pen <= 0.0f) return;
        if (pen < best_pen)
        {
            best_pen = pen;
            best_axis_id = i;
            best_normal = math3d::vec3_dot(delta, axis) < 0.0f ? -axis : axis;
        }
    }

    // 2) Test 3 face axes of B (ids 3..5)
    for (int i = 0; i < 3; i++)
    {
        Vec4 axis = math3d::mat3_col(&rb, i);
        float dist = math3d::f32_abs(math3d::vec3_dot(delta, axis));
        float pen = box_proj_radius(&ra, ha, axis) + math3d::vec_lane(hb, i) - dist;
        if (pen <= 0.0f) return;
        // Slight bias (0.995) towards face contacts for stability
        if (pen < best_pen * 0.995f)
        {
            best_pen = pen;
            best_axis_id = 3 + i;
            best_normal = math3d::vec3_dot(delta, axis) < 0.0f ? -axis : axis;
        }
    }

    // 3) Test 9 edge-edge cross axes (ids 6..14)
    for (int i = 0; i < 3; i++)
    {
        Vec4 ea = math3d::mat3_col(&ra, i);
        for (int j = 0; j < 3; j++)
        {
            Vec4 eb = math3d::mat3_col(&rb, j);
            Vec4 cross = math3d::vec3_cross(ea, eb);
            float l2 = math3d::vec3_len_sq(cross);
            if (l2 < 1e-6f) continue;
            Vec4 axis = math3d::vec4_scale(cross, 1.0f / math3d::f32_sqrt(l2));
            float dist = math3d::f32_abs(math3d::vec3_dot(delta, axis));
            float pen = box_proj_radius(&ra, ha, axis) + box_proj_radius(&rb, hb, axis) - dist;
            if (pen <= 0.0f) return;
            // Bias slightly against edge-edge when a face axis is nearly equal
            if (pen < best_pen * 0.95f)
            {
                best_pen = pen;
                best_axis_id = 6 + i * 3 + j;
                best_normal = math3d::vec3_dot(delta, axis) < 0.0f ? -axis : axis;
            }
        }
    }

    if (best_axis_id < 0) return;

    // Edge-edge contact
    if (best_axis_id >= 6)
    {
        int ei = (best_axis_id - 6) / 3;
        int ej = (best_axis_id - 6) % 3;

        Vec4 pt_a = pa;
        for (int k = 0; k < 3; k++)
        {
            if (k == ei) continue;
            Vec4 col = math3d::mat3_col(&ra, k);
            float s = math3d::vec3_dot(col, best_normal) >= 0.0f ? 1.0f : -1.0f;
            pt_a = pt_a + math3d::vec4_scale(col, s * math3d::vec_lane(ha, k));
        }

        Vec4 pt_b = pb;
        for (int k = 0; k < 3; k++)
        {
            if (k == ej) continue;
            Vec4 col = math3d::mat3_col(&rb, k);
            float s = math3d::vec3_dot(col, best_normal) <= 0.0f ? 1.0f : -1.0f;
            pt_b = pt_b + math3d::vec4_scale(col, s * math3d::vec_lane(hb, k));
        }

        Vec4 c_pos = closest_point_edges(
            pt_a, math3d::mat3_col(&ra, ei), math3d::vec_lane(ha, ei),
            pt_b, math3d::mat3_col(&rb, ej), math3d::vec_lane(hb, ej)
        );
        add_contact(cs, a, b, c_pos, best_normal, best_pen, 0x3000u + (uint)best_axis_id);
        return;
    }

    // Face-face manifold via Sutherland-Hodgman polygon clipping
    bool ref_is_a = best_axis_id < 3;
    int ref_axis_idx = ref_is_a ? best_axis_id : (best_axis_id - 3);
    Vec4 ref_pos = ref_is_a ? pa : pb;
    Mat3 ref_rot = ref_is_a ? ra : rb;
    Vec4 ref_h   = ref_is_a ? ha : hb;
    Vec4 inc_pos = ref_is_a ? pb : pa;
    Mat3 inc_rot = ref_is_a ? rb : ra;
    Vec4 inc_h   = ref_is_a ? hb : ha;

    // Reference face outward normal points from ref -> inc
    Vec4 ref_n = ref_is_a ? best_normal : -best_normal;

    // Pick most anti-parallel face on incident box
    int inc_axis_idx = 0;
    float min_dot = 1e30f;
    float inc_sign = 1.0f;
    for (int i = 0; i < 3; i++)
    {
        float d = math3d::vec3_dot(math3d::mat3_col(&inc_rot, i), ref_n);
        if (d < min_dot) { min_dot = d; inc_axis_idx = i; inc_sign = 1.0f; }
        if (-d < min_dot) { min_dot = -d; inc_axis_idx = i; inc_sign = -1.0f; }
    }

    int iu = (inc_axis_idx + 1) % 3;
    int iv = (inc_axis_idx + 2) % 3;
    Vec4 inc_c = inc_pos + math3d::vec4_scale(math3d::mat3_col(&inc_rot, inc_axis_idx), inc_sign * math3d::vec_lane(inc_h, inc_axis_idx));
    Vec4 inc_u = math3d::vec4_scale(math3d::mat3_col(&inc_rot, iu), math3d::vec_lane(inc_h, iu));
    Vec4 inc_v = math3d::vec4_scale(math3d::mat3_col(&inc_rot, iv), math3d::vec_lane(inc_h, iv));

    ClipVert[16] buf0;
    ClipVert[16] buf1;
    uint base_fid = ((uint)best_axis_id << 8) | ((uint)inc_axis_idx << 4);
    buf0[0].p = inc_c - inc_u - inc_v; buf0[0].fid = base_fid | 0u;
    buf0[1].p = inc_c + inc_u - inc_v; buf0[1].fid = base_fid | 1u;
    buf0[2].p = inc_c + inc_u + inc_v; buf0[2].fid = base_fid | 2u;
    buf0[3].p = inc_c - inc_u + inc_v; buf0[3].fid = base_fid | 3u;
    int count = 4;

    // Clip incident quad against the 4 side planes of the reference face
    int ru = (ref_axis_idx + 1) % 3;
    int rv = (ref_axis_idx + 2) % 3;
    Vec4 side_u = math3d::mat3_col(&ref_rot, ru);
    Vec4 side_v = math3d::mat3_col(&ref_rot, rv);
    float hu = math3d::vec_lane(ref_h, ru);
    float hv = math3d::vec_lane(ref_h, rv);

    count = clip_poly_plane(&buf0[0], count, &buf1[0],  side_u,  math3d::vec3_dot(ref_pos, side_u) + hu, 1u);
    count = clip_poly_plane(&buf1[0], count, &buf0[0], -side_u, -math3d::vec3_dot(ref_pos, side_u) + hu, 2u);
    count = clip_poly_plane(&buf0[0], count, &buf1[0],  side_v,  math3d::vec3_dot(ref_pos, side_v) + hv, 3u);
    count = clip_poly_plane(&buf1[0], count, &buf0[0], -side_v, -math3d::vec3_dot(ref_pos, side_v) + hv, 4u);

    float ref_face_d = math3d::vec3_dot(ref_pos, ref_n) + math3d::vec_lane(ref_h, ref_axis_idx);

    // Collect penetrating clipped points
    ClipVert[16] kept;
    float[16] kept_d;
    int kept_n = 0;
    for (int i = 0; i < count; i++)
    {
        float sep = math3d::vec3_dot(buf0[i].p, ref_n) - ref_face_d;
        if (sep <= 0.005f)
        {
            kept[kept_n] = buf0[i];
            kept_d[kept_n] = sep < 0.0f ? -sep : 0.0f;
            kept_n++;
        }
    }

    // Reduce to at most 4 deepest contact points
    if (kept_n > 4)
    {
        for (int i = 0; i < 4; i++)
        {
            int best = i;
            for (int j = i + 1; j < kept_n; j++)
            {
                if (kept_d[j] > kept_d[best]) best = j;
            }
            if (best != i)
            {
                ClipVert tv = kept[i]; kept[i] = kept[best]; kept[best] = tv;
                float td = kept_d[i]; kept_d[i] = kept_d[best]; kept_d[best] = td;
            }
        }
        kept_n = 4;
    }

    for (int i = 0; i < kept_n; i++)
    {
        add_contact(cs, a, b, kept[i].p, best_normal, kept_d[i], 0x2000u + (kept[i].fid & 0xFFFFu));
    }
}

fn void collision_detect_all(CollisionSystem* cs, BodyWorld* w)
{
    cs.frame_stamp++;
    cs.contact_count = 0;

    // 1. Dynamic boxes vs ground plane
    for (int i = 0; i < w.count; i++)
    {
        collide_box_ground(cs, w, i);
    }

    // 2. Broadphase SAP + narrowphase box-box SAT
    broadphase_sap(cs, w);
    for (int p = 0; p < cs.pair_count; p++)
    {
        collide_box_box(cs, w, cs.pairs[p].a, cs.pairs[p].b);
    }
}
