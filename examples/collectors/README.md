# Restart independent collectors / 独立恢复采集进度

Community RC7 candidate, Mojo 1.3.0, cc and SQLite ≥3.24 development files. From the patched root set MOJO_SDK_ROOT and put its lib on LD_LIBRARY_PATH. / 设置 SDK 和运行库路径，使用全新的本地数据库：

```sh
cc -c backends/sqlite/bind.c -o bind.o
for name in market usage; do
  tools/mojo_env/mojo build -O3 -I . examples/collectors/$name.mojo -Xlinker bind.o -Xlinker -lsqlite3 -o $name
done
./market pages.db init
./market pages.db A
./usage pages.db A
./market pages.db A
```

Expect `Market/A 0 1 1`, `Usage/A 0 1 0`, `Market/A 1 0 1` (namespace, token, inserted, replayed). Each call consumes one built-in sample page. Usage stays at 0 while Market advances. / 每次处理一页本地样例，输出命名空间、游标、新增和重放数。两者独立重启，保留零值，空页也能推进游标。

`from moeqio.storage.sqlite import SQLiteStore, Entry, BatchResult`. Open SQLiteStore(path, create=True) and call initialize() once to create both tables, also on old databases. Use a separate connection per writer. / 旧库也要先初始化游标表；各写入方独立连接。

- `insert_once(key: String, value: String) raises -> Bool`: new True, exact replay False, different value raises `SQLite insert_once conflict`. `insert_if_absent` returns False for any existing key. / 前者拒绝同键不同值，后者保留原值。
- `upsert_batch(entries: List[Entry]) raises -> BatchResult` applies in order; inserted, updated, replayed count committed inputs. `write_batch` still aborts on duplicates. / 批量更新按输入顺序计数；严格写入遇到重复即整批回滚。
- `cursor(namespace: String) raises -> Optional[String]`; `commit_page(namespace: String, expected: Optional[String], next_token: String, entries: List[Entry]) raises -> BatchResult` checks expected under BEGIN IMMEDIATE then commits immutable rows and token together. Prefix global row keys yourself. None differs from empty or zero. Use non-repeating tokens; equality cannot detect ABA. On stale cursor reload and refetch; on SQLITE_BUSY no automatic retry. / 行键需自行加站点前缀。游标不能循环复用；过期时重新读取并取页，忙时不自动重试。冲突或提交失败时回滚。
