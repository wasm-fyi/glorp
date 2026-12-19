#include "cat_model.h"
#include "cJSON.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

static const char *TREATY_CONFIG_JSON =
    "{"
    "\"program\":\"GlobalMultiPeril2026\","
    "\"layers\":["
    "  {\"id\":1,\"perils\":7,\"occ_attach\":25.0,\"occ_limit\":50.0,\"agg_ded\":0.0,\"agg_lim\":100.0,\"share\":0.90,\"reinst_rate\":1.00,\"max_reinst\":1.0,\"rol\":0.185},"
    "  {\"id\":2,\"perils\":7,\"occ_attach\":75.0,\"occ_limit\":100.0,\"agg_ded\":0.0,\"agg_lim\":200.0,\"share\":0.95,\"reinst_rate\":1.00,\"max_reinst\":1.0,\"rol\":0.125},"
    "  {\"id\":3,\"perils\":3,\"occ_attach\":175.0,\"occ_limit\":175.0,\"agg_ded\":0.0,\"agg_lim\":350.0,\"share\":1.00,\"reinst_rate\":0.50,\"max_reinst\":1.0,\"rol\":0.072},"
    "  {\"id\":4,\"perils\":7,\"occ_attach\":350.0,\"occ_limit\":250.0,\"agg_ded\":0.0,\"agg_lim\":500.0,\"share\":1.00,\"reinst_rate\":0.00,\"max_reinst\":1.0,\"rol\":0.041},"
    "  {\"id\":5,\"perils\":7,\"occ_attach\":15.0,\"occ_limit\":45.0,\"agg_ded\":60.0,\"agg_lim\":120.0,\"share\":0.85,\"reinst_rate\":0.00,\"max_reinst\":0.0,\"rol\":0.095},"
    "  {\"id\":6,\"perils\":5,\"occ_attach\":50.0,\"occ_limit\":80.0,\"agg_ded\":30.0,\"agg_lim\":160.0,\"share\":0.75,\"reinst_rate\":1.00,\"max_reinst\":1.0,\"rol\":0.068}"
    "]"
    "}";

static float json_num(const cJSON *obj, const char *key, float fallback) {
    const cJSON *item = cJSON_GetObjectItemCaseSensitive(obj, key);
    if (cJSON_IsNumber(item)) {
        return (float)item->valuedouble;
    }
    return fallback;
}

int build_cat_program(CatProgram *prog) {
    memset(prog, 0, sizeof(*prog));

    cJSON *root = cJSON_Parse(TREATY_CONFIG_JSON);
    if (!root) {
        return -1;
    }

    const cJSON *layers = cJSON_GetObjectItemCaseSensitive(root, "layers");
    if (!cJSON_IsArray(layers)) {
        cJSON_Delete(root);
        return -1;
    }

    int count = 0;
    const cJSON *elem = NULL;
    cJSON_ArrayForEach(elem, layers) {
        if (count >= NUM_LAYERS) break;
        TreatyLayer *l = &prog->layers[count];
        l->layer_id = (uint32_t)json_num(elem, "id", (float)(count + 1));
        l->peril_mask = (uint32_t)json_num(elem, "perils", 7.0f);
        l->occ_attach = json_num(elem, "occ_attach", 25.0f);
        l->occ_limit = json_num(elem, "occ_limit", 50.0f);
        l->agg_deductible = json_num(elem, "agg_ded", 0.0f);
        l->agg_limit = json_num(elem, "agg_lim", 100.0f);
        l->ceded_share = json_num(elem, "share", 1.0f);
        l->reinstatement_rate = json_num(elem, "reinst_rate", 1.0f);
        l->max_reinstatements = json_num(elem, "max_reinst", 1.0f);
        float rol = json_num(elem, "rol", 0.08f);
        l->base_premium = l->occ_limit * l->ceded_share * rol;
        count++;
    }
    prog->num_layers = count;
    cJSON_Delete(root);

    /* Generate realistic heavy-tailed Event Loss Table (ELT) across 3 global perils */
    uint64_t rng = 0x4341545f454c545fULL;
    float cum_rate = 0.0f;
    for (int i = 0; i < NUM_ELT_EVENTS; i++) {
        uint64_t r1 = glorp_splitmix64(&rng);
        uint64_t r2 = glorp_splitmix64(&rng);
        float u1 = (float)((r1 >> 40) + 1) / 16777218.0f;
        float u2 = (float)((r2 >> 40) + 1) / 16777218.0f;

        uint32_t peril = (uint32_t)(i % 3);
        /* Severity-frequency inverse correlation: big tail events are rarer */
        float sev_scale = (peril == 0) ? 1.35f : ((peril == 1) ? 1.15f : 0.80f);
        float pareto_sev = 12.0f * sev_scale * powf(u1, -0.78f);
        if (pareto_sev > 780.0f) pareto_sev = 780.0f;

        float rate = 0.0008f + 0.032f * (1.0f - u1) * (0.6f + 0.4f * u2);
        if (pareto_sev > 200.0f) {
            rate *= 0.22f;
        }

        CatEvent *ev = &prog->events[i];
        ev->event_id = (uint32_t)(1000 + i);
        ev->peril_id = peril;
        ev->rate = rate;
        ev->mean_loss = pareto_sev;
        ev->std_dev = pareto_sev * (0.28f + 0.25f * u2);
        ev->exp_value = pareto_sev * (1.65f + 0.45f * u1);

        cum_rate += rate;
        ev->prob_cdf_end = cum_rate;
    }

    prog->total_lambda = cum_rate;
    for (int i = 0; i < NUM_ELT_EVENTS; i++) {
        prog->events[i].prob_cdf_end /= cum_rate;
    }
    prog->events[NUM_ELT_EVENTS - 1].prob_cdf_end = 1.0f;
    return 0;
}
