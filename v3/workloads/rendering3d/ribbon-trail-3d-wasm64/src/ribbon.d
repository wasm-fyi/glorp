module ribbon;

import math3d;

extern(C) @nogc nothrow:

enum uint RING_CAP = 32;
enum uint MAX_RIBBON_SEGS = 128;
enum uint MAX_RIBBON_VERTS = (MAX_RIBBON_SEGS + 1) * 2;

struct TrailNode {
    Vec3 pos;
    double width;
    double age;
}

struct SplineRingBuffer {
    TrailNode[RING_CAP] nodes;
    uint head;
    uint count;
}

void ring_reset(ref SplineRingBuffer rb) {
    rb.head = 0;
    rb.count = 0;
}

void ring_push(ref SplineRingBuffer rb, Vec3 pos, double width, double age) {
    uint slot = (rb.head + rb.count) % RING_CAP;
    if (rb.count < RING_CAP) {
        rb.nodes[slot] = TrailNode(pos, width, age);
        rb.count++;
    } else {
        rb.nodes[rb.head] = TrailNode(pos, width, age);
        rb.head = (rb.head + 1) % RING_CAP;
    }
}

TrailNode ring_get(ref const SplineRingBuffer rb, uint logical_idx) {
    uint phys = (rb.head + logical_idx) % RING_CAP;
    return rb.nodes[phys];
}

struct RibbonVertex {
    Vec3 pos;
    Vec3 normal;
    double u;
    double v;
}

struct RibbonMesh {
    RibbonVertex[MAX_RIBBON_VERTS] verts;
    uint num_verts;
    uint num_tris;
    double arc_length;
    double surface_area;
    double min_frame_dot;
}

void build_ribbon_strip(
    ref const SplineRingBuffer rb,
    uint subdiv_per_seg,
    bool camera_facing,
    Vec3 cam_pos,
    ref RibbonMesh mesh
) {
    mesh.num_verts = 0;
    mesh.num_tris = 0;
    mesh.arc_length = 0.0;
    mesh.surface_area = 0.0;
    mesh.min_frame_dot = 1.0;

    if (rb.count < 2) return;

    uint n_ctrl = rb.count;
    uint total_samples = (n_ctrl - 1) * subdiv_per_seg + 1;
    if (total_samples > MAX_RIBBON_SEGS + 1) {
        total_samples = MAX_RIBBON_SEGS + 1;
    }

    Vec3 prev_pos = Vec3(0.0, 0.0, 0.0);
    Frame prev_frame;
    bool has_prev = false;

    for (uint s = 0; s < total_samples; s++) {
        double u_global = cast(double)s / cast(double)(total_samples - 1);
        double f_seg = u_global * cast(double)(n_ctrl - 1);
        uint i1 = cast(uint)f_seg;
        if (i1 >= n_ctrl - 1) i1 = n_ctrl - 2;
        double local_t = f_seg - cast(double)i1;

        uint i0 = i1 > 0 ? i1 - 1 : 0;
        uint i2 = i1 + 1;
        uint i3 = i2 + 1 < n_ctrl ? i2 + 1 : n_ctrl - 1;

        TrailNode n0 = ring_get(rb, i0);
        TrailNode n1 = ring_get(rb, i1);
        TrailNode n2 = ring_get(rb, i2);
        TrailNode n3 = ring_get(rb, i3);

        Vec3 p = catmull_rom_pos(n0.pos, n1.pos, n2.pos, n3.pos, local_t);
        Vec3 tang = catmull_rom_tangent(n0.pos, n1.pos, n2.pos, n3.pos, local_t);
        double width = n1.width + (n2.width - n1.width) * local_t;

        // Taper tail smoothly to zero near u_global = 0
        double taper = u_global < 0.2 ? (u_global / 0.2) : 1.0;
        double half_w = 0.5 * width * taper;

        Frame f;
        if (!has_prev) {
            f = init_bishop_frame(tang, Vec3(0.0, 1.0, 0.0));
            has_prev = true;
        } else {
            mesh.arc_length += v_len(v_sub(p, prev_pos));
            f = bishop_transport(prev_pos, prev_frame, p, tang);
            double d = v_dot(prev_frame.n, f.n);
            if (d < mesh.min_frame_dot) mesh.min_frame_dot = d;
        }

        Vec3 side = f.b;
        Vec3 norm = f.n;
        if (camera_facing) {
            Vec3 to_cam = v_norm(v_sub(cam_pos, p));
            Vec3 bill_side = v_cross(tang, to_cam);
            if (v_len(bill_side) > 1e-6) {
                side = v_norm(bill_side);
                norm = v_norm(v_cross(side, tang));
            }
        }

        Vec3 left_p = v_sub(p, v_scale(side, half_w));
        Vec3 right_p = v_add(p, v_scale(side, half_w));

        uint vi = mesh.num_verts;
        mesh.verts[vi] = RibbonVertex(left_p, norm, u_global, 0.0);
        mesh.verts[vi + 1] = RibbonVertex(right_p, norm, u_global, 1.0);
        mesh.num_verts += 2;

        if (vi >= 2) {
            Vec3 a = mesh.verts[vi - 2].pos;
            Vec3 b = mesh.verts[vi - 1].pos;
            Vec3 c = left_p;
            Vec3 d = right_p;
            double area1 = 0.5 * v_len(v_cross(v_sub(b, a), v_sub(c, a)));
            double area2 = 0.5 * v_len(v_cross(v_sub(b, c), v_sub(d, c)));
            mesh.surface_area += area1 + area2;
            mesh.num_tris += 2;
        }

        prev_pos = p;
        prev_frame = f;
    }
}
