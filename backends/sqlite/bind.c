#include <sqlite3.h>

/* Keep SQLite's C-specific destructor sentinel out of the Mojo ABI. */
int moeqio_sqlite_bind_text(sqlite3_stmt *stmt, int index,
                             const char *bytes, int length) {
    /* A null pointer would bind SQL NULL even when length is zero. */
    return sqlite3_bind_text(stmt, index, length == 0 ? "" : bytes, length,
                             SQLITE_TRANSIENT);
}
