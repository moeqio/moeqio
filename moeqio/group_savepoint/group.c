#include <stddef.h>
#include <sqlite3.h>

/* No retained pointers: bind, step, and finalize within the Mojo borrow. */
int moeqio_step_text_pair(sqlite3 *db, const char *sql, const char *key, sqlite3_uint64 nk,
                         const char *value, sqlite3_uint64 nv) {
    sqlite3_stmt *s = NULL;
    int rc = sqlite3_prepare_v2(db, sql,
                                -1, &s, NULL);
    if (rc == SQLITE_OK)
        rc = sqlite3_bind_text64(s, 1, key ? key : "", nk, SQLITE_STATIC, SQLITE_UTF8);
    if (rc == SQLITE_OK)
        rc = sqlite3_bind_text64(s, 2, value ? value : "", nv, SQLITE_STATIC, SQLITE_UTF8);
    if (rc == SQLITE_OK) {
        rc = sqlite3_step(s);
        rc = rc == SQLITE_DONE ? SQLITE_OK : sqlite3_extended_errcode(db);
    }
    int end = sqlite3_finalize(s);
    return rc == SQLITE_OK ? end : rc;
}
