#include "wfc.h"
#include "math.h"
#include "string.h"

/* Rotate horizontal face indices 90 deg CW around +Y:
 * +X(0) -> +Z(2) -> -X(1) -> -Z(3) -> +X(0)
 */
static void rotate_faces_cw(const char in[6][16], char out[6][16], int32_t steps) {
    char tmp[6][16];
    memcpy(tmp, in, sizeof(tmp));
    for (int32_t s = 0; s < steps; s++) {
        char next[6][16];
        memcpy(next[FACE_PZ], tmp[FACE_PX], 16);
        memcpy(next[FACE_NX], tmp[FACE_PZ], 16);
        memcpy(next[FACE_NZ], tmp[FACE_NX], 16);
        memcpy(next[FACE_PX], tmp[FACE_NZ], 16);
        memcpy(next[FACE_PY], tmp[FACE_PY], 16);
        memcpy(next[FACE_NY], tmp[FACE_NY], 16);
        memcpy(tmp, next, sizeof(tmp));
    }
    memcpy(out, tmp, sizeof(tmp));
}

static bool states_equal_sockets(const WfcState *a, const WfcState *b) {
    if (a->proto_id != b->proto_id) return false;
    for (int f = 0; f < 6; f++) {
        if (strcmp(a->sockets[f], b->sockets[f]) != 0) return false;
    }
    return true;
}

static bool sockets_compatible(const char *sa, const char *sb, int face) {
    /* Vertical faces (+Y, -Y) match exact vertical socket IDs */
    if (face == FACE_PY || face == FACE_NY) {
        return strcmp(sa, sb) == 0;
    }
    /* Asymmetric horizontal profiles: f<N> matches b<N> and vice versa */
    if (sa[0] == 'f' && sb[0] == 'b') {
        return strcmp(sa + 1, sb + 1) == 0;
    }
    if (sa[0] == 'b' && sb[0] == 'f') {
        return strcmp(sa + 1, sb + 1) == 0;
    }
    if ((sa[0] == 'f' || sa[0] == 'b') && (sb[0] == 'f' || sb[0] == 'b')) {
        return false;
    }
    /* Symmetric horizontal sockets match exact string */
    return strcmp(sa, sb) == 0;
}

void wfc_build_states_and_compat(WfcRuleset *rules) {
    int32_t s_count = 0;
    for (int32_t p_idx = 0; p_idx < rules->num_protos; p_idx++) {
        const WfcProto *p = &rules->protos[p_idx];
        int32_t max_rot = p->rotatable ? 4 : 1;
        for (int32_t r = 0; r < max_rot; r++) {
            if (s_count >= WFC_MAX_STATES) break;
            WfcState cand;
            memset(&cand, 0, sizeof(cand));
            cand.proto_id = (uint16_t)p_idx;
            cand.rot_y = (uint8_t)r;
            cand.weight = p->weight / (float)max_rot;
            cand.w_log_w = cand.weight * logf(cand.weight > 1e-6f ? cand.weight : 1e-6f);
            rotate_faces_cw(p->sockets, cand.sockets, r);

            if (strcmp(p->name, "air") == 0) {
                cand.flags = 4u;
            } else {
                cand.flags = 1u;
                if (strncmp(p->name, "wall", 4) == 0 || strncmp(p->name, "pillar", 6) == 0) {
                    cand.flags |= 2u;
                }
            }

            bool dup = false;
            for (int32_t k = 0; k < s_count; k++) {
                if (states_equal_sockets(&rules->states[k], &cand)) {
                    dup = true;
                    break;
                }
            }
            if (!dup) {
                rules->states[s_count] = cand;
                rules->weights[s_count] = cand.weight;
                rules->w_log_w[s_count] = cand.w_log_w;
                s_count++;
            }
        }
    }

    rules->num_states = s_count;
    rules->all_mask = (s_count == 64) ? ~0ULL : ((1ULL << s_count) - 1ULL);

    static const int opp_face[6] = {
        FACE_NX, FACE_PX, FACE_NZ, FACE_PZ, FACE_NY, FACE_PY
    };

    for (int32_t a = 0; a < s_count; a++) {
        for (int f = 0; f < 6; f++) {
            uint64_t mask = 0;
            int of = opp_face[f];
            for (int32_t b = 0; b < s_count; b++) {
                if (sockets_compatible(rules->states[a].sockets[f], rules->states[b].sockets[of], f)) {
                    mask |= (1ULL << b);
                }
            }
            rules->compat[a][f] = mask;
        }
    }
}
