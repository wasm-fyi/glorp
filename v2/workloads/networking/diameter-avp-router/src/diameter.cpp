#include "diameter.hpp"
#include "glorp_shim.h"

#define XXH_NO_STREAM
#define XXH_INLINE_ALL
#define XXH_VECTOR 0
#define XXH_HAS_INCLUDE(x) 0
#include "xxhash.h"

#include <string.h>

namespace diameter {

namespace {

inline void write_be24(uint8_t *p, uint32_t v) {
    p[0] = static_cast<uint8_t>(v >> 16);
    p[1] = static_cast<uint8_t>(v >> 8);
    p[2] = static_cast<uint8_t>(v);
}

inline void write_be32(uint8_t *p, uint32_t v) {
    p[0] = static_cast<uint8_t>(v >> 24);
    p[1] = static_cast<uint8_t>(v >> 16);
    p[2] = static_cast<uint8_t>(v >> 8);
    p[3] = static_cast<uint8_t>(v);
}

inline void write_be64(uint8_t *p, uint64_t v) {
    write_be32(p, static_cast<uint32_t>(v >> 32));
    write_be32(p + 4, static_cast<uint32_t>(v));
}

inline uint32_t read_be24(const uint8_t *p) {
    return (static_cast<uint32_t>(p[0]) << 16) |
           (static_cast<uint32_t>(p[1]) << 8) |
            static_cast<uint32_t>(p[2]);
}

inline uint32_t read_be32(const uint8_t *p) {
    return (static_cast<uint32_t>(p[0]) << 24) |
           (static_cast<uint32_t>(p[1]) << 16) |
           (static_cast<uint32_t>(p[2]) << 8) |
            static_cast<uint32_t>(p[3]);
}

inline uint64_t read_be64(const uint8_t *p) {
    return (static_cast<uint64_t>(read_be32(p)) << 32) |
            static_cast<uint64_t>(read_be32(p + 4));
}

inline size_t align4(size_t n) {
    return (n + 3u) & ~size_t(3u);
}

inline char ascii_lower(char c) {
    return (c >= 'A' && c <= 'Z') ? static_cast<char>(c + 32) : c;
}

} // namespace

AvpWriter::AvpWriter(uint8_t *buf, size_t cap) : buf_(buf), cap_(cap), pos_(0) {}

void AvpWriter::begin_message(uint8_t flags, uint32_t cmd_code, uint32_t app_id,
                              uint32_t hbh_id, uint32_t e2e_id) {
    pos_ = 0;
    if (cap_ < 20) return;
    buf_[0] = 1; // Diameter version 1
    write_be24(buf_ + 1, 20);
    buf_[4] = flags;
    write_be24(buf_ + 5, cmd_code);
    write_be32(buf_ + 8, app_id);
    write_be32(buf_ + 12, hbh_id);
    write_be32(buf_ + 16, e2e_id);
    pos_ = 20;
}

size_t AvpWriter::finish_message() {
    if (pos_ >= 20) {
        write_be24(buf_ + 1, static_cast<uint32_t>(pos_));
    }
    return pos_;
}

void AvpWriter::write_avp_bytes(uint32_t code, uint8_t flags, uint32_t vendor_id,
                                const uint8_t *payload, size_t len) {
    const size_t hdr_len = (flags & AVP_FLAG_VENDOR) ? 12u : 8u;
    const size_t total = hdr_len + len;
    const size_t padded = align4(total);
    if (pos_ + padded > cap_) return;

    write_be32(buf_ + pos_, code);
    buf_[pos_ + 4] = flags;
    write_be24(buf_ + pos_ + 5, static_cast<uint32_t>(total));
    if (flags & AVP_FLAG_VENDOR) {
        write_be32(buf_ + pos_ + 8, vendor_id);
    }
    if (len > 0 && payload != nullptr) {
        memcpy(buf_ + pos_ + hdr_len, payload, len);
    }
    for (size_t i = total; i < padded; i++) {
        buf_[pos_ + i] = 0;
    }
    pos_ += padded;
}

void AvpWriter::write_avp_str(uint32_t code, uint8_t flags, uint32_t vendor_id,
                              const char *str, size_t len) {
    write_avp_bytes(code, flags, vendor_id, reinterpret_cast<const uint8_t *>(str), len);
}

void AvpWriter::write_avp_u32(uint32_t code, uint8_t flags, uint32_t vendor_id, uint32_t v) {
    uint8_t tmp[4];
    write_be32(tmp, v);
    write_avp_bytes(code, flags, vendor_id, tmp, 4);
}

void AvpWriter::write_avp_i32(uint32_t code, uint8_t flags, uint32_t vendor_id, int32_t v) {
    write_avp_u32(code, flags, vendor_id, static_cast<uint32_t>(v));
}

void AvpWriter::write_avp_u64(uint32_t code, uint8_t flags, uint32_t vendor_id, uint64_t v) {
    uint8_t tmp[8];
    write_be64(tmp, v);
    write_avp_bytes(code, flags, vendor_id, tmp, 8);
}

size_t AvpWriter::begin_grouped(uint32_t code, uint8_t flags, uint32_t vendor_id) {
    const size_t hdr_len = (flags & AVP_FLAG_VENDOR) ? 12u : 8u;
    const size_t start = pos_;
    if (pos_ + hdr_len > cap_) return start;
    write_be32(buf_ + pos_, code);
    buf_[pos_ + 4] = flags;
    write_be24(buf_ + pos_ + 5, static_cast<uint32_t>(hdr_len));
    if (flags & AVP_FLAG_VENDOR) {
        write_be32(buf_ + pos_ + 8, vendor_id);
    }
    pos_ += hdr_len;
    return start;
}

void AvpWriter::end_grouped(size_t start_offset) {
    if (pos_ < start_offset + 8) return;
    const size_t total = pos_ - start_offset;
    write_be24(buf_ + start_offset + 5, static_cast<uint32_t>(total));
}

void DiameterRouter::init(const char *local_host, size_t local_host_len) {
    memset(routes_, 0, sizeof(routes_));
    memset(tx_table_, 0, sizeof(tx_table_));
    local_host_len_ = static_cast<uint8_t>(local_host_len < 47 ? local_host_len : 47);
    memcpy(local_host_, local_host, local_host_len_);
    local_host_[local_host_len_] = '\0';
    next_hbh_ = 0x10000001u;
}

uint64_t DiameterRouter::hash_route(uint32_t app_id, const char *realm, size_t len) {
    char norm[64];
    const size_t n = len < 60 ? len : 60;
    for (size_t i = 0; i < n; i++) {
        norm[i] = ascii_lower(realm[i]);
    }
    write_be32(reinterpret_cast<uint8_t *>(norm + n), app_id);
    return XXH64(norm, n + 4, 0x9E3779B97F4A7C15ULL);
}

bool DiameterRouter::add_route(uint32_t app_id, const char *realm, size_t realm_len,
                               const char *next_hop, size_t next_hop_len,
                               uint16_t peer_id, uint16_t metric) {
    const uint64_t kh = hash_route(app_id, realm, realm_len);
    size_t idx = static_cast<size_t>(kh) & (ROUTE_SLOTS - 1);
    for (size_t probe = 0; probe < ROUTE_SLOTS; probe++) {
        RouteEntry &e = routes_[(idx + probe) & (ROUTE_SLOTS - 1)];
        if (!e.occupied || (e.key_hash == kh && e.app_id == app_id && e.realm_len == realm_len)) {
            if (e.occupied && e.metric <= metric) return true;
            e.key_hash = kh;
            e.app_id = app_id;
            e.peer_id = peer_id;
            e.metric = metric;
            e.realm_len = static_cast<uint8_t>(realm_len < 47 ? realm_len : 47);
            for (size_t i = 0; i < e.realm_len; i++) e.realm[i] = ascii_lower(realm[i]);
            e.realm[e.realm_len] = '\0';
            e.next_hop_len = static_cast<uint8_t>(next_hop_len < 47 ? next_hop_len : 47);
            memcpy(e.next_hop, next_hop, e.next_hop_len);
            e.next_hop[e.next_hop_len] = '\0';
            e.occupied = true;
            return true;
        }
    }
    return false;
}

const RouteEntry *DiameterRouter::lookup_route(uint32_t app_id, const char *realm, size_t len) const {
    const uint64_t kh = hash_route(app_id, realm, len);
    const size_t idx = static_cast<size_t>(kh) & (ROUTE_SLOTS - 1);
    for (size_t probe = 0; probe < ROUTE_SLOTS; probe++) {
        const RouteEntry &e = routes_[(idx + probe) & (ROUTE_SLOTS - 1)];
        if (!e.occupied) break;
        if (e.key_hash == kh && e.app_id == app_id && e.realm_len == len) {
            bool eq = true;
            for (size_t i = 0; i < len; i++) {
                if (ascii_lower(realm[i]) != e.realm[i]) { eq = false; break; }
            }
            if (eq) return &e;
        }
    }
    // Fallback to BASE application default realm route if specific app_id didn't match
    if (app_id != APP_BASE) {
        return lookup_route(APP_BASE, realm, len);
    }
    return nullptr;
}

bool DiameterRouter::is_grouped_avp(uint32_t code, uint32_t vendor_id) {
    if (vendor_id == 0) {
        switch (code) {
        case AVP_VENDOR_SPEC_APP_ID:
        case AVP_PROXY_INFO:
        case AVP_SUBSCRIPTION_ID:
        case AVP_MULTI_SERVICES_CC:
        case AVP_REQ_SERVICE_UNIT:
        case AVP_GRANTED_SERVICE_UNIT:
        case 279: // Failed-AVP
            return true;
        default:
            return false;
        }
    }
    return false;
}

bool DiameterRouter::is_known_mandatory_avp(uint32_t code, uint32_t vendor_id) {
    if (vendor_id == 0) {
        switch (code) {
        case AVP_SESSION_ID:
        case AVP_ORIGIN_HOST:
        case AVP_ORIGIN_REALM:
        case AVP_DESTINATION_REALM:
        case AVP_DESTINATION_HOST:
        case AVP_RESULT_CODE:
        case AVP_AUTH_APP_ID:
        case AVP_VENDOR_ID:
        case AVP_VENDOR_SPEC_APP_ID:
        case AVP_ROUTE_RECORD:
        case AVP_PROXY_INFO:
        case AVP_PROXY_HOST:
        case AVP_PROXY_STATE:
        case AVP_CC_REQUEST_TYPE:
        case AVP_CC_REQUEST_NUMBER:
        case AVP_SUBSCRIPTION_ID:
        case AVP_SUBSCRIPTION_ID_TYPE:
        case AVP_SUBSCRIPTION_ID_DATA:
        case AVP_MULTI_SERVICES_CC:
        case AVP_REQ_SERVICE_UNIT:
        case AVP_GRANTED_SERVICE_UNIT:
        case AVP_CC_TOTAL_OCTETS:
        case AVP_CC_TIME:
        case AVP_RATING_GROUP:
            return true;
        default:
            return false;
        }
    }
    if (vendor_id == VENDOR_3GPP && code == AVP_SIGNED_QUOTA_DELTA) {
        return true;
    }
    return false;
}

bool DiameterRouter::parse_avps(const uint8_t *buf, size_t len, ParsedSummary *out) const {
    if (len < 20 || buf[0] != 1) {
        out->result_code = DIAMETER_INVALID_AVP_LENGTH;
        return false;
    }
    out->hdr.version  = buf[0];
    out->hdr.length   = read_be24(buf + 1);
    out->hdr.flags    = buf[4];
    out->hdr.cmd_code = read_be24(buf + 5);
    out->hdr.app_id   = read_be32(buf + 8);
    out->hdr.hbh_id   = read_be32(buf + 12);
    out->hdr.e2e_id   = read_be32(buf + 16);

    if (out->hdr.length > len || out->hdr.length < 20 || (out->hdr.length & 3u) != 0) {
        out->result_code = DIAMETER_INVALID_AVP_LENGTH;
        return false;
    }

    static constexpr size_t MAX_STACK = 8;
    AvpCursorFrame stack[MAX_STACK];
    size_t sp = 1;
    stack[0] = {20, out->hdr.length, 0};

    while (sp > 0) {
        AvpCursorFrame &top = stack[sp - 1];
        if (top.offset >= top.end) {
            sp--;
            continue;
        }
        if (top.offset + 8 > top.end) {
            out->result_code = DIAMETER_INVALID_AVP_LENGTH;
            return false;
        }

        const uint32_t code = read_be32(buf + top.offset);
        const uint8_t flags = buf[top.offset + 4];
        const uint32_t avp_len = read_be24(buf + top.offset + 5);
        const size_t hdr_len = (flags & AVP_FLAG_VENDOR) ? 12u : 8u;
        if (avp_len < hdr_len || top.offset + avp_len > top.end) {
            out->result_code = DIAMETER_INVALID_AVP_LENGTH;
            return false;
        }

        const uint32_t vendor_id = (flags & AVP_FLAG_VENDOR) ? read_be32(buf + top.offset + 8) : 0u;
        const size_t val_off = top.offset + hdr_len;
        const size_t val_len = avp_len - hdr_len;
        const size_t next_off = top.offset + align4(avp_len);
        if (next_off > top.end) {
            out->result_code = DIAMETER_INVALID_AVP_LENGTH;
            return false;
        }

        // Advance current frame before possibly pushing grouped child frame
        top.offset = next_off;

        out->avp_count++;
        if (flags & AVP_FLAG_VENDOR) out->vendor_avps++;
        if (flags & AVP_FLAG_MANDATORY) {
            out->mandatory_avps++;
            if (!is_known_mandatory_avp(code, vendor_id)) {
                out->result_code = DIAMETER_AVP_UNSUPPORTED;
                return false;
            }
        }

        if (sp > out->max_depth) out->max_depth = static_cast<uint32_t>(sp);

        if (is_grouped_avp(code, vendor_id)) {
            out->grouped_count++;
            if (sp < MAX_STACK) {
                stack[sp++] = {val_off, val_off + val_len, code};
            }
            continue;
        }

        // Extract semantic fields from leaf AVPs
        if (code == AVP_ORIGIN_HOST && vendor_id == 0 && val_len > 0) {
            const size_t n = val_len < 47 ? val_len : 47;
            memcpy(out->origin_host, buf + val_off, n);
            out->origin_host[n] = '\0';
            out->origin_host_len = static_cast<uint8_t>(n);
        } else if (code == AVP_DESTINATION_REALM && vendor_id == 0 && val_len > 0) {
            const size_t n = val_len < 47 ? val_len : 47;
            memcpy(out->dest_realm, buf + val_off, n);
            out->dest_realm[n] = '\0';
            out->dest_realm_len = static_cast<uint8_t>(n);
        } else if (code == AVP_ROUTE_RECORD && vendor_id == 0) {
            out->route_record_count++;
            if (val_len == local_host_len_ &&
                memcmp(buf + val_off, local_host_, local_host_len_) == 0) {
                out->has_loop = true;
            }
        } else if (code == AVP_CC_TOTAL_OCTETS && vendor_id == 0 && val_len == 8) {
            out->octets_sum += read_be64(buf + val_off);
        } else if (code == AVP_CC_TIME && vendor_id == 0 && val_len == 4) {
            out->octets_sum += static_cast<uint64_t>(read_be32(buf + val_off));
        } else if (code == AVP_SIGNED_QUOTA_DELTA && vendor_id == VENDOR_3GPP && val_len == 4) {
            // Exercise sign-extension from int32_t -> int64_t
            const int32_t delta = static_cast<int32_t>(read_be32(buf + val_off));
            out->signed_quota_sum += static_cast<int64_t>(delta);
        } else if (code == AVP_RESULT_CODE && vendor_id == 0 && val_len == 4) {
            out->result_code = read_be32(buf + val_off);
        }
    }

    if (out->result_code == 0) out->result_code = DIAMETER_SUCCESS;
    return true;
}

uint32_t DiameterRouter::process_and_route(const uint8_t *in_msg, size_t in_len,
                                           uint8_t *out_msg, size_t out_cap,
                                           size_t *out_len, ParsedSummary *summary) {
    memset(summary, 0, sizeof(*summary));
    *out_len = 0;

    if (!parse_avps(in_msg, in_len, summary)) {
        return summary->result_code;
    }

    if (summary->has_loop) {
        summary->result_code = DIAMETER_LOOP_DETECTED;
        return DIAMETER_LOOP_DETECTED;
    }

    const bool is_request = (summary->hdr.flags & FLAG_REQUEST) != 0;
    if (is_request) {
        if (summary->dest_realm_len == 0) {
            summary->result_code = DIAMETER_UNABLE_TO_DELIVER;
            return DIAMETER_UNABLE_TO_DELIVER;
        }
        const RouteEntry *re = lookup_route(summary->hdr.app_id, summary->dest_realm, summary->dest_realm_len);
        if (!re) {
            summary->result_code = DIAMETER_REALM_NOT_SERVED;
            return DIAMETER_REALM_NOT_SERVED;
        }

        // Rewrite Hop-by-Hop ID and record transaction correlation entry
        const uint32_t out_hbh = next_hbh_++;
        const size_t tx_slot = static_cast<size_t>(out_hbh) & (TX_SLOTS - 1);
        tx_table_[tx_slot] = {out_hbh, summary->hdr.hbh_id, summary->hdr.e2e_id, re->peer_id, true};

        // Copy message via bulk-memory and append local Route-Record AVP
        const size_t rr_padded = align4(8u + local_host_len_);
        if (summary->hdr.length + rr_padded <= out_cap) {
            memcpy(out_msg, in_msg, summary->hdr.length);
            write_be32(out_msg + 12, out_hbh);

            uint8_t *rr = out_msg + summary->hdr.length;
            write_be32(rr, AVP_ROUTE_RECORD);
            rr[4] = AVP_FLAG_MANDATORY;
            write_be24(rr + 5, static_cast<uint32_t>(8u + local_host_len_));
            memcpy(rr + 8, local_host_, local_host_len_);
            for (size_t i = 8u + local_host_len_; i < rr_padded; i++) rr[i] = 0;

            const size_t new_len = summary->hdr.length + rr_padded;
            write_be24(out_msg + 1, static_cast<uint32_t>(new_len));
            *out_len = new_len;
        }
        summary->route_hash_fold = static_cast<uint32_t>(re->key_hash ^ (re->key_hash >> 32)) ^ re->peer_id;
        return DIAMETER_SUCCESS;
    }

    // Answer message: correlate Hop-by-Hop ID and restore original upstream HBH
    const size_t tx_slot = static_cast<size_t>(summary->hdr.hbh_id) & (TX_SLOTS - 1);
    const PendingTx &tx = tx_table_[tx_slot];
    if (summary->hdr.length <= out_cap) {
        memcpy(out_msg, in_msg, summary->hdr.length);
        if (tx.active && tx.out_hbh_id == summary->hdr.hbh_id && tx.e2e_id == summary->hdr.e2e_id) {
            write_be32(out_msg + 12, tx.in_hbh_id);
            summary->route_hash_fold = tx.in_hbh_id ^ (static_cast<uint32_t>(tx.src_peer) << 16);
        }
        *out_len = summary->hdr.length;
    }
    return summary->result_code;
}

} // namespace diameter
