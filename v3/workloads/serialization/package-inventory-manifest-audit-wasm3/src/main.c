#include "cJSON.h"
#include "glorp_shim.h"
#include "miniz.h"
#include <stdio.h>
#include <string.h>

enum {
    ChunkCount = 96,
    RecordsPerChunk = 192,
    GroupCount = 64,
    MaxRecord = 256,
    MaxManifest = RecordsPerChunk * MaxRecord + 3
};

static char ingress[MaxManifest];
static unsigned char compressed[MaxManifest * 2];
static unsigned char unpacked[MaxManifest];
static int files[GroupCount];
static int byte_cost[GroupCount];
static int obsolete[GroupCount];

static int field(const cJSON *record, const char *name) {
    const cJSON *value = cJSON_GetObjectItemCaseSensitive(record, name);
    if (!cJSON_IsNumber(value)) __builtin_trap();
    return value->valueint;
}

static void add_package_records(int chunk) {
    size_t offset = 0;
    ingress[offset++] = '[';
    for (int i = 0; i < RecordsPerChunk; i++) {
        int project = (i * 137 + chunk * 23 + (i / 7) * 113) % 1024;
        int asset = (project * 37 + chunk * 11 + i * 67) % 2048;
        int kind = (asset + project / 19) % 4;
        int revision = 1 + (i / 23 + chunk * 3) % 91;
        int bytes = 129 + (asset * 311 + project * 53 + i * 107) % 45001;
        int expires = (i * 29 + project * 17 + chunk * 11) % 17 < 3;
        int written = snprintf(ingress + offset, sizeof(ingress) - offset,
            "%s{\"path\":\"packages/%d/artifacts/%d.bin\",\"team\":%d,"
            "\"class\":%d,\"revision\":%d,\"bytes\":%d,\"obsoleted\":%s,"
            "\"tags\":[\"binary\",\"release\",\"staged\"]}",
            i == 0 ? "" : ",", project, asset, project / 64, kind, revision, bytes,
            expires ? "true" : "false");
        if (written < 0 || (size_t)written >= sizeof(ingress) - offset - 2) __builtin_trap();
        offset += (size_t)written;
    }
    ingress[offset++] = ']';
    ingress[offset++] = 0;

    mz_ulong packed = sizeof(compressed);
    if (mz_compress2(compressed, &packed, (const unsigned char *)ingress, offset,
                     MZ_BEST_SPEED) != MZ_OK) __builtin_trap();
    mz_ulong decoded = sizeof(unpacked);
    if (mz_uncompress(unpacked, &decoded, compressed, packed) != MZ_OK
        || decoded != offset || memcmp(unpacked, ingress, offset) != 0) {
        __builtin_trap();
    }

    cJSON *root = cJSON_ParseWithLength((const char *)unpacked, decoded);
    if (!cJSON_IsArray(root)) __builtin_trap();
    cJSON *record;
    cJSON_ArrayForEach(record, root) {
        const cJSON *name = cJSON_GetObjectItemCaseSensitive(record, "path");
        const cJSON *tags = cJSON_GetObjectItemCaseSensitive(record, "tags");
        if (!cJSON_IsString(name) || !cJSON_IsArray(tags)) __builtin_trap();
        int team = field(record, "team");
        int kind = field(record, "class");
        int revision = field(record, "revision");
        int bytes = field(record, "bytes");
        if (team < 0 || team >= 16 || kind < 0 || kind >= 4 || bytes < 0) __builtin_trap();
        int key = team * 4 + kind;
        if (cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(record, "obsoleted"))) {
            obsolete[key] += bytes;
        } else {
            files[key]++;
            byte_cost[key] += bytes * (1 + revision % 3);
        }
    }
    cJSON_Delete(root);
}

int benchmark(void) {
    glorp_heap_reset();
    int digest = 17;
    for (int chunk = 0; chunk < ChunkCount; chunk++) {
        __builtin_memset(files, 0, sizeof(files));
        __builtin_memset(byte_cost, 0, sizeof(byte_cost));
        __builtin_memset(obsolete, 0, sizeof(obsolete));
        add_package_records(chunk);
        for (int group = 0; group < GroupCount; group++) {
            digest = (31 * digest + files[group]) % 16777213;
            digest = (31 * digest + byte_cost[group]) % 16777213;
            digest = (31 * digest + obsolete[group]) % 16777213;
        }
    }
    return digest;
}
