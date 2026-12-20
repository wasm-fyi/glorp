#include "mvt.hpp"
#include "glorp_shim.h"
#include "yyjson.h"
#include "xxhash.h"
#include <string.h>

namespace mvt {

static constexpr size_t KV_HASH_SLOTS = 1024;
static constexpr size_t MAX_KEYS = 256;
static constexpr size_t MAX_VALUES = 512;
static constexpr size_t MAX_POINTS = 2048;
static constexpr size_t MAX_RINGS = 16;

void ProtoBuf::reset(uint8_t* buf, size_t capacity) {
    data = buf;
    len = 0;
    cap = capacity;
}

void ProtoBuf::write_varint(uint64_t v) {
    while (v >= 0x80u) {
        if (len < cap) data[len++] = static_cast<uint8_t>((v & 0x7Fu) | 0x80u);
        v >>= 7;
    }
    if (len < cap) data[len++] = static_cast<uint8_t>(v);
}

void ProtoBuf::write_svarint(int64_t v) {
    uint64_t zz = (static_cast<uint64_t>(v) << 1) ^ static_cast<uint64_t>(v >> 63);
    write_varint(zz);
}

void ProtoBuf::write_tag(uint32_t field_num, uint32_t wire_type) {
    write_varint((static_cast<uint64_t>(field_num) << 3) | (wire_type & 7u));
}

void ProtoBuf::write_bytes(uint32_t field_num, const uint8_t* src, size_t n) {
    write_tag(field_num, 2);
    write_varint(static_cast<uint64_t>(n));
    if (len + n <= cap && n > 0) {
        memcpy(data + len, src, n);
        len += n;
    }
}

void ProtoBuf::write_packed_u32(uint32_t field_num, const uint32_t* vals, size_t count) {
    if (count == 0) return;
    uint8_t tmp[512 * 5];
    ProtoBuf sub;
    sub.reset(tmp, sizeof(tmp));
    for (size_t i = 0; i < count; i++) {
        sub.write_varint(vals[i]);
    }
    write_bytes(field_num, sub.data, sub.len);
}

void ProtoBuf::write_fixed32(uint32_t v) {
    if (len + 4 <= cap) {
        memcpy(data + len, &v, 4);
        len += 4;
    }
}

void ProtoBuf::write_fixed64(uint64_t v) {
    if (len + 8 <= cap) {
        memcpy(data + len, &v, 8);
        len += 8;
    }
}

struct KeyEntry {
    const char* ptr;
    uint32_t len;
    uint32_t hash;
};

struct LayerTables {
    KeyEntry keys[MAX_KEYS];
    uint32_t num_keys;
    int32_t key_slots[KV_HASH_SLOTS];

    MvtValue vals[MAX_VALUES];
    uint32_t num_vals;
    int32_t val_slots[KV_HASH_SLOTS];

    void reset() {
        num_keys = 0;
        num_vals = 0;
        for (size_t i = 0; i < KV_HASH_SLOTS; i++) {
            key_slots[i] = -1;
            val_slots[i] = -1;
        }
    }

    uint32_t intern_key(const char* s, uint32_t slen) {
        uint32_t h = XXH32(s, slen, 0x9E3779B9u);
        uint32_t mask = static_cast<uint32_t>(KV_HASH_SLOTS - 1);
        uint32_t idx = h & mask;
        while (key_slots[idx] >= 0) {
            uint32_t ki = static_cast<uint32_t>(key_slots[idx]);
            if (keys[ki].hash == h && keys[ki].len == slen &&
                (slen == 0 || memcmp(keys[ki].ptr, s, slen) == 0)) {
                return ki;
            }
            idx = (idx + 1u) & mask;
        }
        if (num_keys >= MAX_KEYS) return 0;
        uint32_t ki = num_keys++;
        keys[ki].ptr = s;
        keys[ki].len = slen;
        keys[ki].hash = h;
        key_slots[idx] = static_cast<int32_t>(ki);
        return ki;
    }

    static uint32_t hash_value(const MvtValue& v) {
        uint32_t h = static_cast<uint32_t>(v.kind) * 0x85EBCA6Bu;
        if (v.kind == VAL_STRING) {
            return XXH32(v.str_ptr, v.str_len, h);
        }
        return XXH32(&v.u64, 8, h);
    }

    static bool values_equal(const MvtValue& a, const MvtValue& b) {
        if (a.kind != b.kind) return false;
        if (a.kind == VAL_STRING) {
            return a.str_len == b.str_len &&
                   (a.str_len == 0 || memcmp(a.str_ptr, b.str_ptr, a.str_len) == 0);
        }
        if (a.kind == VAL_FLOAT) return a.f32 == b.f32;
        if (a.kind == VAL_DOUBLE) return a.f64 == b.f64;
        if (a.kind == VAL_BOOL) return a.b == b.b;
        return a.u64 == b.u64;
    }

    uint32_t intern_value(const MvtValue& v) {
        uint32_t h = hash_value(v);
        uint32_t mask = static_cast<uint32_t>(KV_HASH_SLOTS - 1);
        uint32_t idx = h & mask;
        while (val_slots[idx] >= 0) {
            uint32_t vi = static_cast<uint32_t>(val_slots[idx]);
            if (values_equal(vals[vi], v)) return vi;
            idx = (idx + 1u) & mask;
        }
        if (num_vals >= MAX_VALUES) return 0;
        uint32_t vi = num_vals++;
        vals[vi] = v;
        val_slots[idx] = static_cast<int32_t>(vi);
        return vi;
    }
};

static size_t parse_ring_coords(yyjson_val* arr, Point2f* out_pts, size_t max_pts) {
    size_t count = 0;
    size_t idx, max;
    yyjson_val* coord;
    yyjson_arr_foreach(arr, idx, max, coord) {
        if (count >= max_pts) break;
        yyjson_val* x_val = yyjson_arr_get(coord, 0);
        yyjson_val* y_val = yyjson_arr_get(coord, 1);
        if (!x_val || !y_val) continue;
        out_pts[count].x = static_cast<float>(yyjson_get_num(x_val));
        out_pts[count].y = static_cast<float>(yyjson_get_num(y_val));
        count++;
    }
    return count;
}

static void encode_value_msg(ProtoBuf& out, const MvtValue& v) {
    switch (v.kind) {
        case VAL_STRING:
            out.write_bytes(1, reinterpret_cast<const uint8_t*>(v.str_ptr), v.str_len);
            break;
        case VAL_FLOAT:
            out.write_tag(2, 5);
            {
                uint32_t bits = 0;
                memcpy(&bits, &v.f32, 4);
                out.write_fixed32(bits);
            }
            break;
        case VAL_DOUBLE:
            out.write_tag(3, 1);
            {
                uint64_t bits = 0;
                memcpy(&bits, &v.f64, 8);
                out.write_fixed64(bits);
            }
            break;
        case VAL_INT:
            out.write_tag(4, 0);
            out.write_varint(static_cast<uint64_t>(v.i64));
            break;
        case VAL_UINT:
            out.write_tag(5, 0);
            out.write_varint(v.u64);
            break;
        case VAL_SINT:
            out.write_tag(6, 0);
            out.write_svarint(v.i64);
            break;
        case VAL_BOOL:
            out.write_tag(7, 0);
            out.write_varint(v.b ? 1u : 0u);
            break;
    }
}

bool encode_geojson_layer_and_verify(
    const char* layer_name,
    const char* geojson,
    size_t geojson_len,
    uint8_t* out_tile,
    size_t out_cap,
    size_t* out_len,
    DecodedStats* stats
) {
    yyjson_doc* doc = yyjson_read(geojson, geojson_len, 0);
    if (!doc) return false;
    yyjson_val* root = yyjson_doc_get_root(doc);
    yyjson_val* feats = yyjson_obj_get(root, "features");
    if (!feats || !yyjson_is_arr(feats)) {
        yyjson_doc_free(doc);
        return false;
    }

    auto* tables = static_cast<LayerTables*>(glorp_malloc(sizeof(LayerTables)));
    auto* fbuf = static_cast<uint8_t*>(glorp_malloc(65536));
    auto* lbuf = static_cast<uint8_t*>(glorp_malloc(98304));
    auto* fpts = static_cast<Point2f*>(glorp_malloc(sizeof(Point2f) * MAX_POINTS));
    auto* ipts = static_cast<Point2i*>(glorp_malloc(sizeof(Point2i) * MAX_POINTS));
    auto* cmds = static_cast<uint32_t*>(glorp_malloc(sizeof(uint32_t) * (MAX_POINTS * 2 + 64)));
    if (!tables || !fbuf || !lbuf || !fpts || !ipts || !cmds) {
        yyjson_doc_free(doc);
        return false;
    }
    tables->reset();

    ProtoBuf layer_pb;
    layer_pb.reset(lbuf, 98304);

    // Layer.version = 2 (field 15, varint)
    layer_pb.write_tag(15, 0);
    layer_pb.write_varint(2);
    // Layer.name (field 1)
    layer_pb.write_bytes(1, reinterpret_cast<const uint8_t*>(layer_name), strlen(layer_name));
    // Layer.extent = 4096 (field 5, varint)
    layer_pb.write_tag(5, 0);
    layer_pb.write_varint(static_cast<uint64_t>(MVT_EXTENT));

    size_t idx, max;
    yyjson_val* feat;
    uint32_t auto_id = 1;
    yyjson_arr_foreach(feats, idx, max, feat) {
        yyjson_val* geom = yyjson_obj_get(feat, "geometry");
        if (!geom) continue;
        yyjson_val* gtype_v = yyjson_obj_get(geom, "type");
        yyjson_val* coords_v = yyjson_obj_get(geom, "coordinates");
        if (!gtype_v || !coords_v) continue;
        const char* gtype = yyjson_get_str(gtype_v);
        if (!gtype) continue;

        uint32_t tags[128];
        size_t num_tags = 0;
        yyjson_val* props = yyjson_obj_get(feat, "properties");
        if (props && yyjson_is_obj(props)) {
            yyjson_val* pk;
            yyjson_val* pv;
            size_t pidx, pmax;
            yyjson_obj_foreach(props, pidx, pmax, pk, pv) {
                if (num_tags + 2 > 128) break;
                const char* ks = yyjson_get_str(pk);
                size_t kl = yyjson_get_len(pk);
                uint32_t ki = tables->intern_key(ks, static_cast<uint32_t>(kl));

                MvtValue mv{};
                if (yyjson_is_str(pv)) {
                    mv.kind = VAL_STRING;
                    mv.str_ptr = yyjson_get_str(pv);
                    mv.str_len = static_cast<uint32_t>(yyjson_get_len(pv));
                } else if (yyjson_is_bool(pv)) {
                    mv.kind = VAL_BOOL;
                    mv.b = yyjson_get_bool(pv);
                } else if (yyjson_is_int(pv)) {
                    int64_t iv = yyjson_get_sint(pv);
                    if (iv < 0) {
                        mv.kind = VAL_SINT;
                        mv.i64 = iv;
                    } else {
                        mv.kind = VAL_INT;
                        mv.i64 = iv;
                    }
                } else if (yyjson_is_real(pv)) {
                    mv.kind = VAL_DOUBLE;
                    mv.f64 = yyjson_get_real(pv);
                } else {
                    continue;
                }
                uint32_t vi = tables->intern_value(mv);
                tags[num_tags++] = ki;
                tags[num_tags++] = vi;
            }
        }

        GeomType mvt_type = GEOM_UNKNOWN;
        size_t cmd_len = 0;
        if (strcmp(gtype, "Point") == 0) {
            yyjson_val* xv = yyjson_arr_get(coords_v, 0);
            yyjson_val* yv = yyjson_arr_get(coords_v, 1);
            if (xv && yv) {
                fpts[0].x = static_cast<float>(yyjson_get_num(xv));
                fpts[0].y = static_cast<float>(yyjson_get_num(yv));
                quantize_points_simd(fpts, ipts, 1, MVT_EXTENT);
                mvt_type = GEOM_POINT;
                cmd_len = encode_point_commands(ipts, 1, cmds, MAX_POINTS * 2 + 64);
            }
        } else if (strcmp(gtype, "LineString") == 0) {
            size_t n = parse_ring_coords(coords_v, fpts, MAX_POINTS);
            if (n >= 2) {
                quantize_points_simd(fpts, ipts, n, MVT_EXTENT);
                mvt_type = GEOM_LINESTRING;
                cmd_len = encode_linestring_commands(ipts, n, cmds, MAX_POINTS * 2 + 64);
            }
        } else if (strcmp(gtype, "Polygon") == 0) {
            const Point2i* ring_ptrs[MAX_RINGS];
            size_t ring_counts[MAX_RINGS];
            size_t num_rings = 0;
            size_t offset = 0;
            size_t ridx, rmax;
            yyjson_val* ring_v;
            yyjson_arr_foreach(coords_v, ridx, rmax, ring_v) {
                if (num_rings >= MAX_RINGS) break;
                size_t n = parse_ring_coords(ring_v, fpts + offset, MAX_POINTS - offset);
                if (n < 3) continue;
                quantize_points_simd(fpts + offset, ipts + offset, n, MVT_EXTENT);
                // MVT spec: exterior ring (0) is CW (+area2), interior holes (>0) are CCW (-area2).
                enforce_ring_winding(ipts + offset, n, num_rings == 0);
                ring_ptrs[num_rings] = ipts + offset;
                ring_counts[num_rings] = n;
                num_rings++;
                offset += n;
            }
            if (num_rings > 0) {
                mvt_type = GEOM_POLYGON;
                cmd_len = encode_polygon_commands(ring_ptrs, ring_counts, num_rings, cmds, MAX_POINTS * 2 + 64);
            }
        }

        if (mvt_type == GEOM_UNKNOWN || cmd_len == 0) continue;

        ProtoBuf feat_pb;
        feat_pb.reset(fbuf, 65536);
        uint64_t fid = auto_id++;
        yyjson_val* id_v = yyjson_obj_get(feat, "id");
        if (id_v && yyjson_is_uint(id_v)) fid = yyjson_get_uint(id_v);
        feat_pb.write_tag(1, 0);
        feat_pb.write_varint(fid);
        feat_pb.write_packed_u32(2, tags, num_tags);
        feat_pb.write_tag(3, 0);
        feat_pb.write_varint(static_cast<uint64_t>(mvt_type));
        feat_pb.write_packed_u32(4, cmds, cmd_len);

        layer_pb.write_bytes(2, feat_pb.data, feat_pb.len);
    }

    // Write deduplicated keys (field 3)
    for (uint32_t i = 0; i < tables->num_keys; i++) {
        layer_pb.write_bytes(
            3,
            reinterpret_cast<const uint8_t*>(tables->keys[i].ptr),
            tables->keys[i].len
        );
    }

    // Write deduplicated values (field 4)
    uint8_t vtmp[512];
    for (uint32_t i = 0; i < tables->num_vals; i++) {
        ProtoBuf val_pb;
        val_pb.reset(vtmp, sizeof(vtmp));
        encode_value_msg(val_pb, tables->vals[i]);
        layer_pb.write_bytes(4, val_pb.data, val_pb.len);
    }

    ProtoBuf tile_pb;
    tile_pb.reset(out_tile, out_cap);
    tile_pb.write_bytes(3, layer_pb.data, layer_pb.len);

    yyjson_doc_free(doc);
    *out_len = tile_pb.len;
    return decode_mvt_tile(out_tile, tile_pb.len, stats);
}

static bool read_varint(const uint8_t* buf, size_t len, size_t* pos, uint64_t* out) {
    uint64_t res = 0;
    uint32_t shift = 0;
    while (*pos < len) {
        uint8_t b = buf[(*pos)++];
        res |= static_cast<uint64_t>(b & 0x7Fu) << shift;
        if ((b & 0x80u) == 0) {
            *out = res;
            return true;
        }
        shift += 7;
        if (shift >= 64) return false;
    }
    return false;
}

static bool skip_field(const uint8_t* buf, size_t len, size_t* pos, uint32_t wire_type) {
    uint64_t v = 0;
    switch (wire_type) {
        case 0: return read_varint(buf, len, pos, &v);
        case 1:
            if (*pos + 8 > len) return false;
            *pos += 8;
            return true;
        case 2:
            if (!read_varint(buf, len, pos, &v)) return false;
            if (*pos + v > len) return false;
            *pos += static_cast<size_t>(v);
            return true;
        case 5:
            if (*pos + 4 > len) return false;
            *pos += 4;
            return true;
        default:
            return false;
    }
}

static bool decode_feature(const uint8_t* buf, size_t len, DecodedStats* stats) {
    size_t pos = 0;
    uint64_t fid = 0;
    uint32_t gtype = 0;
    uint64_t h = stats->content_hash;

    Point2i ring_pts[512];
    size_t ring_len = 0;
    int32_t cx = 0;
    int32_t cy = 0;

    while (pos < len) {
        uint64_t tag = 0;
        if (!read_varint(buf, len, &pos, &tag)) return false;
        uint32_t fnum = static_cast<uint32_t>(tag >> 3);
        uint32_t wtype = static_cast<uint32_t>(tag & 7u);
        if (fnum == 1 && wtype == 0) {
            if (!read_varint(buf, len, &pos, &fid)) return false;
            h = glorp_fnv1a64_u64(h, fid);
        } else if (fnum == 3 && wtype == 0) {
            uint64_t gt = 0;
            if (!read_varint(buf, len, &pos, &gt)) return false;
            gtype = static_cast<uint32_t>(gt);
            h = glorp_fnv1a64_u64(h, gtype);
        } else if (fnum == 2 && wtype == 2) {
            uint64_t blen = 0;
            if (!read_varint(buf, len, &pos, &blen) || pos + blen > len) return false;
            size_t end = pos + static_cast<size_t>(blen);
            while (pos < end) {
                uint64_t kv = 0;
                if (!read_varint(buf, end, &pos, &kv)) return false;
                h = glorp_fnv1a64_u64(h, kv);
            }
        } else if (fnum == 4 && wtype == 2) {
            uint64_t blen = 0;
            if (!read_varint(buf, len, &pos, &blen) || pos + blen > len) return false;
            size_t end = pos + static_cast<size_t>(blen);
            while (pos < end) {
                uint64_t cmd_int = 0;
                if (!read_varint(buf, end, &pos, &cmd_int)) return false;
                uint32_t cmd_id = static_cast<uint32_t>(cmd_int & 7u);
                uint32_t cmd_cnt = static_cast<uint32_t>(cmd_int >> 3);
                stats->total_commands++;
                h = glorp_fnv1a64_u64(h, cmd_int);

                if (cmd_id == CMD_MOVE_TO || cmd_id == CMD_LINE_TO) {
                    if (cmd_id == CMD_MOVE_TO && ring_len >= 3) {
                        stats->sum_signed_area2 += ring_signed_area2(ring_pts, ring_len);
                        ring_len = 0;
                    }
                    for (uint32_t k = 0; k < cmd_cnt; k++) {
                        uint64_t ux = 0, uy = 0;
                        if (!read_varint(buf, end, &pos, &ux)) return false;
                        if (!read_varint(buf, end, &pos, &uy)) return false;
                        cx += unzigzag32(static_cast<uint32_t>(ux));
                        cy += unzigzag32(static_cast<uint32_t>(uy));
                        stats->total_vertices++;
                        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(static_cast<uint32_t>(cx)));
                        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(static_cast<uint32_t>(cy)));
                        if (ring_len < 512) {
                            ring_pts[ring_len++] = Point2i{cx, cy};
                        }
                    }
                } else if (cmd_id == CMD_CLOSE_PATH) {
                    if (gtype == GEOM_POLYGON && ring_len >= 3) {
                        stats->sum_signed_area2 += ring_signed_area2(ring_pts, ring_len);
                    }
                    ring_len = 0;
                } else {
                    return false;
                }
            }
        } else {
            if (!skip_field(buf, len, &pos, wtype)) return false;
        }
    }
    stats->feature_count++;
    stats->content_hash = h;
    return true;
}

static bool decode_layer(const uint8_t* buf, size_t len, DecodedStats* stats) {
    size_t pos = 0;
    while (pos < len) {
        uint64_t tag = 0;
        if (!read_varint(buf, len, &pos, &tag)) return false;
        uint32_t fnum = static_cast<uint32_t>(tag >> 3);
        uint32_t wtype = static_cast<uint32_t>(tag & 7u);
        if (wtype == 2) {
            uint64_t blen = 0;
            if (!read_varint(buf, len, &pos, &blen) || pos + blen > len) return false;
            const uint8_t* sub = buf + pos;
            size_t slen = static_cast<size_t>(blen);
            pos += slen;
            if (fnum == 1) {
                stats->content_hash = glorp_fnv1a64_bytes(stats->content_hash, sub, slen);
            } else if (fnum == 2) {
                if (!decode_feature(sub, slen, stats)) return false;
            } else if (fnum == 3) {
                stats->key_count++;
                stats->content_hash = glorp_fnv1a64_bytes(stats->content_hash, sub, slen);
            } else if (fnum == 4) {
                stats->value_count++;
                stats->content_hash = glorp_fnv1a64_bytes(stats->content_hash, sub, slen);
            }
        } else {
            uint64_t v = 0;
            if (wtype == 0) {
                if (!read_varint(buf, len, &pos, &v)) return false;
                stats->content_hash = glorp_fnv1a64_u64(stats->content_hash, v);
            } else {
                if (!skip_field(buf, len, &pos, wtype)) return false;
            }
        }
    }
    stats->layer_count++;
    return true;
}

bool decode_mvt_tile(const uint8_t* buf, size_t len, DecodedStats* stats) {
    memset(stats, 0, sizeof(*stats));
    stats->content_hash = glorp_fnv1a64_init();
    size_t pos = 0;
    while (pos < len) {
        uint64_t tag = 0;
        if (!read_varint(buf, len, &pos, &tag)) return false;
        uint32_t fnum = static_cast<uint32_t>(tag >> 3);
        uint32_t wtype = static_cast<uint32_t>(tag & 7u);
        if (fnum == 3 && wtype == 2) {
            uint64_t blen = 0;
            if (!read_varint(buf, len, &pos, &blen) || pos + blen > len) return false;
            if (!decode_layer(buf + pos, static_cast<size_t>(blen), stats)) return false;
            pos += static_cast<size_t>(blen);
        } else {
            if (!skip_field(buf, len, &pos, wtype)) return false;
        }
    }
    return stats->layer_count > 0;
}

} // namespace mvt
