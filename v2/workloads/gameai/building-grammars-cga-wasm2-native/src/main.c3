module main;

import scope;
import grammar;

ShapeStack g_stack;

fn bool verify_cga_invariants() {
    // 1. comp(faces) on a 10x20x30 box must preserve exact surface area (excluding bottom = 2000)
    Scope box = scope::make_lot_scope(10.0f, 30.0f, ArchStyle.STYLE_STEPPED_TOWER, 42);
    Scope ext = grammar::op_extrude(box, 20.0f, SymbolId.SYM_MASS_SHAFT);
    Scope[5] faces;
    uint n = grammar::op_comp_faces(ext, &faces[0], SymbolId.SYM_FACADE_UPPER, SymbolId.SYM_ROOF_FLAT);
    if (n != 5) return false;

    double area = 0.0;
    for (uint i = 0; i < n; i++) {
        area += (double)faces[i].size.x * (double)faces[i].size.y;
    }
    // 2*(10*20) + 2*(30*20) + (10*30) = 400 + 1200 + 300 = 1900
    double diff = area - 1900.0;
    if (diff < 0.0) diff = -diff;
    if (diff > 1e-3) return false;

    // 2. split() length conservation check
    float[3] sizes = { 4.2f, 1.0f, 1.1f };
    bool[3] rels = { false, true, false };
    SymbolId[3] syms = {
        SymbolId.SYM_FACADE_GROUND,
        SymbolId.SYM_FACADE_UPPER,
        SymbolId.SYM_FACADE_CROWN,
    };
    Scope[3] parts;
    uint sn = grammar::op_split(faces[0], Axis.AXIS_Y, 3, &sizes[0], &rels[0], &syms[0], &parts[0]);
    if (sn != 3) return false;
    float sum_h = parts[0].size.y + parts[1].size.y + parts[2].size.y;
    if (scope::f_abs(sum_h - 20.0f) > 1e-3f) return false;

    return true;
}

fn ulong benchmark() @export("benchmark") {
    if (!verify_cga_invariants()) {
        return 0xDEAD000800000001;
    }

    BuildingStats stats;
    stats.wall_quads = 0;
    stats.window_quads = 0;
    stats.door_quads = 0;
    stats.cornice_boxes = 0;
    stats.roof_panels = 0;
    stats.floor_rooms = 0;
    stats.stair_cores = 0;
    stats.elevator_cores = 0;
    stats.total_floor_area = 0.0;
    stats.total_facade_area = 0.0;
    stats.total_glass_area = 0.0;
    stats.total_roof_area = 0.0;
    stats.bounding_volume = 0.0;
    stats.geom_hash = 14695981039346656037;

    // Generate 16-building procedural urban block across all 4 CGA typologies
    float[4] widths = { 28.0f, 36.0f, 22.5f, 32.0f };
    float[4] depths = { 24.0f, 34.0f, 16.0f, 28.0f };
    ArchStyle[4] styles = {
        ArchStyle.STYLE_STEPPED_TOWER,
        ArchStyle.STYLE_COURTYARD_BLOCK,
        ArchStyle.STYLE_GABLE_TOWNHOUSE,
        ArchStyle.STYLE_L_SHAPED_CIVIC,
    };

    for (uint b = 0; b < 16; b++) {
        uint lot_i = b & 3;
        uint sty_i = (b >> 2) & 3;
        ulong seed = 0xC6A_B01D_0000_0001 + (ulong)b * 0x9e3779b97f4a7c15;
        Scope lot = scope::make_lot_scope(widths[lot_i], depths[lot_i], styles[sty_i], seed);
        grammar::derive_building(lot, &g_stack, &stats);
    }

    if (stats.window_quads < 500 || stats.floor_rooms < 100) {
        return 0xDEAD000800000002;
    }

    ulong h = stats.geom_hash;
    h = scope::fnv1a64_u64(h, (ulong)stats.wall_quads);
    h = scope::fnv1a64_u64(h, (ulong)stats.window_quads);
    h = scope::fnv1a64_u64(h, (ulong)stats.door_quads);
    h = scope::fnv1a64_u64(h, (ulong)stats.cornice_boxes);
    h = scope::fnv1a64_u64(h, (ulong)stats.roof_panels);
    h = scope::fnv1a64_u64(h, (ulong)stats.floor_rooms);
    h = scope::fnv1a64_u64(h, (ulong)stats.stair_cores);
    h = scope::fnv1a64_u64(h, (ulong)stats.elevator_cores);
    h = scope::fnv1a64_u64(h, scope::quantize_f((float)stats.total_floor_area, 100.0f));
    h = scope::fnv1a64_u64(h, scope::quantize_f((float)stats.total_facade_area, 100.0f));
    h = scope::fnv1a64_u64(h, scope::quantize_f((float)stats.total_glass_area, 100.0f));
    h = scope::fnv1a64_u64(h, scope::quantize_f((float)stats.total_roof_area, 100.0f));
    h = scope::fnv1a64_u64(h, scope::quantize_f((float)stats.bounding_volume, 10.0f));
    return h;
}
