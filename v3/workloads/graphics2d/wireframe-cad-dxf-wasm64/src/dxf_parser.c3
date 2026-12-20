module dxf_parser;

import cad_math;

const uint MAX_NAME = 24;
const uint MAX_LAYERS = 16;
const uint MAX_BLOCKS = 16;
const uint MAX_POLY_VERTS = 64;
const uint MAX_ENTITIES = 256;
const uint MAX_RENDER_PRIMS = 512;

struct NameStr {
    char[MAX_NAME] chars;
    uint len;
}

struct DxfLayer {
    NameStr name;
    int color_aci;
    int flags;
}

enum EntityKind : char {
    NONE,
    LINE,
    CIRCLE,
    ARC,
    LWPOLYLINE,
    POLYLINE,
    INSERT,
}

struct PolyVert {
    double x;
    double y;
    double bulge;
}

struct DxfEntity {
    EntityKind kind;
    int layer_idx;
    double x0;
    double y0;
    double x1;
    double y1;
    double radius;
    double start_deg;
    double end_deg;
    double scale_x;
    double scale_y;
    double rot_deg;
    bool closed;
    NameStr ref_name;
    uint vert_start;
    uint vert_count;
}

struct DxfBlock {
    NameStr name;
    double base_x;
    double base_y;
    uint ent_start;
    uint ent_count;
}

enum PrimKind : char {
    PRIM_LINE,
    PRIM_ARC,
    PRIM_CIRCLE,
}

struct RenderPrim {
    PrimKind kind;
    int color_aci;
    bool dashed;
    double x0;
    double y0;
    double x1;
    double y1;
    double radius;
    double a0;
    double a1;
}

struct DxfDocument {
    DxfLayer[MAX_LAYERS] layers;
    uint layer_count;

    DxfBlock[MAX_BLOCKS] blocks;
    uint block_count;

    DxfEntity[MAX_ENTITIES] block_ents;
    uint block_ent_count;

    DxfEntity[MAX_ENTITIES] entities;
    uint entity_count;

    PolyVert[1024] poly_verts;
    uint poly_vert_count;

    RenderPrim[MAX_RENDER_PRIMS] prims;
    uint prim_count;

    double ext_min_x;
    double ext_min_y;
    double ext_max_x;
    double ext_max_y;
    bool has_extents;
}

struct DxfScanner {
    char* data;
    uint size;
    uint pos;
}

struct GroupPair {
    int code;
    char* val;
    uint val_len;
    bool valid;
}

fn NameStr make_name(char* s, uint len) {
    NameStr n;
    uint c = len < MAX_NAME ? len : MAX_NAME;
    for (uint i = 0; i < c; i++) n.chars[i] = s[i];
    n.len = c;
    return n;
}

fn bool name_eq(NameStr* a, NameStr* b) {
    if (a.len != b.len) return false;
    for (uint i = 0; i < a.len; i++) {
        if (a.chars[i] != b.chars[i]) return false;
    }
    return true;
}

fn bool tok_eq(char* s, uint len, char* lit, uint lit_len) {
    if (len != lit_len) return false;
    for (uint i = 0; i < len; i++) {
        if (s[i] != lit[i]) return false;
    }
    return true;
}

fn bool read_line(DxfScanner* sc, char** out_ptr, uint* out_len) {
    if (sc.pos >= sc.size) return false;
    uint start = sc.pos;
    while (sc.pos < sc.size && sc.data[sc.pos] != '\n') {
        sc.pos++;
    }
    uint end = sc.pos;
    if (sc.pos < sc.size && sc.data[sc.pos] == '\n') sc.pos++;
    while (end > start && (sc.data[end - 1] == '\r' || sc.data[end - 1] == ' ' || sc.data[end - 1] == '\t')) {
        end--;
    }
    while (start < end && (sc.data[start] == ' ' || sc.data[start] == '\t')) {
        start++;
    }
    *out_ptr = sc.data + start;
    *out_len = end - start;
    return true;
}

fn GroupPair next_pair(DxfScanner* sc) {
    GroupPair gp;
    gp.valid = false;
    char* c_ptr = null;
    uint c_len = 0;
    if (!read_line(sc, &c_ptr, &c_len)) return gp;
    char* v_ptr = null;
    uint v_len = 0;
    if (!read_line(sc, &v_ptr, &v_len)) return gp;
    gp.code = cad_math::parse_i32(c_ptr, c_len);
    gp.val = v_ptr;
    gp.val_len = v_len;
    gp.valid = true;
    return gp;
}

fn int find_or_add_layer(DxfDocument* doc, char* name, uint len) {
    NameStr ns = make_name(name, len);
    for (uint i = 0; i < doc.layer_count; i++) {
        if (name_eq(&doc.layers[i].name, &ns)) return (int)i;
    }
    if (doc.layer_count < MAX_LAYERS) {
        uint idx = doc.layer_count++;
        doc.layers[idx].name = ns;
        doc.layers[idx].color_aci = 7;
        doc.layers[idx].flags = 0;
        return (int)idx;
    }
    return 0;
}

fn int find_block(DxfDocument* doc, NameStr* name) {
    for (uint i = 0; i < doc.block_count; i++) {
        if (name_eq(&doc.blocks[i].name, name)) return (int)i;
    }
    return -1;
}

fn void update_extents(DxfDocument* doc, double x, double y) {
    if (!doc.has_extents) {
        doc.ext_min_x = x;
        doc.ext_max_x = x;
        doc.ext_min_y = y;
        doc.ext_max_y = y;
        doc.has_extents = true;
        return;
    }
    if (x < doc.ext_min_x) doc.ext_min_x = x;
    if (x > doc.ext_max_x) doc.ext_max_x = x;
    if (y < doc.ext_min_y) doc.ext_min_y = y;
    if (y > doc.ext_max_y) doc.ext_max_y = y;
}

fn void init_entity(DxfEntity* e, EntityKind kind) {
    e.kind = kind;
    e.layer_idx = 0;
    e.x0 = 0.0; e.y0 = 0.0;
    e.x1 = 0.0; e.y1 = 0.0;
    e.radius = 0.0;
    e.start_deg = 0.0; e.end_deg = 360.0;
    e.scale_x = 1.0; e.scale_y = 1.0;
    e.rot_deg = 0.0;
    e.closed = false;
    e.ref_name.len = 0;
    e.vert_start = 0;
    e.vert_count = 0;
}

fn void flush_entity(DxfDocument* doc, DxfEntity* cur_ent, int cur_block_idx) {
    if (cur_ent.kind == EntityKind.NONE) return;
    if (cur_block_idx >= 0) {
        if (doc.block_ent_count < MAX_ENTITIES) {
            doc.block_ents[doc.block_ent_count++] = *cur_ent;
            doc.blocks[cur_block_idx].ent_count++;
        }
    } else {
        if (doc.entity_count < MAX_ENTITIES) {
            doc.entities[doc.entity_count++] = *cur_ent;
        }
    }
    init_entity(cur_ent, EntityKind.NONE);
}

fn void flush_vertex(DxfDocument* doc, DxfEntity* cur_ent, PolyVert* cur_vert, bool* has_vert_xy) {
    if (!(*has_vert_xy)) return;
    if (doc.poly_vert_count < 1024) {
        doc.poly_verts[doc.poly_vert_count++] = *cur_vert;
        cur_ent.vert_count++;
    }
    cur_vert.x = 0.0;
    cur_vert.y = 0.0;
    cur_vert.bulge = 0.0;
    *has_vert_xy = false;
}

fn bool parse_dxf(char* data, uint size, DxfDocument* doc) {
    doc.layer_count = 0;
    doc.block_count = 0;
    doc.block_ent_count = 0;
    doc.entity_count = 0;
    doc.poly_vert_count = 0;
    doc.prim_count = 0;
    doc.has_extents = false;

    // Ensure default layer "0" exists
    find_or_add_layer(doc, "0", 1);

    DxfScanner sc = { data, size, 0 };

    // Section state: 0=none, 1=HEADER, 2=TABLES, 3=BLOCKS, 4=ENTITIES
    int section = 0;
    bool in_layer_table = false;
    int cur_layer_idx = -1;
    int cur_block_idx = -1;
    bool in_polyline = false;
    bool in_vertex = false;
    DxfEntity cur_ent;
    init_entity(&cur_ent, EntityKind.NONE);
    PolyVert cur_vert = { 0.0, 0.0, 0.0 };
    bool has_vert_xy = false;

    while (true) {
        GroupPair gp = next_pair(&sc);
        if (!gp.valid) break;

        if (gp.code == 0) {
            // Close active LWPOLYLINE vertex or entity before starting new tag
            if (cur_ent.kind == EntityKind.LWPOLYLINE && has_vert_xy) {
                flush_vertex(doc, &cur_ent, &cur_vert, &has_vert_xy);
            }
            if (in_vertex) {
                flush_vertex(doc, &cur_ent, &cur_vert, &has_vert_xy);
                in_vertex = false;
            }

            if (tok_eq(gp.val, gp.val_len, "EOF", 3)) {
                flush_entity(doc, &cur_ent, cur_block_idx);
                break;
            }
            if (tok_eq(gp.val, gp.val_len, "SECTION", 7)) {
                flush_entity(doc, &cur_ent, cur_block_idx);
                GroupPair sec_name = next_pair(&sc);
                if (!sec_name.valid) break;
                section = 0;
                if (tok_eq(sec_name.val, sec_name.val_len, "HEADER", 6)) { section = 1; }
                else if (tok_eq(sec_name.val, sec_name.val_len, "TABLES", 6)) { section = 2; }
                else if (tok_eq(sec_name.val, sec_name.val_len, "BLOCKS", 6)) { section = 3; }
                else if (tok_eq(sec_name.val, sec_name.val_len, "ENTITIES", 8)) { section = 4; }
                continue;
            }
            if (tok_eq(gp.val, gp.val_len, "ENDSEC", 6)) {
                flush_entity(doc, &cur_ent, cur_block_idx);
                section = 0;
                in_layer_table = false;
                cur_layer_idx = -1;
                continue;
            }

            if (section == 2) {
                if (tok_eq(gp.val, gp.val_len, "LAYER", 5)) {
                    if (!in_layer_table) {
                        in_layer_table = true;
                        cur_layer_idx = -1;
                    } else {
                        // Layer record inside LAYER table
                        if (doc.layer_count < MAX_LAYERS) {
                            cur_layer_idx = (int)doc.layer_count++;
                            doc.layers[cur_layer_idx].name.len = 0;
                            doc.layers[cur_layer_idx].color_aci = 7;
                            doc.layers[cur_layer_idx].flags = 0;
                        }
                    }
                } else if (tok_eq(gp.val, gp.val_len, "ENDTAB", 6)) {
                    in_layer_table = false;
                    cur_layer_idx = -1;
                }
                continue;
            }

            if (section == 3 || section == 4) {
                if (tok_eq(gp.val, gp.val_len, "BLOCK", 5)) {
                    flush_entity(doc, &cur_ent, cur_block_idx);
                    if (doc.block_count < MAX_BLOCKS) {
                        cur_block_idx = (int)doc.block_count++;
                        doc.blocks[cur_block_idx].name.len = 0;
                        doc.blocks[cur_block_idx].base_x = 0.0;
                        doc.blocks[cur_block_idx].base_y = 0.0;
                        doc.blocks[cur_block_idx].ent_start = doc.block_ent_count;
                        doc.blocks[cur_block_idx].ent_count = 0;
                    }
                    continue;
                }
                if (tok_eq(gp.val, gp.val_len, "ENDBLK", 6)) {
                    flush_entity(doc, &cur_ent, cur_block_idx);
                    cur_block_idx = -1;
                    continue;
                }
                if (tok_eq(gp.val, gp.val_len, "VERTEX", 6) && in_polyline) {
                    in_vertex = true;
                    cur_vert.x = 0.0; cur_vert.y = 0.0; cur_vert.bulge = 0.0;
                    has_vert_xy = false;
                    continue;
                }
                if (tok_eq(gp.val, gp.val_len, "SEQEND", 6) && in_polyline) {
                    in_polyline = false;
                    flush_entity(doc, &cur_ent, cur_block_idx);
                    continue;
                }

                flush_entity(doc, &cur_ent, cur_block_idx);
                if (tok_eq(gp.val, gp.val_len, "LINE", 4)) {
                    init_entity(&cur_ent, EntityKind.LINE);
                } else if (tok_eq(gp.val, gp.val_len, "CIRCLE", 6)) {
                    init_entity(&cur_ent, EntityKind.CIRCLE);
                } else if (tok_eq(gp.val, gp.val_len, "ARC", 3)) {
                    init_entity(&cur_ent, EntityKind.ARC);
                } else if (tok_eq(gp.val, gp.val_len, "LWPOLYLINE", 10)) {
                    init_entity(&cur_ent, EntityKind.LWPOLYLINE);
                    cur_ent.vert_start = doc.poly_vert_count;
                } else if (tok_eq(gp.val, gp.val_len, "POLYLINE", 8)) {
                    init_entity(&cur_ent, EntityKind.POLYLINE);
                    cur_ent.vert_start = doc.poly_vert_count;
                    in_polyline = true;
                } else if (tok_eq(gp.val, gp.val_len, "INSERT", 6)) {
                    init_entity(&cur_ent, EntityKind.INSERT);
                }
                continue;
            }
            continue;
        }

        // Handle TABLES -> LAYER attributes
        if (section == 2 && in_layer_table && cur_layer_idx >= 0) {
            if (gp.code == 2) {
                doc.layers[cur_layer_idx].name = make_name(gp.val, gp.val_len);
            } else if (gp.code == 62) {
                doc.layers[cur_layer_idx].color_aci = cad_math::parse_i32(gp.val, gp.val_len);
            } else if (gp.code == 70) {
                doc.layers[cur_layer_idx].flags = cad_math::parse_i32(gp.val, gp.val_len);
            }
            continue;
        }

        // Handle BLOCK header attributes before first entity inside block
        if (section == 3 && cur_block_idx >= 0 && cur_ent.kind == EntityKind.NONE) {
            if (gp.code == 2) {
                doc.blocks[cur_block_idx].name = make_name(gp.val, gp.val_len);
            } else if (gp.code == 10) {
                doc.blocks[cur_block_idx].base_x = cad_math::parse_f64(gp.val, gp.val_len);
            } else if (gp.code == 20) {
                doc.blocks[cur_block_idx].base_y = cad_math::parse_f64(gp.val, gp.val_len);
            }
            continue;
        }

        // Handle entity attributes (and POLYLINE vertices)
        if ((section == 3 || section == 4) && cur_ent.kind != EntityKind.NONE) {
            if (in_vertex) {
                if (gp.code == 10) {
                    cur_vert.x = cad_math::parse_f64(gp.val, gp.val_len);
                    has_vert_xy = true;
                } else if (gp.code == 20) {
                    cur_vert.y = cad_math::parse_f64(gp.val, gp.val_len);
                    has_vert_xy = true;
                } else if (gp.code == 42) {
                    cur_vert.bulge = cad_math::parse_f64(gp.val, gp.val_len);
                }
                continue;
            }

            if (gp.code == 8) {
                cur_ent.layer_idx = find_or_add_layer(doc, gp.val, gp.val_len);
            } else if (cur_ent.kind == EntityKind.LWPOLYLINE) {
                if (gp.code == 10) {
                    if (has_vert_xy) flush_vertex(doc, &cur_ent, &cur_vert, &has_vert_xy);
                    cur_vert.x = cad_math::parse_f64(gp.val, gp.val_len);
                    has_vert_xy = true;
                } else if (gp.code == 20) {
                    cur_vert.y = cad_math::parse_f64(gp.val, gp.val_len);
                    has_vert_xy = true;
                } else if (gp.code == 42) {
                    cur_vert.bulge = cad_math::parse_f64(gp.val, gp.val_len);
                } else if (gp.code == 70) {
                    cur_ent.closed = (cad_math::parse_i32(gp.val, gp.val_len) & 1) != 0;
                }
            } else {
                if (gp.code == 10) { cur_ent.x0 = cad_math::parse_f64(gp.val, gp.val_len); }
                else if (gp.code == 20) { cur_ent.y0 = cad_math::parse_f64(gp.val, gp.val_len); }
                else if (gp.code == 11) { cur_ent.x1 = cad_math::parse_f64(gp.val, gp.val_len); }
                else if (gp.code == 21) { cur_ent.y1 = cad_math::parse_f64(gp.val, gp.val_len); }
                else if (gp.code == 40) { cur_ent.radius = cad_math::parse_f64(gp.val, gp.val_len); }
                else if (gp.code == 41) { cur_ent.scale_x = cad_math::parse_f64(gp.val, gp.val_len); }
                else if (gp.code == 42) { cur_ent.scale_y = cad_math::parse_f64(gp.val, gp.val_len); }
                else if (gp.code == 50) {
                    if (cur_ent.kind == EntityKind.INSERT) {
                        cur_ent.rot_deg = cad_math::parse_f64(gp.val, gp.val_len);
                    } else {
                        cur_ent.start_deg = cad_math::parse_f64(gp.val, gp.val_len);
                    }
                } else if (gp.code == 51) {
                    cur_ent.end_deg = cad_math::parse_f64(gp.val, gp.val_len);
                } else if (gp.code == 70) {
                    cur_ent.closed = (cad_math::parse_i32(gp.val, gp.val_len) & 1) != 0;
                } else if (gp.code == 2) {
                    cur_ent.ref_name = make_name(gp.val, gp.val_len);
                }
            }
        }
    }

    return doc.entity_count > 0;
}

fn void push_prim(DxfDocument* doc, RenderPrim p) {
    if (doc.prim_count < MAX_RENDER_PRIMS) {
        doc.prims[doc.prim_count++] = p;
    }
}

/// Convert a DXF bulge segment from (x0, y0) to (x1, y1) with bulge b = tan(theta/4)
/// into an exact circular arc primitive (or line if |b| < 1e-6).
fn void emit_bulge_segment(
    DxfDocument* doc,
    double x0, double y0,
    double x1, double y1,
    double bulge,
    int color, bool dashed
) {
    update_extents(doc, x0, y0);
    update_extents(doc, x1, y1);

    if (cad_math::dabs(bulge) < 1e-6) {
        RenderPrim p = { PrimKind.PRIM_LINE, color, dashed, x0, y0, x1, y1, 0.0, 0.0, 0.0 };
        push_prim(doc, p);
        return;
    }

    double dx = x1 - x0;
    double dy = y1 - y0;
    double chord = cad_math::dsqrt(dx * dx + dy * dy);
    if (chord < 1e-9) return;

    // theta = 4 * atan(bulge)
    double theta = 4.0 * cad_math::datan(bulge);
    double half_theta = 0.5 * theta;
    double sin_ht = cad_math::dsin(half_theta);
    if (cad_math::dabs(sin_ht) < 1e-9) {
        RenderPrim p = { PrimKind.PRIM_LINE, color, dashed, x0, y0, x1, y1, 0.0, 0.0, 0.0 };
        push_prim(doc, p);
        return;
    }

    double radius = cad_math::dabs(0.5 * chord / sin_ht);
    // Signed distance from chord midpoint to arc center along left normal:
    // d_center = (chord / 2) * cot(theta / 2) = 0.5 * chord * (1 - bulge^2) / (2 * bulge)
    double d_center = 0.25 * chord * (1.0 - bulge * bulge) / bulge;
    double mx = 0.5 * (x0 + x1);
    double my = 0.5 * (y0 + y1);
    double nx = -dy / chord;
    double ny = dx / chord;
    double cx = mx + d_center * nx;
    double cy = my + d_center * ny;

    double a0 = cad_math::datan2(y0 - cy, x0 - cx);
    double a1 = a0 + theta;

    update_extents(doc, cx - radius, cy - radius);
    update_extents(doc, cx + radius, cy + radius);

    RenderPrim arc = { PrimKind.PRIM_ARC, color, dashed, cx, cy, 0.0, 0.0, radius, a0, a1 };
    push_prim(doc, arc);
}

fn void xform_pt(double bx, double by, double sx, double sy, double cos_r, double sin_r, double tx, double ty, double px, double py, double* ox, double* oy) {
    double lx = (px - bx) * sx;
    double ly = (py - by) * sy;
    *ox = tx + cos_r * lx - sin_r * ly;
    *oy = ty + sin_r * lx + cos_r * ly;
}

fn void emit_entity(
    DxfDocument* doc,
    DxfEntity* e,
    double bx, double by,
    double sx, double sy,
    double rot_rad,
    double tx, double ty,
    uint depth
) {
    int color = 7;
    bool dashed = false;
    if (e.layer_idx >= 0 && (uint)e.layer_idx < doc.layer_count) {
        color = doc.layers[e.layer_idx].color_aci;
        dashed = (color == 1 || color == 3); // CENTERLINE / FILLETS accent style
    }
    double cos_r = cad_math::dcos(rot_rad);
    double sin_r = cad_math::dsin(rot_rad);

    switch (e.kind) {
        case LINE:
            double x0; double y0; double x1; double y1;
            xform_pt(bx, by, sx, sy, cos_r, sin_r, tx, ty, e.x0, e.y0, &x0, &y0);
            xform_pt(bx, by, sx, sy, cos_r, sin_r, tx, ty, e.x1, e.y1, &x1, &y1);
            update_extents(doc, x0, y0);
            update_extents(doc, x1, y1);
            push_prim(doc, { PrimKind.PRIM_LINE, color, dashed, x0, y0, x1, y1, 0.0, 0.0, 0.0 });
        case CIRCLE:
            double cx; double cy;
            xform_pt(bx, by, sx, sy, cos_r, sin_r, tx, ty, e.x0, e.y0, &cx, &cy);
            double r = e.radius * cad_math::dabs(sx);
            update_extents(doc, cx - r, cy - r);
            update_extents(doc, cx + r, cy + r);
            push_prim(doc, { PrimKind.PRIM_CIRCLE, color, dashed, cx, cy, 0.0, 0.0, r, 0.0, cad_math::TWO_PI });
        case ARC:
            double acx; double acy;
            xform_pt(bx, by, sx, sy, cos_r, sin_r, tx, ty, e.x0, e.y0, &acx, &acy);
            double ar = e.radius * cad_math::dabs(sx);
            double a0 = e.start_deg * (cad_math::PI / 180.0) + rot_rad;
            double a1 = e.end_deg * (cad_math::PI / 180.0) + rot_rad;
            while (a1 < a0) a1 += cad_math::TWO_PI;
            update_extents(doc, acx - ar, acy - ar);
            update_extents(doc, acx + ar, acy + ar);
            push_prim(doc, { PrimKind.PRIM_ARC, color, dashed, acx, acy, 0.0, 0.0, ar, a0, a1 });
        case LWPOLYLINE:
        case POLYLINE:
            if (e.vert_count >= 2) {
                for (uint i = 0; i + 1 < e.vert_count; i++) {
                    PolyVert v0 = doc.poly_verts[e.vert_start + i];
                    PolyVert v1 = doc.poly_verts[e.vert_start + i + 1];
                    double px0; double py0; double px1; double py1;
                    xform_pt(bx, by, sx, sy, cos_r, sin_r, tx, ty, v0.x, v0.y, &px0, &py0);
                    xform_pt(bx, by, sx, sy, cos_r, sin_r, tx, ty, v1.x, v1.y, &px1, &py1);
                    emit_bulge_segment(doc, px0, py0, px1, py1, v0.bulge, color, dashed);
                }
                if (e.closed) {
                    PolyVert vlast = doc.poly_verts[e.vert_start + e.vert_count - 1];
                    PolyVert vfirst = doc.poly_verts[e.vert_start];
                    double px0; double py0; double px1; double py1;
                    xform_pt(bx, by, sx, sy, cos_r, sin_r, tx, ty, vlast.x, vlast.y, &px0, &py0);
                    xform_pt(bx, by, sx, sy, cos_r, sin_r, tx, ty, vfirst.x, vfirst.y, &px1, &py1);
                    emit_bulge_segment(doc, px0, py0, px1, py1, vlast.bulge, color, dashed);
                }
            }
        case INSERT:
            if (depth < 4) {
                int bidx = find_block(doc, &e.ref_name);
                if (bidx >= 0) {
                    DxfBlock blk = doc.blocks[bidx];
                    double ix; double iy;
                    xform_pt(bx, by, sx, sy, cos_r, sin_r, tx, ty, e.x0, e.y0, &ix, &iy);
                    double child_rot = rot_rad + e.rot_deg * (cad_math::PI / 180.0);
                    for (uint k = 0; k < blk.ent_count; k++) {
                        emit_entity(
                            doc,
                            &doc.block_ents[blk.ent_start + k],
                            blk.base_x, blk.base_y,
                            sx * e.scale_x, sy * e.scale_y,
                            child_rot,
                            ix, iy,
                            depth + 1
                        );
                    }
                }
            }
        case NONE:
            return;
    }
}

fn void expand_render_list(DxfDocument* doc) {
    doc.prim_count = 0;
    doc.has_extents = false;
    for (uint i = 0; i < doc.entity_count; i++) {
        emit_entity(doc, &doc.entities[i], 0.0, 0.0, 1.0, 1.0, 0.0, 0.0, 0.0, 0);
    }
}
