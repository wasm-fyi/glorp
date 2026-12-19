#include "extensions.h"
#include <string.h>

int tls_ext_map_parse(const uint8_t *ext_block, size_t ext_len,
                      size_t base_offset_in_msg,
                      TlsExtMap *map) {
    map->count = 0;
    size_t pos = 0;
    while (pos < ext_len) {
        if (pos + 4u > ext_len) {
            return -(int)TLS_ALERT_DECODE_ERROR;
        }
        uint16_t etype = tls_read_u16(ext_block + pos);
        uint16_t elen = tls_read_u16(ext_block + pos + 2u);
        pos += 4u;
        if (pos + (size_t)elen > ext_len) {
            return -(int)TLS_ALERT_DECODE_ERROR;
        }
        /* RFC 8446 §4.2: duplicate extensions in the same extension block are forbidden */
        for (uint32_t i = 0; i < map->count; i++) {
            if (map->entries[i].type == etype) {
                return -(int)TLS_ALERT_ILLEGAL_PARAMETER;
            }
        }
        if (map->count >= TLS_MAX_EXT_ENTRIES) {
            return -(int)TLS_ALERT_DECODE_ERROR;
        }
        map->entries[map->count].type = etype;
        map->entries[map->count].len = elen;
        map->entries[map->count].data = ext_block + pos;
        map->entries[map->count].wire_offset = base_offset_in_msg + pos;
        map->count++;
        pos += elen;
    }
    return TLS_OK;
}

const TlsExtEntry *tls_ext_map_find(const TlsExtMap *map, uint16_t ext_type) {
    for (uint32_t i = 0; i < map->count; i++) {
        if (map->entries[i].type == ext_type) {
            return &map->entries[i];
        }
    }
    return NULL;
}

static bool ext_allowed_in_context(uint16_t etype, uint8_t msg_type, bool is_hrr) {
    if (msg_type == TLS_HS_CLIENT_HELLO) {
        return true;
    }
    if (msg_type == TLS_HS_SERVER_HELLO) {
        if (is_hrr) {
            return etype == TLS_EXT_SUPPORTED_VERSIONS ||
                   etype == TLS_EXT_KEY_SHARE ||
                   etype == TLS_EXT_COOKIE;
        }
        return etype == TLS_EXT_SUPPORTED_VERSIONS ||
               etype == TLS_EXT_KEY_SHARE ||
               etype == TLS_EXT_PRE_SHARED_KEY;
    }
    if (msg_type == TLS_HS_ENCRYPTED_EXTENSIONS) {
        return etype == TLS_EXT_SERVER_NAME ||
               etype == TLS_EXT_SUPPORTED_GROUPS ||
               etype == TLS_EXT_ALPN ||
               etype == TLS_EXT_RECORD_SIZE_LIMIT ||
               etype == TLS_EXT_EARLY_DATA;
    }
    return true;
}

int tls_ext_decode_all(const TlsExtMap *map, uint8_t msg_type, bool is_hrr,
                       TlsParsedExtensions *out) {
    memset(out, 0, sizeof(*out));
    for (uint32_t i = 0; i < map->count; i++) {
        const TlsExtEntry *e = &map->entries[i];
        if (!ext_allowed_in_context(e->type, msg_type, is_hrr)) {
            return -(int)TLS_ALERT_ILLEGAL_PARAMETER;
        }

        const uint8_t *p = e->data;
        size_t len = e->len;

        switch (e->type) {
        case TLS_EXT_SERVER_NAME: {
            if (msg_type == TLS_HS_ENCRYPTED_EXTENSIONS && len == 0) {
                break; /* Server acknowledges SNI with empty extension */
            }
            if (len < 5u) return -(int)TLS_ALERT_DECODE_ERROR;
            uint16_t list_len = tls_read_u16(p);
            if ((size_t)list_len + 2u != len) return -(int)TLS_ALERT_DECODE_ERROR;
            uint8_t name_type = p[2];
            uint16_t host_len = tls_read_u16(p + 3);
            if (name_type != 0 || (size_t)host_len + 3u > list_len || host_len >= sizeof(out->sni)) {
                return -(int)TLS_ALERT_DECODE_ERROR;
            }
            memcpy(out->sni, p + 5, host_len);
            out->sni[host_len] = '\0';
            out->sni_len = host_len;
            break;
        }

        case TLS_EXT_SUPPORTED_VERSIONS: {
            if (msg_type == TLS_HS_CLIENT_HELLO) {
                if (len < 3u || (len - 1u) % 2u != 0) return -(int)TLS_ALERT_DECODE_ERROR;
                uint8_t vlen = p[0];
                if ((size_t)vlen + 1u != len) return -(int)TLS_ALERT_DECODE_ERROR;
                for (size_t k = 1; k < len; k += 2u) {
                    if (tls_read_u16(p + k) == TLS_VERSION_1_3) {
                        out->has_tls13 = true;
                    }
                }
            } else {
                if (len != 2u) return -(int)TLS_ALERT_DECODE_ERROR;
                out->selected_version = tls_read_u16(p);
                out->has_tls13 = (out->selected_version == TLS_VERSION_1_3);
            }
            break;
        }

        case TLS_EXT_SUPPORTED_GROUPS: {
            if (len < 2u) return -(int)TLS_ALERT_DECODE_ERROR;
            uint16_t glen = tls_read_u16(p);
            if ((size_t)glen + 2u != len || (glen % 2u) != 0) return -(int)TLS_ALERT_DECODE_ERROR;
            for (size_t k = 2; k < len && out->group_count < TLS_MAX_GROUPS; k += 2u) {
                out->groups[out->group_count++] = tls_read_u16(p + k);
            }
            break;
        }

        case TLS_EXT_SIGNATURE_ALGORITHMS: {
            if (len < 2u) return -(int)TLS_ALERT_DECODE_ERROR;
            uint16_t slen = tls_read_u16(p);
            if ((size_t)slen + 2u != len || (slen % 2u) != 0) return -(int)TLS_ALERT_DECODE_ERROR;
            for (size_t k = 2; k < len && out->sig_alg_count < TLS_MAX_SIG_ALGS; k += 2u) {
                out->sig_algs[out->sig_alg_count++] = tls_read_u16(p + k);
            }
            break;
        }

        case TLS_EXT_ALPN: {
            if (len < 3u) return -(int)TLS_ALERT_DECODE_ERROR;
            uint16_t alen = tls_read_u16(p);
            if ((size_t)alen + 2u != len) return -(int)TLS_ALERT_DECODE_ERROR;
            size_t pos = 2u;
            while (pos < len) {
                uint8_t plen = p[pos++];
                if (plen == 0 || pos + plen > len) return -(int)TLS_ALERT_DECODE_ERROR;
                if (out->alpn_count < TLS_MAX_ALPN_PROTOS && plen < 24u) {
                    memcpy(out->alpn[out->alpn_count], p + pos, plen);
                    out->alpn[out->alpn_count][plen] = '\0';
                    out->alpn_lens[out->alpn_count] = plen;
                    out->alpn_count++;
                }
                pos += plen;
            }
            break;
        }

        case TLS_EXT_KEY_SHARE: {
            if (msg_type == TLS_HS_CLIENT_HELLO) {
                if (len < 2u) return -(int)TLS_ALERT_DECODE_ERROR;
                uint16_t ks_len = tls_read_u16(p);
                if ((size_t)ks_len + 2u != len) return -(int)TLS_ALERT_DECODE_ERROR;
                size_t pos = 2u;
                while (pos < len) {
                    if (pos + 4u > len) return -(int)TLS_ALERT_DECODE_ERROR;
                    uint16_t grp = tls_read_u16(p + pos);
                    uint16_t klen = tls_read_u16(p + pos + 2u);
                    pos += 4u;
                    if (pos + klen > len) return -(int)TLS_ALERT_DECODE_ERROR;
                    if (out->key_share_count < TLS_MAX_KEY_SHARES && klen <= 64u) {
                        TlsKeyShareEntry *ks = &out->key_shares[out->key_share_count++];
                        ks->group = grp;
                        ks->key_len = klen;
                        memcpy(ks->key, p + pos, klen);
                    }
                    pos += klen;
                }
            } else if (is_hrr) {
                if (len != 2u) return -(int)TLS_ALERT_DECODE_ERROR;
                out->hrr_selected_group = tls_read_u16(p);
            } else {
                if (len < 4u) return -(int)TLS_ALERT_DECODE_ERROR;
                uint16_t grp = tls_read_u16(p);
                uint16_t klen = tls_read_u16(p + 2u);
                if ((size_t)klen + 4u != len || klen > 64u) return -(int)TLS_ALERT_DECODE_ERROR;
                out->key_share_count = 1;
                out->key_shares[0].group = grp;
                out->key_shares[0].key_len = klen;
                memcpy(out->key_shares[0].key, p + 4u, klen);
            }
            break;
        }

        case TLS_EXT_COOKIE: {
            if (len < 2u) return -(int)TLS_ALERT_DECODE_ERROR;
            uint16_t clen = tls_read_u16(p);
            if ((size_t)clen + 2u != len || clen > sizeof(out->cookie)) {
                return -(int)TLS_ALERT_DECODE_ERROR;
            }
            memcpy(out->cookie, p + 2u, clen);
            out->cookie_len = clen;
            break;
        }

        case TLS_EXT_RECORD_SIZE_LIMIT: {
            if (len != 2u) return -(int)TLS_ALERT_DECODE_ERROR;
            out->record_size_limit = tls_read_u16(p);
            if (out->record_size_limit < 64u) return -(int)TLS_ALERT_ILLEGAL_PARAMETER;
            break;
        }

        case TLS_EXT_PSK_KEY_EXCHANGE_MODES: {
            if (len < 2u || (size_t)p[0] + 1u != len) return -(int)TLS_ALERT_DECODE_ERROR;
            for (size_t k = 1; k < len; k++) {
                if (p[k] == 1u) out->has_psk_dhe_ke = true;
            }
            break;
        }

        case TLS_EXT_PRE_SHARED_KEY: {
            if (msg_type == TLS_HS_CLIENT_HELLO) {
                /* RFC 8446 §4.2.11: pre_shared_key MUST be the last extension in ClientHello */
                if (i + 1u != map->count) return -(int)TLS_ALERT_ILLEGAL_PARAMETER;
                if (len < 6u) return -(int)TLS_ALERT_DECODE_ERROR;
                uint16_t ids_len = tls_read_u16(p);
                size_t pos = 2u;
                if (pos + ids_len + 2u > len) return -(int)TLS_ALERT_DECODE_ERROR;
                uint16_t id_len = tls_read_u16(p + pos);
                pos += 2u;
                if (id_len == 0 || id_len > sizeof(out->psk_identity) || pos + id_len + 4u > 2u + ids_len) {
                    return -(int)TLS_ALERT_DECODE_ERROR;
                }
                memcpy(out->psk_identity, p + pos, id_len);
                out->psk_identity_len = id_len;
                pos += id_len;
                out->psk_obfuscated_age = tls_read_u32(p + pos);
                pos = 2u + ids_len;
                out->psk_binders_offset_in_msg = e->wire_offset + pos;
                uint16_t binders_len = tls_read_u16(p + pos);
                pos += 2u;
                if (pos + binders_len != len || binders_len < 33u || p[pos] != 32u) {
                    return -(int)TLS_ALERT_DECODE_ERROR;
                }
                memcpy(out->psk_binder, p + pos + 1u, 32u);
                out->has_psk = true;
            } else {
                if (len != 2u) return -(int)TLS_ALERT_DECODE_ERROR;
                out->psk_selected_identity = tls_read_u16(p);
                out->has_psk = true;
            }
            break;
        }

        default:
            break;
        }
    }
    return TLS_OK;
}

int tls_negotiate_alpn(const TlsParsedExtensions *client_ext,
                       const char *const *server_protos, size_t server_count,
                       char out_proto[24], uint8_t *out_len) {
    if (client_ext->alpn_count == 0) {
        *out_len = 0;
        out_proto[0] = '\0';
        return TLS_OK;
    }
    for (size_t s = 0; s < server_count; s++) {
        size_t slen = strlen(server_protos[s]);
        for (uint8_t c = 0; c < client_ext->alpn_count; c++) {
            if (client_ext->alpn_lens[c] == slen &&
                memcmp(client_ext->alpn[c], server_protos[s], slen) == 0) {
                memcpy(out_proto, server_protos[s], slen);
                out_proto[slen] = '\0';
                *out_len = (uint8_t)slen;
                return TLS_OK;
            }
        }
    }
    return -(int)TLS_ALERT_NO_APPLICATION_PROTOCOL;
}

static void w_u8(TlsBufWriter *w, uint8_t v) {
    if (w->pos < w->cap) w->buf[w->pos++] = v;
}
static void w_u16(TlsBufWriter *w, uint16_t v) {
    if (w->pos + 2u <= w->cap) { tls_write_u16(w->buf + w->pos, v); w->pos += 2u; }
}
static void w_u32(TlsBufWriter *w, uint32_t v) {
    if (w->pos + 4u <= w->cap) { tls_write_u32(w->buf + w->pos, v); w->pos += 4u; }
}
static void w_bytes(TlsBufWriter *w, const void *src, size_t n) {
    if (w->pos + n <= w->cap && n > 0) { memcpy(w->buf + w->pos, src, n); w->pos += n; }
}

void tls_ext_write_sni(TlsBufWriter *w, const char *host) {
    size_t hlen = strlen(host);
    w_u16(w, TLS_EXT_SERVER_NAME);
    w_u16(w, (uint16_t)(hlen + 5u));
    w_u16(w, (uint16_t)(hlen + 3u));
    w_u8(w, 0u);
    w_u16(w, (uint16_t)hlen);
    w_bytes(w, host, hlen);
}

void tls_ext_write_supported_versions_ch(TlsBufWriter *w) {
    w_u16(w, TLS_EXT_SUPPORTED_VERSIONS);
    w_u16(w, 5u);
    w_u8(w, 4u);
    w_u16(w, TLS_VERSION_1_3);
    w_u16(w, TLS_LEGACY_VERSION);
}

void tls_ext_write_supported_versions_sh(TlsBufWriter *w, uint16_t ver) {
    w_u16(w, TLS_EXT_SUPPORTED_VERSIONS);
    w_u16(w, 2u);
    w_u16(w, ver);
}

void tls_ext_write_supported_groups(TlsBufWriter *w, const uint16_t *groups, size_t count) {
    w_u16(w, TLS_EXT_SUPPORTED_GROUPS);
    w_u16(w, (uint16_t)(2u + count * 2u));
    w_u16(w, (uint16_t)(count * 2u));
    for (size_t i = 0; i < count; i++) w_u16(w, groups[i]);
}

void tls_ext_write_sig_algs(TlsBufWriter *w, const uint16_t *algs, size_t count) {
    w_u16(w, TLS_EXT_SIGNATURE_ALGORITHMS);
    w_u16(w, (uint16_t)(2u + count * 2u));
    w_u16(w, (uint16_t)(count * 2u));
    for (size_t i = 0; i < count; i++) w_u16(w, algs[i]);
}

void tls_ext_write_alpn_list(TlsBufWriter *w, const char *const *protos, size_t count) {
    size_t list_bytes = 0;
    for (size_t i = 0; i < count; i++) list_bytes += 1u + strlen(protos[i]);
    w_u16(w, TLS_EXT_ALPN);
    w_u16(w, (uint16_t)(2u + list_bytes));
    w_u16(w, (uint16_t)list_bytes);
    for (size_t i = 0; i < count; i++) {
        size_t l = strlen(protos[i]);
        w_u8(w, (uint8_t)l);
        w_bytes(w, protos[i], l);
    }
}

void tls_ext_write_key_share_ch(TlsBufWriter *w, const TlsKeyShareEntry *shares, size_t count) {
    size_t body = 0;
    for (size_t i = 0; i < count; i++) body += 4u + shares[i].key_len;
    w_u16(w, TLS_EXT_KEY_SHARE);
    w_u16(w, (uint16_t)(2u + body));
    w_u16(w, (uint16_t)body);
    for (size_t i = 0; i < count; i++) {
        w_u16(w, shares[i].group);
        w_u16(w, shares[i].key_len);
        w_bytes(w, shares[i].key, shares[i].key_len);
    }
}

void tls_ext_write_key_share_sh(TlsBufWriter *w, const TlsKeyShareEntry *share) {
    w_u16(w, TLS_EXT_KEY_SHARE);
    w_u16(w, (uint16_t)(4u + share->key_len));
    w_u16(w, share->group);
    w_u16(w, share->key_len);
    w_bytes(w, share->key, share->key_len);
}

void tls_ext_write_key_share_hrr(TlsBufWriter *w, uint16_t selected_group) {
    w_u16(w, TLS_EXT_KEY_SHARE);
    w_u16(w, 2u);
    w_u16(w, selected_group);
}

void tls_ext_write_cookie(TlsBufWriter *w, const uint8_t *cookie, size_t len) {
    w_u16(w, TLS_EXT_COOKIE);
    w_u16(w, (uint16_t)(2u + len));
    w_u16(w, (uint16_t)len);
    w_bytes(w, cookie, len);
}

void tls_ext_write_record_size_limit(TlsBufWriter *w, uint16_t limit) {
    w_u16(w, TLS_EXT_RECORD_SIZE_LIMIT);
    w_u16(w, 2u);
    w_u16(w, limit);
}

void tls_ext_write_psk_modes(TlsBufWriter *w) {
    w_u16(w, TLS_EXT_PSK_KEY_EXCHANGE_MODES);
    w_u16(w, 2u);
    w_u8(w, 1u);
    w_u8(w, 1u); /* psk_dhe_ke */
}

void tls_ext_write_psk_ch(TlsBufWriter *w, const uint8_t *identity, size_t id_len,
                          uint32_t obfuscated_age, size_t *out_binders_offset) {
    size_t ids_len = 2u + id_len + 4u;
    size_t binders_len = 1u + 32u;
    w_u16(w, TLS_EXT_PRE_SHARED_KEY);
    w_u16(w, (uint16_t)(2u + ids_len + 2u + binders_len));
    w_u16(w, (uint16_t)ids_len);
    w_u16(w, (uint16_t)id_len);
    w_bytes(w, identity, id_len);
    w_u32(w, obfuscated_age);
    *out_binders_offset = w->pos;
    w_u16(w, (uint16_t)binders_len);
    w_u8(w, 32u);
    uint8_t placeholder[32];
    memset(placeholder, 0, sizeof(placeholder));
    w_bytes(w, placeholder, 32u);
}

void tls_ext_write_psk_sh(TlsBufWriter *w, uint16_t selected_identity) {
    w_u16(w, TLS_EXT_PRE_SHARED_KEY);
    w_u16(w, 2u);
    w_u16(w, selected_identity);
}
