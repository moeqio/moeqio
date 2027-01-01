from moeqio.ui import heading, item


def queue(jobs: List[String]) raises -> String:
    var html = heading("Waiting")
    if len(jobs) == 0:
        return String(html, "<p>Idle</p>")
    html += "<ul>"
    for job in jobs:
        html += item(job)
    return String(html, "</ul>")


def main() raises:
    print(queue(List[String]()))
    var jobs: List[String] = ["<nightly>", "雪 & ice"]
    print(queue(jobs))
