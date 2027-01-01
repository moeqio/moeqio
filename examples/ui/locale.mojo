from moeqio.ui import heading


def page(zh: Bool) raises -> String:
    var title: String = "Builds & releases"
    var switch_link: String = '<a href="zh.html">中文</a>'
    if zh:
        title = "构建与发布"
        switch_link = '<a href="en.html">English</a>'
    return String(
        '<!doctype html><meta charset="utf-8">', heading(title), switch_link
    )


def main() raises:
    print(page(False))
    print(page(True))
