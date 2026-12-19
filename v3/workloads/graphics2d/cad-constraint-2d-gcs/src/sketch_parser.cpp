#include "gcs.hpp"
#include "cJSON.h"
#include <string.h>

namespace {

ConstraintKind parse_kind(const char *s) {
    if (!s) return C_DISTANCE;
    if (strcmp(s, "fixed_x") == 0) return C_FIXED_X;
    if (strcmp(s, "fixed_y") == 0) return C_FIXED_Y;
    if (strcmp(s, "coincident_x") == 0) return C_COINCIDENT_X;
    if (strcmp(s, "coincident_y") == 0) return C_COINCIDENT_Y;
    if (strcmp(s, "distance") == 0) return C_DISTANCE;
    if (strcmp(s, "horizontal") == 0) return C_HORIZONTAL;
    if (strcmp(s, "vertical") == 0) return C_VERTICAL;
    if (strcmp(s, "perpendicular") == 0) return C_PERPENDICULAR;
    if (strcmp(s, "parallel") == 0) return C_PARALLEL;
    if (strcmp(s, "point_on_circle") == 0) return C_POINT_ON_CIRCLE;
    if (strcmp(s, "tangent_line_circle") == 0) return C_TANGENT_LINE_CIRCLE;
    if (strcmp(s, "tangent_circle_circle") == 0) return C_TANGENT_CIRCLE_CIRCLE;
    if (strcmp(s, "equal_length") == 0) return C_EQUAL_LENGTH;
    return C_DISTANCE;
}

} // namespace

bool parse_sketch_json(const char *json_src, uint32_t id, SketchProblem &out) {
    cJSON *root = cJSON_Parse(json_src);
    if (!root) return false;

    out.id = id;
    out.num_vars = 0;
    out.num_cons = 0;

    cJSON *vars = cJSON_GetObjectItemCaseSensitive(root, "vars");
    if (!cJSON_IsArray(vars)) {
        cJSON_Delete(root);
        return false;
    }
    cJSON *v = nullptr;
    cJSON_ArrayForEach(v, vars) {
        if (out.num_vars >= MAX_VARS) break;
        out.q[out.num_vars++] = cJSON_IsNumber(v) ? v->valuedouble : 0.0;
    }

    cJSON *cons = cJSON_GetObjectItemCaseSensitive(root, "constraints");
    if (!cJSON_IsArray(cons)) {
        cJSON_Delete(root);
        return false;
    }
    cJSON *c = nullptr;
    cJSON_ArrayForEach(c, cons) {
        if (out.num_cons >= MAX_CONS) break;
        Constraint &dst = out.cons[out.num_cons++];
        cJSON *k = cJSON_GetObjectItemCaseSensitive(c, "kind");
        dst.kind = parse_kind(cJSON_IsString(k) ? k->valuestring : nullptr);
        cJSON *p = cJSON_GetObjectItemCaseSensitive(c, "param");
        dst.param = cJSON_IsNumber(p) ? p->valuedouble : 0.0;
        for (int i = 0; i < 6; ++i) dst.idx[i] = 0;
        cJSON *idx = cJSON_GetObjectItemCaseSensitive(c, "idx");
        if (cJSON_IsArray(idx)) {
            int j = 0;
            cJSON *it = nullptr;
            cJSON_ArrayForEach(it, idx) {
                if (j >= 6) break;
                dst.idx[j++] = cJSON_IsNumber(it) ? it->valueint : 0;
            }
        }
    }

    cJSON_Delete(root);
    return out.num_vars > 0 && out.num_cons > 0;
}
