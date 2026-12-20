module grammar;

import scope;

fn Scope op_extrude(Scope sc, float h, SymbolId sym) {
    Scope out = sc;
    out.size.y = h;
    out.symbol = sym;
    out.depth = sc.depth + 1;
    return out;
}

fn Scope op_setback(Scope sc, float dx0, float dx1, float dz0, float dz1, SymbolId sym) {
    Scope out = sc;
    float nx = sc.size.x - dx0 - dx1;
    float nz = sc.size.z - dz0 - dz1;
    if (nx < 2.0f) nx = 2.0f;
    if (nz < 2.0f) nz = 2.0f;
    out.pos = scope::vec3_add_scaled(out.pos, sc.ax, dx0);
    out.pos = scope::vec3_add_scaled(out.pos, sc.az, dz0);
    out.size.x = nx;
    out.size.z = nz;
    out.symbol = sym;
    out.depth = sc.depth + 1;
    return out;
}

fn float axis_len(Scope* sc, Axis axis) @inline {
    switch (axis) {
        case Axis.AXIS_X: return sc.size.x;
        case Axis.AXIS_Y: return sc.size.y;
        case Axis.AXIS_Z: return sc.size.z;
    }
}

fn Vec3 axis_dir(Scope* sc, Axis axis) @inline {
    switch (axis) {
        case Axis.AXIS_X: return sc.ax;
        case Axis.AXIS_Y: return sc.ay;
        case Axis.AXIS_Z: return sc.az;
    }
}

fn void set_axis_len(Scope* sc, Axis axis, float v) @inline {
    switch (axis) {
        case Axis.AXIS_X: sc.size.x = v;
        case Axis.AXIS_Y: sc.size.y = v;
        case Axis.AXIS_Z: sc.size.z = v;
    }
}

// CGA split(axis) supporting mixed absolute and relative (~) segment sizes.
fn uint op_split(
    Scope sc,
    Axis axis,
    uint count,
    float* sizes,
    bool* is_rel,
    SymbolId* syms,
    Scope* out_arr
) {
    float total = axis_len(&sc, axis);
    float abs_sum = 0.0f;
    float rel_sum = 0.0f;
    for (uint i = 0; i < count; i++) {
        if (is_rel[i]) {
            rel_sum += sizes[i];
        } else {
            abs_sum += sizes[i];
        }
    }
    float rem = total - abs_sum;
    float scale_abs = 1.0f;
    if (rem < 0.0f && abs_sum > 1e-4f) {
        scale_abs = total / abs_sum;
        rem = 0.0f;
    }
    float rel_unit = (rel_sum > 1e-4f) ? (rem / rel_sum) : 0.0f;

    Vec3 dir = axis_dir(&sc, axis);
    float cursor = 0.0f;
    uint emitted = 0;

    for (uint i = 0; i < count; i++) {
        float seg = is_rel[i] ? (sizes[i] * rel_unit) : (sizes[i] * scale_abs);
        if (seg <= 1e-4f) continue;
        Scope child = sc;
        child.pos = scope::vec3_add_scaled(sc.pos, dir, cursor);
        set_axis_len(&child, axis, seg);
        child.symbol = syms[i];
        child.depth = sc.depth + 1;
        child.seed = sc.seed ^ ((ulong)(i + 1) * 0x9e3779b97f4a7c15);
        out_arr[emitted++] = child;
        cursor += seg;
    }
    return emitted;
}

// CGA repeat(axis, tile_size): tiles axis into n = max(1, round/floor(len/tile_size)) uniform segments.
fn void op_repeat_push(
    ShapeStack* st,
    Scope sc,
    Axis axis,
    float tile_size,
    SymbolId child_sym,
    bool tag_floor_idx
) {
    float total = axis_len(&sc, axis);
    if (total <= 0.1f) return;
    int n = scope::f_floor_i(total / tile_size + 0.5f);
    if (n < 1) n = 1;
    if (n > 48) n = 48;
    float seg = total / (float)n;
    Vec3 dir = axis_dir(&sc, axis);

    // Push in reverse order so LIFO pops front-to-back / bottom-to-top
    for (int i = n - 1; i >= 0; i--) {
        Scope child = sc;
        child.pos = scope::vec3_add_scaled(sc.pos, dir, (float)i * seg);
        set_axis_len(&child, axis, seg);
        child.symbol = child_sym;
        child.depth = sc.depth + 1;
        if (tag_floor_idx) {
            child.floor_idx = (uint)i;
        }
        child.seed = sc.seed ^ ((ulong)(i + 17) * 0xbf58476d1ce4e5b9);
        scope::stack_push(st, child);
    }
}

// CGA comp(f) { front | back | left | right | top }
fn uint op_comp_faces(Scope sc, Scope* faces_out, SymbolId wall_sym, SymbolId top_sym) {
    float s_x = sc.size.x;
    float s_y = sc.size.y;
    float s_z = sc.size.z;
    uint cnt = 0;

    // 0: Front (+Z face, local x=ax, y=ay, normal=az)
    Scope f_front = sc;
    f_front.pos = scope::vec3_add_scaled(sc.pos, sc.az, s_z);
    f_front.size = { s_x, s_y, 0.0f };
    f_front.symbol = wall_sym;
    f_front.face_tag = 0;
    f_front.depth = sc.depth + 1;
    faces_out[cnt++] = f_front;

    // 1: Back (-Z face, local x=-ax, y=ay, normal=-az)
    Scope f_back = sc;
    f_back.pos = scope::vec3_add_scaled(sc.pos, sc.ax, s_x);
    f_back.ax = scope::vec3_neg(sc.ax);
    f_back.az = scope::vec3_neg(sc.az);
    f_back.size = { s_x, s_y, 0.0f };
    f_back.symbol = wall_sym;
    f_back.face_tag = 1;
    f_back.depth = sc.depth + 1;
    faces_out[cnt++] = f_back;

    // 2: Left (-X face, local x=az, y=ay, normal=-ax)
    Scope f_left = sc;
    f_left.ax = sc.az;
    f_left.az = scope::vec3_neg(sc.ax);
    f_left.size = { s_z, s_y, 0.0f };
    f_left.symbol = wall_sym;
    f_left.face_tag = 2;
    f_left.depth = sc.depth + 1;
    faces_out[cnt++] = f_left;

    // 3: Right (+X face, local x=-az, y=ay, normal=ax)
    Scope f_right = sc;
    f_right.pos = scope::vec3_add_scaled(scope::vec3_add_scaled(sc.pos, sc.ax, s_x), sc.az, s_z);
    f_right.ax = scope::vec3_neg(sc.az);
    f_right.az = sc.ax;
    f_right.size = { s_z, s_y, 0.0f };
    f_right.symbol = wall_sym;
    f_right.face_tag = 3;
    f_right.depth = sc.depth + 1;
    faces_out[cnt++] = f_right;

    // 4: Top (+Y roof slab, local x=ax, y=az, normal=ay)
    Scope f_top = sc;
    f_top.pos = scope::vec3_add_scaled(sc.pos, sc.ay, s_y);
    f_top.ay = sc.az;
    f_top.az = sc.ay;
    f_top.size = { s_x, s_z, 0.0f };
    f_top.symbol = top_sym;
    f_top.face_tag = 4;
    f_top.depth = sc.depth + 1;
    faces_out[cnt++] = f_top;

    return cnt;
}

fn void emit_roof(Scope* sc, BuildingStats* stats) {
    float w = sc.size.x;
    float d = sc.size.y; // after comp(top), size.y holds plan depth
    double base_area = (double)w * (double)d;
    float ridge_h = (w < d ? w : d) * 0.35f;

    switch (sc.symbol) {
        case SymbolId.SYM_ROOF_FLAT:
            stats.roof_panels += 1;
            stats.cornice_boxes += 4;
            stats.total_roof_area += base_area;
            scope::hash_terminal(stats, sc, 100);
        case SymbolId.SYM_ROOF_GABLE:
            float half_span = 0.5f * (w < d ? w : d);
            float slope_len = scope::f_sqrt(half_span * half_span + ridge_h * ridge_h);
            float long_len = w > d ? w : d;
            stats.roof_panels += 4; // 2 sloped pitches + 2 gable triangles
            stats.total_roof_area += 2.0 * (double)slope_len * (double)long_len + (double)half_span * (double)ridge_h * 2.0;
            scope::hash_terminal(stats, sc, 101);
        case SymbolId.SYM_ROOF_HIP:
            float half_s = 0.5f * (w < d ? w : d);
            float slope = scope::f_sqrt(half_s * half_s + ridge_h * ridge_h);
            float cos_inv = slope / (half_s > 0.1f ? half_s : 0.1f);
            stats.roof_panels += 4;
            stats.total_roof_area += base_area * (double)cos_inv;
            scope::hash_terminal(stats, sc, 102);
        case SymbolId.SYM_ROOF_MANSARD:
            float inset = (w < d ? w : d) * 0.18f;
            float mansard_h = 3.2f;
            float slope_m = scope::f_sqrt(inset * inset + mansard_h * mansard_h);
            double deck_area = (double)(w - 2.0f * inset) * (double)(d - 2.0f * inset);
            if (deck_area < 0.0) deck_area = 0.0;
            double skirt_area = 2.0 * ((double)w + (double)d - 2.0 * (double)inset) * (double)slope_m;
            stats.roof_panels += 5;
            stats.window_quads += 6; // dormer windows
            stats.total_roof_area += deck_area + skirt_area;
            scope::hash_terminal(stats, sc, 103);
        default:
            stats.roof_panels += 1;
            stats.total_roof_area += base_area;
    }
}

fn void subdivide_floorplan(Scope slab, ShapeStack* st, BuildingStats* stats) {
    float w = slab.size.x;
    float d = slab.size.z;
    stats.total_floor_area += (double)w * (double)d;

    // Split floor slab into central circulation spine + flanking suite zones
    if (d >= 9.0f && w >= 9.0f) {
        float corr_w = 2.4f;
        float wing_d = 0.5f * (d - corr_w);
        float[3] sizes = { wing_d, corr_w, wing_d };
        bool[3] rels = { false, false, false };
        SymbolId[3] syms = {
            SymbolId.SYM_ROOM_ZONE,
            SymbolId.SYM_ROOM_ZONE,
            SymbolId.SYM_ROOM_ZONE,
        };
        Scope[3] zones;
        uint n = op_split(slab, Axis.AXIS_Z, 3, &sizes[0], &rels[0], &syms[0], &zones[0]);
        if (n == 3) {
            // Central corridor carries stair & elevator cores
            stats.stair_cores += 1;
            stats.elevator_cores += (slab.style == ArchStyle.STYLE_STEPPED_TOWER) ? 2 : 1;
            scope::hash_terminal(stats, &zones[1], 201);

            // Repeat modular room suites along north and south wings
            float suite_w = (slab.style == ArchStyle.STYLE_GABLE_TOWNHOUSE) ? 4.2f : 5.5f;
            int bays = scope::f_floor_i(w / suite_w);
            if (bays < 1) bays = 1;
            stats.floor_rooms += (uint)(bays * 2);
            scope::hash_terminal(stats, &zones[0], 202);
            scope::hash_terminal(stats, &zones[2], 203);
            return;
        }
    }
    stats.floor_rooms += 2;
    scope::hash_terminal(stats, &slab, 204);
}

fn void process_facade_elevation(Scope face, ShapeStack* st, BuildingStats* stats) {
    float h = face.size.y;
    stats.total_facade_area += (double)face.size.x * (double)h;

    // Split elevation vertically: Ground floor (4.2m) + Upper shaft (~1) + Crown cornice (1.1m)
    if (h >= 7.5f) {
        float[3] sizes = { 4.2f, 1.0f, 1.1f };
        bool[3] rels = { false, true, false };
        SymbolId[3] syms = {
            SymbolId.SYM_FACADE_GROUND,
            SymbolId.SYM_FACADE_UPPER,
            SymbolId.SYM_FACADE_CROWN,
        };
        Scope[3] parts;
        uint n = op_split(face, Axis.AXIS_Y, 3, &sizes[0], &rels[0], &syms[0], &parts[0]);
        for (int i = (int)n - 1; i >= 0; i--) {
            scope::stack_push(st, parts[i]);
        }
    } else {
        face.symbol = SymbolId.SYM_FACADE_UPPER;
        scope::stack_push(st, face);
    }
}

fn void process_window_bay(Scope bay, BuildingStats* stats, bool is_ground) {
    float bw = bay.size.x;
    float bh = bay.size.y;
    if (is_ground) {
        // Ground floor: entrance portal on center-ish bay, retail shopfront glazing on others
        ulong r = scope::splitmix64(&bay.seed);
        if (bay.face_tag == 0 && (r & 3) == 0) {
            stats.door_quads += 1;
            stats.wall_quads += 3;
            stats.total_glass_area += (double)(bw * 0.45f) * (double)(bh * 0.65f);
            scope::hash_terminal(stats, &bay, 301);
        } else {
            stats.window_quads += 1;
            stats.wall_quads += 4;
            stats.total_glass_area += (double)(bw * 0.68f) * (double)(bh * 0.72f);
            scope::hash_terminal(stats, &bay, 302);
        }
    } else {
        // Upper window cell: spandrel + mullions + double-pane glazing
        float glass_frac_w = (bay.style == ArchStyle.STYLE_STEPPED_TOWER) ? 0.66f : 0.48f;
        float glass_frac_h = (bay.style == ArchStyle.STYLE_STEPPED_TOWER) ? 0.64f : 0.52f;
        stats.window_quads += 1;
        stats.wall_quads += 4;
        stats.cornice_boxes += 1; // window sill
        stats.total_glass_area += (double)(bw * glass_frac_w) * (double)(bh * glass_frac_h);
        scope::hash_terminal(stats, &bay, 303);
    }
}

fn void derive_mass_volume(Scope vol, ShapeStack* st, BuildingStats* stats) {
    stats.bounding_volume += (double)vol.size.x * (double)vol.size.y * (double)vol.size.z;
    scope::hash_terminal(stats, &vol, 400);

    // 1. Decompose 3D volume into 4 side facades + top roof
    SymbolId roof_sym = SymbolId.SYM_ROOF_FLAT;
    if (vol.symbol == SymbolId.SYM_MASS_SHAFT || vol.symbol == SymbolId.SYM_MASS_WING) {
        if (vol.style == ArchStyle.STYLE_GABLE_TOWNHOUSE) {
            roof_sym = SymbolId.SYM_ROOF_GABLE;
        } else if (vol.style == ArchStyle.STYLE_L_SHAPED_CIVIC) {
            roof_sym = SymbolId.SYM_ROOF_HIP;
        } else if (vol.style == ArchStyle.STYLE_COURTYARD_BLOCK) {
            roof_sym = SymbolId.SYM_ROOF_MANSARD;
        }
    }

    Scope[5] faces;
    uint n = op_comp_faces(vol, &faces[0], SymbolId.SYM_FACADE_UPPER, roof_sym);
    for (uint i = 0; i < n; i++) {
        if (faces[i].face_tag == 4) {
            scope::stack_push(st, faces[i]);
        } else {
            process_facade_elevation(faces[i], st, stats);
        }
    }

    // 2. Interior floorplate slicing along Y (3.4m floor-to-floor)
    float floor_h = 3.4f;
    int num_floors = scope::f_floor_i(vol.size.y / floor_h);
    if (num_floors < 1) num_floors = 1;
    if (num_floors > 28) num_floors = 28;
    float dy = vol.size.y / (float)num_floors;
    for (int f = 0; f < num_floors; f++) {
        Scope slab = vol;
        slab.pos = scope::vec3_add_scaled(vol.pos, vol.ay, (float)f * dy);
        slab.size.y = dy;
        slab.floor_idx = (uint)f;
        slab.symbol = SymbolId.SYM_FLOOR_SLAB;
        subdivide_floorplan(slab, st, stats);
    }
}

fn void derive_building(Scope lot, ShapeStack* st, BuildingStats* stats) {
    scope::stack_init(st);
    scope::stack_push(st, lot);

    Scope cur;
    uint iter = 0;
    while (scope::stack_pop(st, &cur) && iter < 4096) {
        iter++;
        switch (cur.symbol) {
            case SymbolId.SYM_LOT:
                ulong r = scope::splitmix64(&cur.seed);
                switch (cur.style) {
                    case ArchStyle.STYLE_STEPPED_TOWER:
                        float podium_h = 10.2f + (float)(r % 3) * 3.4f;
                        float shaft_h = 27.2f + (float)((r >> 4) % 5) * 3.4f;
                        float pent_h = 6.8f;

                        Scope podium = op_extrude(cur, podium_h, SymbolId.SYM_MASS_PODIUM);
                        Scope shaft_lot = op_setback(cur, 2.8f, 2.8f, 2.8f, 2.8f, SymbolId.SYM_MASS_SHAFT);
                        shaft_lot.pos = scope::vec3_add_scaled(shaft_lot.pos, shaft_lot.ay, podium_h);
                        Scope shaft = op_extrude(shaft_lot, shaft_h, SymbolId.SYM_MASS_SHAFT);

                        Scope pent_lot = op_setback(shaft_lot, 3.2f, 3.2f, 3.2f, 3.2f, SymbolId.SYM_MASS_PENTHOUSE);
                        pent_lot.pos = scope::vec3_add_scaled(pent_lot.pos, pent_lot.ay, shaft_h);
                        Scope pent = op_extrude(pent_lot, pent_h, SymbolId.SYM_MASS_PENTHOUSE);

                        scope::stack_push(st, pent);
                        scope::stack_push(st, shaft);
                        scope::stack_push(st, podium);

                    case ArchStyle.STYLE_COURTYARD_BLOCK:
                        float h = 17.0f + (float)(r % 3) * 3.4f;
                        float wing_d = 9.5f;
                        // Split Z into front wing, middle courtyard bands, back wing
                        float[3] zs = { wing_d, 1.0f, wing_d };
                        bool[3] zr = { false, true, false };
                        SymbolId[3] zsym = { SymbolId.SYM_MASS_WING, SymbolId.SYM_LOT, SymbolId.SYM_MASS_WING };
                        Scope[3] zparts;
                        uint zn = op_split(cur, Axis.AXIS_Z, 3, &zs[0], &zr[0], &zsym[0], &zparts[0]);
                        if (zn == 3) {
                            // Split middle band in X into left wing, open courtyard void, right wing
                            float[3] xs = { wing_d, 1.0f, wing_d };
                            bool[3] xr = { false, true, false };
                            SymbolId[3] xsym = { SymbolId.SYM_MASS_WING, SymbolId.SYM_LOT, SymbolId.SYM_MASS_WING };
                            Scope[3] xparts;
                            uint xn = op_split(zparts[1], Axis.AXIS_X, 3, &xs[0], &xr[0], &xsym[0], &xparts[0]);
                            scope::stack_push(st, op_extrude(zparts[0], h, SymbolId.SYM_MASS_WING));
                            scope::stack_push(st, op_extrude(zparts[2], h, SymbolId.SYM_MASS_WING));
                            if (xn == 3) {
                                scope::stack_push(st, op_extrude(xparts[0], h, SymbolId.SYM_MASS_WING));
                                scope::stack_push(st, op_extrude(xparts[2], h, SymbolId.SYM_MASS_WING));
                            }
                        } else {
                            scope::stack_push(st, op_extrude(cur, h, SymbolId.SYM_MASS_WING));
                        }

                    case ArchStyle.STYLE_GABLE_TOWNHOUSE:
                        float th = 10.2f + (float)(r % 3) * 3.4f;
                        // Subdivide wide street frontage into individual row townhouses
                        op_repeat_push(st, op_extrude(cur, th, SymbolId.SYM_MASS_SHAFT), Axis.AXIS_X, 7.5f, SymbolId.SYM_MASS_SHAFT, false);

                    case ArchStyle.STYLE_L_SHAPED_CIVIC:
                        float main_h = 13.6f + (float)(r % 3) * 3.4f;
                        float wing_h = 10.2f;
                        float[2] xs2 = { 0.55f, 0.45f };
                        bool[2] xr2 = { true, true };
                        SymbolId[2] xsym2 = { SymbolId.SYM_MASS_WING, SymbolId.SYM_LOT };
                        Scope[2] xp2;
                        if (op_split(cur, Axis.AXIS_X, 2, &xs2[0], &xr2[0], &xsym2[0], &xp2[0]) == 2) {
                            float[2] zs2 = { 0.6f, 0.4f };
                            bool[2] zr2 = { true, true };
                            SymbolId[2] zsym2 = { SymbolId.SYM_MASS_WING, SymbolId.SYM_LOT };
                            Scope[2] zp2;
                            if (op_split(xp2[1], Axis.AXIS_Z, 2, &zs2[0], &zr2[0], &zsym2[0], &zp2[0]) == 2) {
                                scope::stack_push(st, op_extrude(zp2[0], wing_h, SymbolId.SYM_MASS_WING));
                            }
                            scope::stack_push(st, op_extrude(xp2[0], main_h, SymbolId.SYM_MASS_WING));
                        }
                }

            case SymbolId.SYM_MASS_PODIUM:
            case SymbolId.SYM_MASS_SHAFT:
            case SymbolId.SYM_MASS_PENTHOUSE:
            case SymbolId.SYM_MASS_WING:
                derive_mass_volume(cur, st, stats);

            case SymbolId.SYM_FACADE_GROUND:
                op_repeat_push(st, cur, Axis.AXIS_X, 3.8f, SymbolId.SYM_GROUND_BAY, false);

            case SymbolId.SYM_FACADE_UPPER:
                op_repeat_push(st, cur, Axis.AXIS_Y, 3.4f, SymbolId.SYM_FACADE_BAY, true);

            case SymbolId.SYM_FACADE_BAY:
                float bay_w = (cur.style == ArchStyle.STYLE_STEPPED_TOWER) ? 2.6f : 3.1f;
                op_repeat_push(st, cur, Axis.AXIS_X, bay_w, SymbolId.SYM_WINDOW_CELL, false);

            case SymbolId.SYM_FACADE_CROWN:
                stats.cornice_boxes += 1;
                stats.wall_quads += 2;
                scope::hash_terminal(stats, &cur, 304);

            case SymbolId.SYM_GROUND_BAY:
                process_window_bay(cur, stats, true);

            case SymbolId.SYM_WINDOW_CELL:
                process_window_bay(cur, stats, false);

            case SymbolId.SYM_ROOF_FLAT:
            case SymbolId.SYM_ROOF_GABLE:
            case SymbolId.SYM_ROOF_HIP:
            case SymbolId.SYM_ROOF_MANSARD:
                emit_roof(&cur, stats);

            default:
                break;
        }
    }
}
