#include "sqli_keywords.h"
#include "string.h"

typedef struct {
    const char *word;
    char        type;
    uint8_t     dialect_mask; /* bitmask of (1 << dialect) */
} KwEntry;

#define D_ALL   0x0Fu
#define D_MYSQL (1u << DIALECT_MYSQL)
#define D_PGSQL (1u << DIALECT_PGSQL)
#define D_MSSQL (1u << DIALECT_MSSQL)

/* Sorted lexicographically (uppercase) for binary search */
static const KwEntry KW_TABLE[] = {
    { "ABS",               TOK_FUNCTION,   D_ALL },
    { "ALL",               TOK_KEYWORD,    D_ALL },
    { "ALTER",             TOK_KEYWORD,    D_ALL },
    { "AND",               TOK_LOGIC_OP,   D_ALL },
    { "ANY",               TOK_KEYWORD,    D_ALL },
    { "AS",                TOK_KEYWORD,    D_ALL },
    { "ASC",               TOK_KEYWORD,    D_ALL },
    { "ASCII",             TOK_FUNCTION,   D_ALL },
    { "AVG",               TOK_FUNCTION,   D_ALL },
    { "BEGIN",             TOK_KEYWORD,    D_ALL },
    { "BENCHMARK",         TOK_FUNCTION,   D_MYSQL },
    { "BETWEEN",           TOK_LOGIC_OP,   D_ALL },
    { "BIGINT",            TOK_SQLTYPE,    D_ALL },
    { "BINARY",            TOK_SQLTYPE,    D_ALL },
    { "BIT",               TOK_SQLTYPE,    D_MSSQL | D_MYSQL },
    { "BY",                TOK_KEYWORD,    D_ALL },
    { "CASE",              TOK_KEYWORD,    D_ALL },
    { "CAST",              TOK_FUNCTION,   D_ALL },
    { "CHAR",              TOK_FUNCTION,   D_ALL },
    { "CHR",               TOK_FUNCTION,   D_PGSQL },
    { "COALESCE",          TOK_FUNCTION,   D_ALL },
    { "COLLATE",           TOK_COLLATE,    D_ALL },
    { "CONCAT",            TOK_FUNCTION,   D_ALL },
    { "CONVERT",           TOK_FUNCTION,   D_MSSQL | D_MYSQL },
    { "COUNT",             TOK_FUNCTION,   D_ALL },
    { "CREATE",            TOK_KEYWORD,    D_ALL },
    { "CURRENT_USER",      TOK_FUNCTION,   D_ALL },
    { "DATABASE",          TOK_FUNCTION,   D_MYSQL },
    { "DECLARE",           TOK_TSQL,       D_MSSQL | D_PGSQL },
    { "DELAY",             TOK_KEYWORD,    D_MSSQL },
    { "DELETE",            TOK_EXPRESSION, D_ALL },
    { "DESC",              TOK_KEYWORD,    D_ALL },
    { "DISTINCT",          TOK_KEYWORD,    D_ALL },
    { "DIV",               TOK_OPERATOR,   D_MYSQL },
    { "DROP",              TOK_EXPRESSION, D_ALL },
    { "DUAL",              TOK_KEYWORD,    D_MYSQL },
    { "ELSE",              TOK_KEYWORD,    D_ALL },
    { "END",               TOK_KEYWORD,    D_ALL },
    { "EXEC",              TOK_TSQL,       D_MSSQL },
    { "EXECUTE",           TOK_TSQL,       D_MSSQL | D_PGSQL },
    { "EXISTS",            TOK_FUNCTION,   D_ALL },
    { "EXTRACTVALUE",      TOK_FUNCTION,   D_MYSQL },
    { "FALSE",             TOK_NUMBER,     D_ALL },
    { "FLOAT",             TOK_SQLTYPE,    D_ALL },
    { "FOR",               TOK_KEYWORD,    D_ALL },
    { "FROM",              TOK_KEYWORD,    D_ALL },
    { "GROUP",             TOK_GROUP,      D_ALL },
    { "GROUP_CONCAT",      TOK_FUNCTION,   D_MYSQL },
    { "HAVING",            TOK_KEYWORD,    D_ALL },
    { "HEX",               TOK_FUNCTION,   D_MYSQL },
    { "IF",                TOK_FUNCTION,   D_MYSQL | D_MSSQL },
    { "IFNULL",            TOK_FUNCTION,   D_MYSQL },
    { "ILIKE",             TOK_OPERATOR,   D_PGSQL },
    { "IN",                TOK_OPERATOR,   D_ALL },
    { "INFORMATION_SCHEMA",TOK_KEYWORD,    D_ALL },
    { "INNER",             TOK_KEYWORD,    D_ALL },
    { "INSERT",            TOK_EXPRESSION, D_ALL },
    { "INT",               TOK_SQLTYPE,    D_ALL },
    { "INTEGER",           TOK_SQLTYPE,    D_ALL },
    { "INTERSECT",         TOK_UNION,      D_ALL },
    { "INTO",              TOK_KEYWORD,    D_ALL },
    { "IS",                TOK_OPERATOR,   D_ALL },
    { "JOIN",              TOK_KEYWORD,    D_ALL },
    { "JSON_EXTRACT",      TOK_FUNCTION,   D_MYSQL | D_PGSQL },
    { "LEFT",              TOK_FUNCTION,   D_ALL },
    { "LEN",               TOK_FUNCTION,   D_MSSQL },
    { "LENGTH",            TOK_FUNCTION,   D_ALL },
    { "LIKE",              TOK_OPERATOR,   D_ALL },
    { "LIMIT",             TOK_KEYWORD,    D_MYSQL | D_PGSQL },
    { "LOAD_FILE",         TOK_FUNCTION,   D_MYSQL },
    { "LOWER",             TOK_FUNCTION,   D_ALL },
    { "MAX",               TOK_FUNCTION,   D_ALL },
    { "MD5",               TOK_FUNCTION,   D_MYSQL | D_PGSQL },
    { "MID",               TOK_FUNCTION,   D_MYSQL },
    { "MIN",               TOK_FUNCTION,   D_ALL },
    { "MOD",               TOK_OPERATOR,   D_ALL },
    { "NOT",               TOK_LOGIC_OP,   D_ALL },
    { "NULL",              TOK_NUMBER,     D_ALL },
    { "NVARCHAR",          TOK_SQLTYPE,    D_MSSQL },
    { "OFFSET",            TOK_KEYWORD,    D_ALL },
    { "ON",                TOK_KEYWORD,    D_ALL },
    { "OR",                TOK_LOGIC_OP,   D_ALL },
    { "ORDER",             TOK_GROUP,      D_ALL },
    { "OUTFILE",           TOK_KEYWORD,    D_MYSQL },
    { "PG_SLEEP",          TOK_FUNCTION,   D_PGSQL },
    { "PRINT",             TOK_TSQL,       D_MSSQL },
    { "PROCEDURE",         TOK_KEYWORD,    D_ALL },
    { "RAND",              TOK_FUNCTION,   D_ALL },
    { "REGEXP",            TOK_OPERATOR,   D_MYSQL },
    { "REPLACE",           TOK_FUNCTION,   D_ALL },
    { "RETURN",            TOK_TSQL,       D_ALL },
    { "RIGHT",             TOK_FUNCTION,   D_ALL },
    { "RLIKE",             TOK_OPERATOR,   D_MYSQL },
    { "SCHEMA",            TOK_FUNCTION,   D_MYSQL | D_PGSQL },
    { "SELECT",            TOK_EXPRESSION, D_ALL },
    { "SET",               TOK_EXPRESSION, D_ALL },
    { "SHA1",              TOK_FUNCTION,   D_MYSQL },
    { "SLEEP",             TOK_FUNCTION,   D_MYSQL },
    { "SP_EXECUTESQL",     TOK_FUNCTION,   D_MSSQL },
    { "STRING_AGG",        TOK_FUNCTION,   D_PGSQL | D_MSSQL },
    { "SUBSTR",            TOK_FUNCTION,   D_ALL },
    { "SUBSTRING",         TOK_FUNCTION,   D_ALL },
    { "SUM",               TOK_FUNCTION,   D_ALL },
    { "SYSTEM_USER",       TOK_FUNCTION,   D_MSSQL | D_MYSQL },
    { "TABLE",             TOK_KEYWORD,    D_ALL },
    { "TEXT",              TOK_SQLTYPE,    D_PGSQL | D_MSSQL },
    { "THEN",              TOK_KEYWORD,    D_ALL },
    { "TOP",               TOK_KEYWORD,    D_MSSQL },
    { "TRIM",              TOK_FUNCTION,   D_ALL },
    { "TRUE",              TOK_NUMBER,     D_ALL },
    { "TRUNCATE",          TOK_EXPRESSION, D_ALL },
    { "UNHEX",             TOK_FUNCTION,   D_MYSQL },
    { "UNION",             TOK_UNION,      D_ALL },
    { "UPDATE",            TOK_EXPRESSION, D_ALL },
    { "UPDATEXML",         TOK_FUNCTION,   D_MYSQL },
    { "UPPER",             TOK_FUNCTION,   D_ALL },
    { "USER",              TOK_FUNCTION,   D_ALL },
    { "USING",             TOK_KEYWORD,    D_ALL },
    { "VALUES",            TOK_KEYWORD,    D_ALL },
    { "VARCHAR",           TOK_SQLTYPE,    D_ALL },
    { "VERSION",           TOK_FUNCTION,   D_ALL },
    { "WAITFOR",           TOK_TSQL,       D_MSSQL },
    { "WHEN",              TOK_KEYWORD,    D_ALL },
    { "WHERE",             TOK_KEYWORD,    D_ALL },
    { "WHILE",             TOK_TSQL,       D_MSSQL },
    { "WITH",              TOK_KEYWORD,    D_ALL },
    { "XOR",               TOK_LOGIC_OP,   D_MYSQL },
    { "XP_CMDSHELL",       TOK_FUNCTION,   D_MSSQL }
};

static int cmp_upper(const char *a, size_t alen, const char *b) {
    size_t i = 0;
    while (i < alen && b[i]) {
        uint8_t ca = (uint8_t)a[i];
        if (ca >= 'a' && ca <= 'z') ca -= 32u;
        uint8_t cb = (uint8_t)b[i];
        if (ca != cb) return (int)ca - (int)cb;
        i++;
    }
    if (i < alen) return 1;
    if (b[i]) return -1;
    return 0;
}

char sqli_lookup_keyword(const char *word, size_t len, SqliDialect dialect) {
    if (len == 0 || len > 32) return TOK_BAREWORD;
    size_t lo = 0;
    size_t hi = sizeof(KW_TABLE) / sizeof(KW_TABLE[0]);
    uint8_t dbit = (uint8_t)(1u << (uint8_t)dialect);
    while (lo < hi) {
        size_t mid = lo + (hi - lo) / 2u;
        int c = cmp_upper(word, len, KW_TABLE[mid].word);
        if (c == 0) {
            if ((KW_TABLE[mid].dialect_mask & dbit) != 0 || KW_TABLE[mid].dialect_mask == D_ALL) {
                return KW_TABLE[mid].type;
            }
            return TOK_BAREWORD;
        }
        if (c < 0) hi = mid;
        else lo = mid + 1u;
    }
    return TOK_BAREWORD;
}
