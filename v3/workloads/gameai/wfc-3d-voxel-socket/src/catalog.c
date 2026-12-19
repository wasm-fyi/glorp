#include "wfc.h"
#include "cJSON.h"
#include "string.h"

/*
 * Embedded modular 3D architectural voxel catalog (JSON), parsed via vendored cJSON.
 * Socket naming convention:
 *   Horizontal (+X, -X, +Z, -Z):
 *     "s0" = open air
 *     "s1" = floor slab / terrace edge
 *     "s2" = thick wall core
 *     "f3" / "b3" = asymmetric exterior-left / exterior-right wall profile (f3 <-> b3)
 *     "s4" = courtyard interior floor edge
 *   Vertical (+Y, -Y):
 *     "v0" = air
 *     "v1" = solid structural wall/foundation top-bottom
 *     "v2" = pillar shaft
 *     "v3" = roof cap base
 */
static const char WFC_CATALOG_JSON[] =
    "{"
    "\"modules\":["
    "{\"name\":\"air\",\"weight\":3.2,\"rot\":false,"
    "\"faces\":[\"s0\",\"s0\",\"s0\",\"s0\",\"v0\",\"v0\"]},"
    "{\"name\":\"ground_slab\",\"weight\":2.6,\"rot\":false,"
    "\"faces\":[\"s1\",\"s1\",\"s1\",\"s1\",\"v0\",\"v1\"]},"
    "{\"name\":\"foundation\",\"weight\":1.8,\"rot\":false,"
    "\"faces\":[\"s2\",\"s2\",\"s2\",\"s2\",\"v1\",\"v1\"]},"
    "{\"name\":\"courtyard_pad\",\"weight\":2.0,\"rot\":false,"
    "\"faces\":[\"s4\",\"s4\",\"s4\",\"s4\",\"v0\",\"v1\"]},"
    "{\"name\":\"wall_straight\",\"weight\":1.9,\"rot\":true,"
    "\"faces\":[\"s0\",\"s4\",\"f3\",\"b3\",\"v1\",\"v1\"]},"
    "{\"name\":\"wall_window\",\"weight\":1.2,\"rot\":true,"
    "\"faces\":[\"s0\",\"s4\",\"f3\",\"b3\",\"v1\",\"v1\"]},"
    "{\"name\":\"wall_arch\",\"weight\":1.1,\"rot\":true,"
    "\"faces\":[\"s0\",\"s4\",\"f3\",\"b3\",\"v1\",\"v0\"]},"
    "{\"name\":\"wall_corner_out\",\"weight\":1.4,\"rot\":true,"
    "\"faces\":[\"s0\",\"b3\",\"s0\",\"f3\",\"v1\",\"v1\"]},"
    "{\"name\":\"wall_corner_in\",\"weight\":1.3,\"rot\":true,"
    "\"faces\":[\"f3\",\"s4\",\"b3\",\"s4\",\"v1\",\"v1\"]},"
    "{\"name\":\"pillar_shaft\",\"weight\":1.3,\"rot\":false,"
    "\"faces\":[\"s0\",\"s0\",\"s0\",\"s0\",\"v2\",\"v2\"]},"
    "{\"name\":\"pillar_base\",\"weight\":1.1,\"rot\":false,"
    "\"faces\":[\"s4\",\"s4\",\"s4\",\"s4\",\"v2\",\"v1\"]},"
    "{\"name\":\"pillar_cap\",\"weight\":1.0,\"rot\":false,"
    "\"faces\":[\"s0\",\"s0\",\"s0\",\"s0\",\"v3\",\"v2\"]},"
    "{\"name\":\"roof_cap\",\"weight\":1.5,\"rot\":false,"
    "\"faces\":[\"s0\",\"s0\",\"s0\",\"s0\",\"v0\",\"v3\"]},"
    "{\"name\":\"balcony_ledge\",\"weight\":1.2,\"rot\":true,"
    "\"faces\":[\"s0\",\"s1\",\"s1\",\"s1\",\"v0\",\"v0\"]}"
    "]"
    "}";

int32_t wfc_load_catalog_json(WfcRuleset *rules) {
    memset(rules, 0, sizeof(*rules));
    cJSON *root = cJSON_Parse(WFC_CATALOG_JSON);
    if (!root) return -1;

    cJSON *mods = cJSON_GetObjectItemCaseSensitive(root, "modules");
    if (!cJSON_IsArray(mods)) {
        cJSON_Delete(root);
        return -2;
    }

    int32_t count = 0;
    cJSON *item = NULL;
    cJSON_ArrayForEach(item, mods) {
        if (count >= WFC_MAX_PROTOS) break;
        WfcProto *p = &rules->protos[count];
        cJSON *name = cJSON_GetObjectItemCaseSensitive(item, "name");
        cJSON *weight = cJSON_GetObjectItemCaseSensitive(item, "weight");
        cJSON *rot = cJSON_GetObjectItemCaseSensitive(item, "rot");
        cJSON *faces = cJSON_GetObjectItemCaseSensitive(item, "faces");

        if (!cJSON_IsString(name) || !cJSON_IsNumber(weight) || !cJSON_IsArray(faces)) {
            continue;
        }
        size_t nlen = strlen(name->valuestring);
        if (nlen >= sizeof(p->name)) nlen = sizeof(p->name) - 1;
        memcpy(p->name, name->valuestring, nlen);
        p->name[nlen] = '\0';
        p->weight = (float)weight->valuedouble;
        p->rotatable = cJSON_IsTrue(rot);

        for (int f = 0; f < 6; f++) {
            cJSON *fj = cJSON_GetArrayItem(faces, f);
            const char *s = cJSON_IsString(fj) ? fj->valuestring : "s0";
            size_t sl = strlen(s);
            if (sl >= sizeof(p->sockets[f])) sl = sizeof(p->sockets[f]) - 1;
            memcpy(p->sockets[f], s, sl);
            p->sockets[f][sl] = '\0';
        }
        count++;
    }

    rules->num_protos = count;
    cJSON_Delete(root);
    return count;
}
