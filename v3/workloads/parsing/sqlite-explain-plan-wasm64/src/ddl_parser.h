#pragma once

#include "ddl_ast.h"

void parse_sqlite_ddl(const char *sql, uint32_t len, SchemaCatalog *cat);
ExplainPlan explain_select_query(const SchemaCatalog *cat, const char *sql, uint32_t len);
SqlAffinity compute_sqlite_affinity(SqlStr decl_type);
