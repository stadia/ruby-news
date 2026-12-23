#!/usr/bin/env python3
"""trunk build 산출물(dist/*.css)의 실제 CSS 규칙과 브라우저 표시 상태를 검증한다."""

from __future__ import annotations

import glob
import html
import json
import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

WEB_DIR = Path(__file__).resolve().parent.parent
CHROME_TIMEOUT_SECONDS = 30
# Chrome Blink PointerType bitmask: 2 = coarse (터치), 4 = fine (마우스)
POINTER_COARSE = "2"
POINTER_FINE = "4"


def find_chrome() -> str:
    candidates = [
        shutil.which("google-chrome"),
        shutil.which("google-chrome-stable"),
        shutil.which("chromium"),
        shutil.which("chromium-browser"),
        "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
    ]
    for path in candidates:
        if path and os.path.exists(path):
            return path
    raise SystemExit("headless Chrome binary not found")


def read_built_css() -> str:
    files = sorted(glob.glob(str(WEB_DIR / "dist" / "*.css")))
    if not files:
        raise SystemExit("dist/*.css not found; run `trunk build --release` first")
    return "\n".join(Path(f).read_text(encoding="utf-8") for f in files)


def extract_pagination_classes() -> tuple[str, str, str, str, str, str]:
    src = (WEB_DIR / "src" / "components" / "pagination.rs").read_text(encoding="utf-8")
    item_base = re.search(r'const ITEM_BASE: &str = "([^"]+)";', src)
    nav_cls = re.search(r'<nav[^>]*class="([^"]+)"', src)
    ul_cls = re.search(r'<ul[^>]*class="([^"]+)"', src)
    ellipsis_cls = re.search(r'<span aria-hidden="true" class="([^"]+)"', src)
    edge_classes = re.findall(r'item\(href\((?:1|pages)\), false, "([^"]*)"', src)
    if not (item_base and nav_cls and ul_cls and ellipsis_cls and len(edge_classes) == 2):
        raise SystemExit("failed to extract classes from src/components/pagination.rs")
    return (
        item_base.group(1),
        nav_cls.group(1),
        ul_cls.group(1),
        ellipsis_cls.group(1),
        edge_classes[0],
        edge_classes[1],
    )


def build_pagination_markup(
    item_cls: str,
    nav_cls: str,
    ul_cls: str,
    ellipsis_cls: str,
    first_cls: str,
    last_cls: str,
) -> str:
    icon = '<svg aria-hidden="true" class="h-4 w-4 shrink-0" viewBox="0 0 24 24"></svg>'
    icon_mr = '<svg aria-hidden="true" class="h-4 w-4 mr-1 shrink-0" viewBox="0 0 24 24"></svg>'
    icon_ml = '<svg aria-hidden="true" class="h-4 w-4 ml-1 shrink-0" viewBox="0 0 24 24"></svg>'
    icon_prev = '<svg aria-hidden="true" class="h-4 w-4 sm:mr-1 shrink-0" viewBox="0 0 24 24"></svg>'
    icon_next = '<svg aria-hidden="true" class="h-4 w-4 sm:ml-1 shrink-0" viewBox="0 0 24 24"></svg>'
    ellipsis = f'<li><span aria-hidden="true" class="{ellipsis_cls}">{icon}</span></li>'
    return f"""
    <main class="px-4">
      <div class="max-w-2xl mx-auto py-12 px-4 sm:px-6">
        <div class="pagy mt-auto">
          <nav class="{nav_cls}">
            <ul class="{ul_cls}">
              <li><a href="#1" data-role="first" class="{item_cls} {first_cls}">{icon_mr}처음</a></li>
              <li><a href="#499" data-role="prev" class="{item_cls}">{icon_prev}<span class="sr-only sm:not-sr-only">이전</span></a></li>
              {ellipsis}
              <li><a href="#499" data-role="page" class="{item_cls}">499</a></li>
              <li><a href="#500" data-role="page" aria-current="page" class="{item_cls}">500</a></li>
              <li><a href="#501" data-role="page" class="{item_cls}">501</a></li>
              {ellipsis}
              <li><a href="#501" data-role="next" class="{item_cls}"><span class="sr-only sm:not-sr-only">다음</span>{icon_next}</a></li>
              <li><a href="#1200" data-role="last" class="{item_cls} {last_cls}">마지막{icon_ml}</a></li>
            </ul>
          </nav>
        </div>
      </div>
    </main>
    """


def build_iframe_srcdoc(css: str, body: str) -> str:
    return (
        "<!doctype html><html><head><meta charset='utf-8'>"
        f"<style>{css}</style></head><body style='margin:0'>{body}</body></html>"
    )


def run_chrome_measure(css: str, widths: dict[str, int], pointer_type: str) -> dict:
    classes = extract_pagination_classes()
    doc_html = html.escape(
        build_iframe_srcdoc(css, build_pagination_markup(*classes)),
        quote=True,
    )
    iframes = "\n".join(
        f'  <iframe id="{name}" style="width:{width}px;height:400px;border:0" srcdoc="{doc_html}"></iframe>'
        for name, width in widths.items()
    )
    names_json = json.dumps(list(widths.keys()))

    page_html = f"""<!doctype html>
<html>
<head><meta charset="utf-8"></head>
<body>
{iframes}
  <pre id="result"></pre>
  <script>
    window.addEventListener("load", () => {{
      function measure(id) {{
        const doc = document.getElementById(id).contentDocument;
        const win = document.getElementById(id).contentWindow;
        const nav = doc.querySelector("nav");
        const navRect = nav.getBoundingClientRect();
        const links = Array.from(doc.querySelectorAll("a"));
        const byRole = (role) => links.find((el) => el.dataset.role === role);
        const visibleLinks = links.filter((el) => win.getComputedStyle(el).display !== "none");
        const overflowLinks = visibleLinks
          .filter((el) => {{
            const r = el.getBoundingClientRect();
            return r.left < navRect.left - 0.5 || r.right > navRect.right + 0.5;
          }})
          .map((el) => el.textContent);
        const minTouch = visibleLinks.reduce((acc, el) => {{
          const r = el.getBoundingClientRect();
          return Math.min(acc, r.width, r.height);
        }}, Infinity);
        const rowTops = [];
        for (const el of visibleLinks) {{
          const top = Math.round(el.getBoundingClientRect().top);
          if (!rowTops.some((t) => Math.abs(t - top) <= 2)) rowTops.push(top);
        }}
        return {{
          pointerFine: win.matchMedia("(pointer: fine)").matches,
          firstDisplay: win.getComputedStyle(byRole("first")).display,
          lastDisplay: win.getComputedStyle(byRole("last")).display,
          prevDisplay: win.getComputedStyle(byRole("prev")).display,
          navScrollWidth: nav.scrollWidth,
          navClientWidth: nav.clientWidth,
          docScrollWidth: doc.documentElement.scrollWidth,
          overflowLinks,
          minTouch,
          rows: rowTops.length,
        }};
      }}
      const out = {{}};
      for (const name of {names_json}) out[name] = measure(name);
      document.getElementById("result").textContent = JSON.stringify(out);
    }});
  </script>
</body>
</html>
"""

    with tempfile.NamedTemporaryFile("w", suffix=".html", delete=False, encoding="utf-8") as tmp:
        tmp.write(page_html)
        tmp_path = tmp.name

    try:
        chrome = find_chrome()
        proc = subprocess.run(
            [
                chrome,
                "--headless=new",
                "--no-sandbox",
                "--disable-gpu",
                f"--blink-settings=primaryPointerType={pointer_type},availablePointerTypes={pointer_type}",
                "--dump-dom",
                f"file://{tmp_path}",
            ],
            capture_output=True,
            text=True,
            timeout=CHROME_TIMEOUT_SECONDS,
        )
    finally:
        os.unlink(tmp_path)

    if proc.returncode != 0:
        raise SystemExit(
            f"headless Chrome exited with {proc.returncode}\n"
            f"stderr:\n{proc.stderr}\nstdout:\n{proc.stdout[:500]}"
        )

    match = re.search(r'<pre id="result">([^<]+)</pre>', proc.stdout)
    if not match:
        raise SystemExit(
            f"failed to read measurement result from headless Chrome\n"
            f"stderr:\n{proc.stderr}\nstdout:\n{proc.stdout[:500]}"
        )
    return json.loads(html.unescape(match.group(1)))


def main() -> None:
    css = read_built_css()

    # 1. 지연 로딩 스켈레톤 CSS (#1279)
    for snippet in (
        "@keyframes appear-delayed",
        "animation: appear-delayed 150ms ease-out 200ms both",
    ):
        if snippet not in css:
            raise SystemExit(f"missing expected CSS snippet: {snippet}")

    # 2. OS별 기본 포인터가 달라(macOS=fine, Linux CI=coarse) 마우스·터치를 각각 명시적으로 검증한다.
    fine = run_chrome_measure(css, {"narrow320": 320, "wide640": 640}, POINTER_FINE)
    coarse = run_chrome_measure(css, {"touchProfile320": 320}, POINTER_COARSE)

    narrow = fine["narrow320"]
    assert narrow["pointerFine"] is True, f"expected pointer: fine: {narrow}"
    assert narrow["firstDisplay"] == "none", f"320px first should be hidden: {narrow}"
    assert narrow["lastDisplay"] == "none", f"320px last should be hidden: {narrow}"
    assert narrow["prevDisplay"] == "inline-flex", f"320px prev should be visible: {narrow}"
    assert narrow["minTouch"] >= 36, f"320px mouse target < 36px: {narrow}"
    assert narrow["navScrollWidth"] <= narrow["navClientWidth"], f"320px mouse nav overflow: {narrow}"
    assert not narrow["overflowLinks"], f"320px mouse links overflow nav: {narrow}"
    assert narrow["rows"] == 1, f"320px mouse should fit in 1 row: {narrow}"

    wide = fine["wide640"]
    assert wide["pointerFine"] is True, f"expected pointer: fine: {wide}"
    assert wide["firstDisplay"] == "inline-flex", f"640px first should be visible: {wide}"
    assert wide["lastDisplay"] == "inline-flex", f"640px last should be visible: {wide}"
    assert wide["navScrollWidth"] <= wide["navClientWidth"], f"640px nav overflow: {wide}"
    assert not wide["overflowLinks"], f"640px links overflow nav: {wide}"
    assert wide["rows"] == 1, f"640px profile 3-digit pagination should fit in 1 row: {wide}"

    touch = coarse["touchProfile320"]
    assert touch["pointerFine"] is False, f"expected pointer: coarse: {touch}"
    assert touch["firstDisplay"] == "none", f"320px touch first should be hidden: {touch}"
    assert touch["lastDisplay"] == "none", f"320px touch last should be hidden: {touch}"
    assert touch["minTouch"] >= 44, f"320px touch target < 44px: {touch}"
    assert touch["navScrollWidth"] <= touch["navClientWidth"], f"320px touch profile nav overflow: {touch}"
    assert not touch["overflowLinks"], f"320px touch profile links overflow nav: {touch}"
    assert touch["docScrollWidth"] <= 320, f"320px touch profile page overflow: {touch}"

    print("check_built_css OK:", json.dumps({"fine": fine, "coarse": coarse}, ensure_ascii=False))


if __name__ == "__main__":
    main()
