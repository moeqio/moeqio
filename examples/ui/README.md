# Render HTML fragments / 渲染 HTML 片段

Linux, Mojo 1.3.0. Run from the [source root](../../README.md); no server needed.
在 Linux 下安装 Mojo 1.3.0，从源码根目录运行，无需服务器。

```mojo
from moeqio.ui import heading, item, field
```

```sh
tools/mojo_env/mojo run -I . examples/ui/queue.mojo
tools/mojo_env/mojo run -I . examples/ui/draft.mojo
tools/mojo_env/mojo run -I . examples/ui/locale.mojo
```

Each example prints two UTF-8 lines. 每个示例输出两行 UTF-8。

| Task / 任务 | Example / 示例 | Result / 结果 |
|---|---|---|
| List and empty state / 列表和空状态 | [queue](queue.mojo) · `heading`, `item` | Idle, then two escaped rows / 先空闲，再按顺序显示两项 |
| Escaped field and errors / 字段转义与错误回显 | [editor](draft.mojo) · `field` | Quoted draft with alert, then ok without alert / 保留引号并提示错误，修正后无提示 |
| Bilingual views / 双语切换 | [page](locale.mojo) · `heading` | Save as en.html then zh.html in one directory for reciprocal links / 两行依次保存为同目录下的 en.html 和 zh.html，即可相互跳转 |

Legacy import / 旧版兼容导入：`from surfaces import heading, item, field`. For an external file / 外部调用：`mojo run -I /path/to/source-root main.mojo`.

Pass raw strings once. `heading` and `item` wrap escaped text in h1 and li; `field` renders an input named draft with a double-quoted value. Keep tags and URLs constant. These functions cannot sanitize scripts or URLs. NUL raises: discard partial output, correct the input before retrying. The caller supplies validation state and handles POST /label; rendering never confirms a save.

传原始字符串，不要预转义。`heading` 和 `item` 分别生成 h1 和 li，`field` 生成名为 draft、值用双引号包裹的输入框。固定标签和链接，勿用于脚本或网址转义。遇 NUL 会抛错，丢弃未完成的输出，修正后再试。校验状态及 POST /label 由调用方处理，渲染不代表保存成功。

[Public API / 公开接口](../../moeqio/ui/__init__.mojo)