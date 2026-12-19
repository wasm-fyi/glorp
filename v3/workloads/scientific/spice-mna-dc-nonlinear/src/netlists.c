#include "spice.h"
#include "cJSON.h"
#include <string.h>

/* 1. Full-wave diode bridge rectifier with Zener-like clamping branch */
static const char *NETLIST_BRIDGE =
"{"
"  \"nodes\": 5,"
"  \"sweep\": {\"dev\": 0, \"start\": -4.5, \"stop\": 4.5, \"steps\": 19},"
"  \"devices\": ["
"    {\"type\":\"V\", \"n0\":1, \"n1\":0, \"p0\":3.0},"
"    {\"type\":\"R\", \"n0\":1, \"n1\":2, \"p0\":100.0},"
"    {\"type\":\"D\", \"n0\":2, \"n1\":3, \"p0\":2.5e-14, \"p1\":1.05},"
"    {\"type\":\"D\", \"n0\":0, \"n1\":4, \"p0\":2.5e-14, \"p1\":1.05},"
"    {\"type\":\"D\", \"n0\":4, \"n1\":2, \"p0\":2.5e-14, \"p1\":1.05},"
"    {\"type\":\"D\", \"n0\":3, \"n1\":0, \"p0\":2.5e-14, \"p1\":1.05},"
"    {\"type\":\"R\", \"n0\":3, \"n1\":5, \"p0\":470.0},"
"    {\"type\":\"D\", \"n0\":5, \"n1\":4, \"p0\":1.0e-13, \"p1\":1.2},"
"    {\"type\":\"R\", \"n0\":5, \"n1\":4, \"p0\":1200.0}"
"  ]"
"}";

/* 2. CMOS Differential Pair OTA with PMOS active current-mirror load */
static const char *NETLIST_CMOS_OTA =
"{"
"  \"nodes\": 7,"
"  \"sweep\": {\"dev\": 1, \"start\": 1.45, \"stop\": 1.85, \"steps\": 25},"
"  \"devices\": ["
"    {\"type\":\"V\", \"n0\":1, \"n1\":0, \"p0\":3.3},"
"    {\"type\":\"V\", \"n0\":2, \"n1\":0, \"p0\":1.65},"
"    {\"type\":\"V\", \"n0\":3, \"n1\":0, \"p0\":1.65},"
"    {\"type\":\"V\", \"n0\":7, \"n1\":0, \"p0\":1.05},"
"    {\"type\":\"NMOS\", \"n0\":4, \"n1\":7, \"n2\":0, \"p0\":1.6e-3, \"p1\":0.65, \"p2\":0.02},"
"    {\"type\":\"NMOS\", \"n0\":5, \"n1\":2, \"n2\":4, \"p0\":2.0e-3, \"p1\":0.65, \"p2\":0.02},"
"    {\"type\":\"NMOS\", \"n0\":6, \"n1\":3, \"n2\":4, \"p0\":2.0e-3, \"p1\":0.65, \"p2\":0.02},"
"    {\"type\":\"PMOS\", \"n0\":5, \"n1\":5, \"n2\":1, \"p0\":1.2e-3, \"p1\":0.70, \"p2\":0.03},"
"    {\"type\":\"PMOS\", \"n0\":6, \"n1\":5, \"n2\":1, \"p0\":1.2e-3, \"p1\":0.70, \"p2\":0.03},"
"    {\"type\":\"R\", \"n0\":6, \"n1\":0, \"p0\":250000.0}"
"  ]"
"}";

/* 3. 4-Stage Cascaded CMOS Inverter Chain with feedback bias resistor */
static const char *NETLIST_CMOS_CHAIN =
"{"
"  \"nodes\": 6,"
"  \"sweep\": {\"dev\": 1, \"start\": 0.2, \"stop\": 3.1, \"steps\": 21},"
"  \"devices\": ["
"    {\"type\":\"V\", \"n0\":1, \"n1\":0, \"p0\":3.3},"
"    {\"type\":\"V\", \"n0\":2, \"n1\":0, \"p0\":1.5},"
"    {\"type\":\"NMOS\", \"n0\":3, \"n1\":2, \"n2\":0, \"p0\":1.8e-3, \"p1\":0.68, \"p2\":0.02},"
"    {\"type\":\"PMOS\", \"n0\":3, \"n1\":2, \"n2\":1, \"p0\":1.8e-3, \"p1\":0.72, \"p2\":0.025},"
"    {\"type\":\"NMOS\", \"n0\":4, \"n1\":3, \"n2\":0, \"p0\":1.8e-3, \"p1\":0.68, \"p2\":0.02},"
"    {\"type\":\"PMOS\", \"n0\":4, \"n1\":3, \"n2\":1, \"p0\":1.8e-3, \"p1\":0.72, \"p2\":0.025},"
"    {\"type\":\"NMOS\", \"n0\":5, \"n1\":4, \"n2\":0, \"p0\":1.8e-3, \"p1\":0.68, \"p2\":0.02},"
"    {\"type\":\"PMOS\", \"n0\":5, \"n1\":4, \"n2\":1, \"p0\":1.8e-3, \"p1\":0.72, \"p2\":0.025},"
"    {\"type\":\"NMOS\", \"n0\":6, \"n1\":5, \"n2\":0, \"p0\":1.8e-3, \"p1\":0.68, \"p2\":0.02},"
"    {\"type\":\"PMOS\", \"n0\":6, \"n1\":5, \"n2\":1, \"p0\":1.8e-3, \"p1\":0.72, \"p2\":0.025},"
"    {\"type\":\"R\", \"n0\":6, \"n1\":3, \"p0\":50000.0}"
"  ]"
"}";

/* 4. Widlar/Cascode Diode-MOSFET Current Mirror Reference Ladder */
static const char *NETLIST_CASCODE_REF =
"{"
"  \"nodes\": 8,"
"  \"sweep\": {\"dev\": 0, \"start\": 2.2, \"stop\": 5.0, \"steps\": 15},"
"  \"devices\": ["
"    {\"type\":\"V\", \"n0\":1, \"n1\":0, \"p0\":3.3},"
"    {\"type\":\"R\", \"n0\":1, \"n1\":2, \"p0\":2200.0},"
"    {\"type\":\"D\", \"n0\":2, \"n1\":3, \"p0\":1.8e-14, \"p1\":1.02},"
"    {\"type\":\"D\", \"n0\":3, \"n1\":0, \"p0\":1.8e-14, \"p1\":1.02},"
"    {\"type\":\"NMOS\", \"n0\":4, \"n1\":2, \"n2\":5, \"p0\":2.4e-3, \"p1\":0.62, \"p2\":0.015},"
"    {\"type\":\"R\", \"n0\":5, \"n1\":0, \"p0\":680.0},"
"    {\"type\":\"PMOS\", \"n0\":4, \"n1\":4, \"n2\":1, \"p0\":1.4e-3, \"p1\":0.68, \"p2\":0.02},"
"    {\"type\":\"PMOS\", \"n0\":6, \"n1\":4, \"n2\":1, \"p0\":1.4e-3, \"p1\":0.68, \"p2\":0.02},"
"    {\"type\":\"NMOS\", \"n0\":6, \"n1\":7, \"n2\":8, \"p0\":2.2e-3, \"p1\":0.62, \"p2\":0.015},"
"    {\"type\":\"R\", \"n0\":1, \"n1\":7, \"p0\":10000.0},"
"    {\"type\":\"R\", \"n0\":7, \"n1\":0, \"p0\":12000.0},"
"    {\"type\":\"D\", \"n0\":8, \"n1\":0, \"p0\":3.0e-14, \"p1\":1.08}"
"  ]"
"}";

static const char *ALL_NETLISTS[4] = {
    NULL, NULL, NULL, NULL
};

int get_netlist_count(void) {
    return 4;
}

const char *get_netlist_json(int index) {
    ALL_NETLISTS[0] = NETLIST_BRIDGE;
    ALL_NETLISTS[1] = NETLIST_CMOS_OTA;
    ALL_NETLISTS[2] = NETLIST_CMOS_CHAIN;
    ALL_NETLISTS[3] = NETLIST_CASCODE_REF;
    if (index < 0 || index >= 4) return NULL;
    return ALL_NETLISTS[index];
}

static DevType parse_dev_type(const char *s) {
    if (strcmp(s, "R") == 0) return DEV_RES;
    if (strcmp(s, "V") == 0) return DEV_VSRC;
    if (strcmp(s, "I") == 0) return DEV_ISRC;
    if (strcmp(s, "D") == 0) return DEV_DIODE;
    if (strcmp(s, "NMOS") == 0) return DEV_NMOS;
    if (strcmp(s, "PMOS") == 0) return DEV_PMOS;
    return DEV_RES;
}

int load_netlist_json(const char *json_str, Circuit *out_ckt, int *sweep_dev_idx,
                      double *sweep_start, double *sweep_stop, int *sweep_steps) {
    cJSON *root = cJSON_Parse(json_str);
    if (!root) return 0;

    memset(out_ckt, 0, sizeof(*out_ckt));
    cJSON *jnodes = cJSON_GetObjectItemCaseSensitive(root, "nodes");
    out_ckt->num_nodes = jnodes ? jnodes->valueint : 0;

    cJSON *jsweep = cJSON_GetObjectItemCaseSensitive(root, "sweep");
    if (jsweep) {
        cJSON *jd = cJSON_GetObjectItemCaseSensitive(jsweep, "dev");
        cJSON *ja = cJSON_GetObjectItemCaseSensitive(jsweep, "start");
        cJSON *jb = cJSON_GetObjectItemCaseSensitive(jsweep, "stop");
        cJSON *js = cJSON_GetObjectItemCaseSensitive(jsweep, "steps");
        *sweep_dev_idx = jd ? jd->valueint : 0;
        *sweep_start = ja ? ja->valuedouble : 0.0;
        *sweep_stop = jb ? jb->valuedouble : 1.0;
        *sweep_steps = js ? js->valueint : 1;
    }

    cJSON *jdevs = cJSON_GetObjectItemCaseSensitive(root, "devices");
    cJSON *item = NULL;
    cJSON_ArrayForEach(item, jdevs) {
        if (out_ckt->num_devs >= MAX_DEVS) break;
        Device *dv = &out_ckt->devs[out_ckt->num_devs];
        memset(dv, 0, sizeof(*dv));

        cJSON *jt = cJSON_GetObjectItemCaseSensitive(item, "type");
        dv->type = jt && jt->valuestring ? parse_dev_type(jt->valuestring) : DEV_RES;

        cJSON *jn0 = cJSON_GetObjectItemCaseSensitive(item, "n0");
        cJSON *jn1 = cJSON_GetObjectItemCaseSensitive(item, "n1");
        cJSON *jn2 = cJSON_GetObjectItemCaseSensitive(item, "n2");
        cJSON *jp0 = cJSON_GetObjectItemCaseSensitive(item, "p0");
        cJSON *jp1 = cJSON_GetObjectItemCaseSensitive(item, "p1");
        cJSON *jp2 = cJSON_GetObjectItemCaseSensitive(item, "p2");

        dv->n0 = jn0 ? jn0->valueint : 0;
        dv->n1 = jn1 ? jn1->valueint : 0;
        dv->n2 = jn2 ? jn2->valueint : 0;
        dv->p0 = jp0 ? jp0->valuedouble : 0.0;
        dv->p1 = jp1 ? jp1->valuedouble : 0.0;
        dv->p2 = jp2 ? jp2->valuedouble : 0.0;

        if (dv->type == DEV_VSRC) {
            dv->branch_idx = out_ckt->num_vsrcs++;
        }
        out_ckt->num_devs++;
    }

    out_ckt->dim = out_ckt->num_nodes + out_ckt->num_vsrcs;
    cJSON_Delete(root);
    return (out_ckt->dim > 0 && out_ckt->dim <= MAX_MNA_DIM) ? 1 : 0;
}
