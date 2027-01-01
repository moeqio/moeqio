// Validate all rows after reopening the persisted database read-only.
#include <sqlite3.h>
#include <stdio.h>
#include <string.h>

static int matches(sqlite3_stmt *s, int i, const char *expected) {
    if (sqlite3_column_type(s,i)!=SQLITE_TEXT) return 0;
    const unsigned char *text=sqlite3_column_text(s,i);
    return text && sqlite3_column_bytes(s,i)==(int)strlen(expected) &&
           !memcmp(text,expected,strlen(expected));
}
static int row(sqlite3_stmt *s, const char *a, const char *b) {
    return sqlite3_step(s)==SQLITE_ROW && matches(s,0,a) && matches(s,1,b);
}
int main(int argc, char **argv) {
    if (argc!=2 || (strcmp(argv[1],"sink.db") && strcmp(argv[1],"example.db"))) return 2;
    int sink=!strcmp(argv[1],"sink.db");
    sqlite3 *db=NULL;
    sqlite3_stmt *s=NULL;
    const char *sql=sink ? "SELECT id, content FROM replay_records" :
                           "SELECT key, value FROM entries ORDER BY key";
    int ok=sqlite3_open_v2(argv[1],&db,SQLITE_OPEN_READONLY,NULL)==SQLITE_OK &&
           sqlite3_prepare_v2(db,sql,-1,&s,NULL)==SQLITE_OK &&
           (sink ? row(s,"order-7","created") : row(s,"a","1") && row(s,"b","2")) &&
           sqlite3_step(s)==SQLITE_DONE;
    if (!ok) fprintf(stderr,"unexpected rows or read error: %s\n",argv[1]);
    sqlite3_finalize(s);
    sqlite3_close(db);
    if (!ok) return 1;
    puts(sink ? "sink: [('order-7', 'created')]" : "a=1\nb=2");
}
