"""Renders tests/site with the real Quarto against a stand-in API and checks the pages. Needs `quarto` and `curl`."""
import json, os, re, shutil, socket, subprocess, sys, tempfile, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
work = Path(tempfile.mkdtemp())
site = work / "site"
shutil.copytree(HERE / "site", site, ignore=shutil.ignore_patterns("_extensions", "_site", "automatio-results", ".quarto"))
shutil.copytree(HERE.parent / "_extensions", site / "_extensions")
log = work / "calls.log"
with socket.socket() as probe:
    probe.bind(("127.0.0.1", 0))
    port = probe.getsockname()[1]
api = subprocess.Popen([sys.executable, str(HERE / "mock.py"), str(port), str(log)])
quarto = shutil.which("quarto")
script = site / "_extensions" / "automatio" / "automatio.lua"
lua = script.read_text(encoding="utf-8")
assert lua.count('"https://automatio.ai/api/v1"') == 1
script.write_text(lua.replace("https://automatio.ai/api/v1", f"http://127.0.0.1:{port}/api/v1"), encoding="utf-8")


def render(target, *more, key="test-key", **env):
    log.write_text("")
    values = {**os.environ, "AUTOMATIO_API_URL": "http://127.0.0.1:1", "AUTOMATIO_API_KEY": key, **env}
    done = subprocess.run([quarto, "render", str(target), *more], env=values, capture_output=True, text=True, encoding="utf-8")
    assert done.returncode == 0, done.stdout + done.stderr
    return done.stdout + done.stderr, [json.loads(line) for line in log.read_text(encoding="utf-8").splitlines()]


def page(name):
    html = (site / "_site" / f"{name}.html").read_text(encoding="utf-8")
    return re.sub(r"\s+", " ", html[html.index("<main"):html.index("</main>")])


def check(name, value):
    print(("ok    " if value else "FAIL  ") + name)
    if not value:
        check.failed = True


check.failed = False
try:
    for _ in range(50):
        with socket.socket() as probe:
            if probe.connect_ex(("127.0.0.1", port)) == 0:
                break
        time.sleep(0.1)
    out, calls = render(site)
    index, errors = page("index"), page("errors")
    check("the answer is in the page", "Paris is the capital of <strong>France</strong>" in index)
    check("its heading is not a heading of the document", "<strong>Short answer</strong>" in index and "Short answer</h" not in index)
    check("its HTML is shown as text", "<script>alert" not in index and "&lt;script&gt;" in index)
    check("a reader sees who wrote it", "Written by an AI agent (Automatio) on" in index)
    check("three search results", index.count("Result ") == 3 and 'href="https://example.com/3"' in index)
    check("the picture with its caption", re.search(r'<img src="automatio-results/screenshot-\w+\.png"[^>]*alt="The example page"', index) and "The example page</figcaption>" in index)
    check("the picture inside a line", "A picture in a line: <img" in index)
    check("both pictures are published", len(list((site / "_site" / "automatio-results").glob("*.png"))) == 2)
    check("quotes and umlauts arrive", any(c[2] and 'France? "Quoted" and ünï' in c[2].get("goal", "") for c in calls))
    check("size of the picture is sent", ["POST", "/api/v1/tools/web_screenshot", {"url": "https://example.com", "viewport": {"width": 800, "height": 600}}] in calls)
    check("an unknown word is explained", "?automatio: unknown word &quot;dance&quot;" in errors or '?automatio: unknown word "dance"' in errors or "?automatio: unknown word “dance”" in errors)
    check("a failed task is told", "?automatio: the task failed." in errors)
    check("a question of the agent is told", "the agent has a question for you" in errors)
    check("problems are in the log", "the task failed" in out)

    out, calls = render(site / "index.qmd", key="")
    check("the second render calls nobody and needs no key", calls == [] and "Paris is the capital" in page("index"))
    out, calls = render(site / "index.qmd", AUTOMATIO_REFRESH="1")
    check("AUTOMATIO_REFRESH asks again", len([c for c in calls if c[1] == "/api/v1/agent"]) == 1)

    slow = site / "slow.qmd"
    slow.write_text('---\ntitle: Slow\n---\n\n{{< automatio ask "still working" >}}\n', encoding="utf-8")
    out, first = render(slow, AUTOMATIO_WAIT_SECONDS="1")
    check("a long task does not hold the render for ever", "still running" in out)
    out, second = render(slow, AUTOMATIO_WAIT_SECONDS="1")
    check("the next render goes on with the same task", [c for c in first if c[0] == "POST"] and not [c for c in second if c[0] == "POST"])

    fresh = '---\ntitle: X\n---\n\n{{< automatio search "%s" >}}\n'
    (site / "nokey.qmd").write_text(fresh % "no key", encoding="utf-8")
    check("without a key it says where to get one", "Make a key at" in render(site / "nokey.qmd", key="")[0])
    check("a wrong key is told", "This API key is not valid" in render(site / "nokey.qmd", key="wrong")[0])
    check("no credits is told with the way out", "Add credits at" in render(site / "nokey.qmd", key="poor-key")[0])

    render(site / "index.qmd", "--to", "docx")
    render(site / "index.qmd", "--to", "typst")
    check("Word and PDF (Typst)", (site / "_site" / "index.docx").exists() and (site / "_site" / "index.pdf").exists())
finally:
    api.terminate()
sys.exit(1 if check.failed else 0)
