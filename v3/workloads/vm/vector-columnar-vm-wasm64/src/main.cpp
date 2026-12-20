#include "vector.hpp"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    colvm::Database* db = static_cast<colvm::Database*>(glorp_malloc(sizeof(colvm::Database)));
    db->init_tpch_like();
    return colvm::execute_sql_plans(*db);
}
