module fvar_avar;

import ot_reader;

const int MAX_AXES = 8;
const int MAX_SEG_MAPS = 16;

struct VariationAxis {
    uint tag;
    float min_val;
    float def_val;
    float max_val;
    ushort flags;
}

struct AvarPair {
    float from_coord;
    float to_coord;
}

struct AvarSegmentMap {
    int pair_count;
    AvarPair[MAX_SEG_MAPS] pairs;
}

struct Designspace {
    int axis_count;
    VariationAxis[MAX_AXES] axes;
    bool has_avar;
    AvarSegmentMap[MAX_AXES] seg_maps;
}

fn bool parse_fvar_avar(char* font_data, uint font_len, Designspace* ds) {
    ds.axis_count = 0;
    ds.has_avar = false;

    ot_reader::ByteSpan fvar;
    if (!ot_reader::find_sfnt_table(font_data, font_len, ot_reader::TAG_FVAR, &fvar)) {
        return false;
    }
    if (fvar.len < 16) return false;

    ushort axes_off = ot_reader::read_u16(fvar.ptr, 4);
    ushort axis_count = ot_reader::read_u16(fvar.ptr, 8);
    ushort axis_size = ot_reader::read_u16(fvar.ptr, 10);
    if ((int)axis_count > MAX_AXES || axis_size < 20) return false;
    if ((uint)axes_off + (uint)axis_count * (uint)axis_size > fvar.len) return false;

    ds.axis_count = (int)axis_count;
    for (int i = 0; i < (int)axis_count; i++) {
        uint off = (uint)axes_off + (uint)i * (uint)axis_size;
        ds.axes[i].tag = ot_reader::read_u32(fvar.ptr, off);
        ds.axes[i].min_val = ot_reader::read_fixed(fvar.ptr, off + 4);
        ds.axes[i].def_val = ot_reader::read_fixed(fvar.ptr, off + 8);
        ds.axes[i].max_val = ot_reader::read_fixed(fvar.ptr, off + 12);
        ds.axes[i].flags = ot_reader::read_u16(fvar.ptr, off + 16);
    }

    ot_reader::ByteSpan avar;
    if (ot_reader::find_sfnt_table(font_data, font_len, ot_reader::TAG_AVAR, &avar) && avar.len >= 8) {
        ushort avar_axes = ot_reader::read_u16(avar.ptr, 6);
        if ((int)avar_axes == ds.axis_count) {
            uint pos = 8;
            bool ok = true;
            for (int i = 0; i < ds.axis_count; i++) {
                if (pos + 2 > avar.len) { ok = false; break; }
                ushort cnt = ot_reader::read_u16(avar.ptr, pos);
                pos += 2;
                if ((int)cnt > MAX_SEG_MAPS || pos + (uint)cnt * 4 > avar.len) { ok = false; break; }
                ds.seg_maps[i].pair_count = (int)cnt;
                for (int j = 0; j < (int)cnt; j++) {
                    ds.seg_maps[i].pairs[j].from_coord = ot_reader::read_f2dot14(avar.ptr, pos);
                    ds.seg_maps[i].pairs[j].to_coord = ot_reader::read_f2dot14(avar.ptr, pos + 2);
                    pos += 4;
                }
            }
            ds.has_avar = ok;
        }
    }
    return true;
}

fn float apply_avar_map(AvarSegmentMap* map, float v) {
    int n = map.pair_count;
    if (n <= 0) return v;
    if (v <= map.pairs[0].from_coord) return map.pairs[0].to_coord;
    if (v >= map.pairs[n - 1].from_coord) return map.pairs[n - 1].to_coord;

    for (int i = 1; i < n; i++) {
        float f0 = map.pairs[i - 1].from_coord;
        float f1 = map.pairs[i].from_coord;
        if (v <= f1) {
            float t0 = map.pairs[i - 1].to_coord;
            float t1 = map.pairs[i].to_coord;
            if (ot_reader::abs_f32(f1 - f0) < 1e-7f) return t1;
            float u = (v - f0) / (f1 - f0);
            return t0 + u * (t1 - t0);
        }
    }
    return v;
}

fn void normalize_coords(Designspace* ds, float* user_coords, float* out_norm) {
    for (int i = 0; i < ds.axis_count; i++) {
        VariationAxis* ax = &ds.axes[i];
        float v = ot_reader::clamp_f32(user_coords[i], ax.min_val, ax.max_val);
        float n = 0.0f;
        if (v < ax.def_val) {
            float denom = ax.def_val - ax.min_val;
            n = denom > 1e-6f ? (v - ax.def_val) / denom : 0.0f;
        } else if (v > ax.def_val) {
            float denom = ax.max_val - ax.def_val;
            n = denom > 1e-6f ? (v - ax.def_val) / denom : 0.0f;
        }
        n = ot_reader::clamp_f32(n, -1.0f, 1.0f);
        if (ds.has_avar) {
            n = apply_avar_map(&ds.seg_maps[i], n);
            n = ot_reader::clamp_f32(n, -1.0f, 1.0f);
        }
        out_norm[i] = n;
    }
}
