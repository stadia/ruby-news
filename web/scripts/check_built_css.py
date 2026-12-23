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
import sys
import tempfile
from pathlib import Path

WEB_DIR = Path(__file__).resolve().parent.parent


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


def extract_pagination_classes() -> tuple[str, str, str, str]:
    src = (WEB_DIR / "src" / "components" / "pagination.rs").read_text(encoding="utf-8")
    item_base = re.search(r'const ITEM_BASE: &str = "([^"]+)";', src)
    nav_cls = re.search(r'<nav[^>]*class="([^"]+)"', src)
    ul_cls = re.search(r'<ul[^>]*class="([^"]+)"', src)
    ellipsis_cls = re.search(r'<span aria-hidden="true" class="([^"]+)"', src)
    if not (item_base and nav_cls and ul_cls and ellipsis_cls):
        raise SystemExit("failed to extract classes from src/components/pagination.rs")
    return item_base.group(1), nav_cls.group(1), ul_cls.group(1), ellipsis_cls.group(1)


def build_pagination_markup(
    item_cls: str, nav_cls: str, ul_cls: str, ellipsis_cls: str
) -> str:
    ellipsis = f'<li><span aria-hidden="true" class="{ellipsis_cls}">…</span></li>'
    return f"""
    <main class="px-4">
      <div class="max-w-2xl mx-auto py-12 px-4 sm:px-6">
        <div class="pagy mt-auto">
          <nav class="{nav_cls}">
            <ul class="{ul_cls}">
              <li><a href="#1" data-role="first" class="{item_cls} max-sm:hidden">처음</a></li>
              <li><a href="#99" data-role="prev" class="{item_cls}">&lt;</a></li>
              {ellipsis}
              <li><a href="#99" data-role="page" class="{item_cls}">99</a></li>
              <li><a href="#100" data-role="page" aria-current="page" class="{item_cls}">100</a></li>
              <li><a href="#101" data-role="page" class="{item_cls}">101</a></li>
              {ellipsis}
              <li><a href="#101" data-role="next" class="{item_cls}">&gt;</a></li>
              <li><a href="#200" data-role="last" class="{item_cls} max-sm:hidden">마지막</a></li>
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


def run_browser_checks(css: str) -> dict:
    item_base, nav_cls, ul_cls, ellipsis_cls = extract_pagination_classes()
    # headless Chrome은 기본 pointer: fine이라 터치 환경(44px 최소 너비)을 함께 검증한다.
    touch_item = re.sub(r"\bpointer-fine:\S+", "", item_base).strip()

    narrow_doc = html.escape(
        build_iframe_srcdoc(css, build_pagination_markup(item_base, nav_cls, ul_cls, ellipsis_cls)),
        quote=True,
    )
    wide_doc = narrow_doc
    touch_profile_doc = html.escape(
        build_iframe_srcdoc(css, build_pagination_markup(touch_item, nav_cls, ul_cls, ellipsis_cls)),
        quote=True,
    )

    page_html = f"""<!doctype html>
<html>
<head><meta charset="utf-8"></head>
<body>
  <iframe id="narrow" style="width:320px;height:400px;border:0" srcdoc="{narrow_doc}"></iframe>
  <iframe id="wide" style="width:640px;height:400px;border:0" srcdoc="{wide_doc}"></iframe>
  <iframe id="touch" style="width:320px;height:400px;border:0" srcdoc="{touch_profile_doc}"></iframe>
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
        return {{
          firstDisplay: win.getComputedStyle(byRole("first")).display,
          lastDisplay: win.getComputedStyle(byRole("last")).display,
          prevDisplay: win.getComputedStyle(byRole("prev")).display,
          navScrollWidth: nav.scrollWidth,
          navClientWidth: nav.clientWidth,
          docScrollWidth: doc.documentElement.scrollWidth,
          overflowLinks,
          minTouch,
        }};
      }}
      const out = {{
        narrow: measure("narrow"),
        wide: measure("wide"),
        touchProfile320: measure("touch"),
      }};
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
                "--dump-dom",
                f"file://{tmp_path}",
            ],
            check=True,
            capture_output=True,
            text=True,
        )
    finally:
        os.unlink(tmp_path)

    match = re.search(r'<pre id="result">([^<]+)</pre>', proc.stdout)
    if not match:
        raise SystemExit(f"failed to read measurement result from headless Chrome:\n{proc.stdout[:500]}")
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

    # 2. 빌드된 CSS 실제 브라우저 표시 상태 및 320px 프로필 너비 검증
    res = run_browser_checks(css)

    narrow = res["narrow"]
    assert narrow["firstDisplay"] == "none", f"320px first should be hidden: {narrow}"
    assert narrow["lastDisplay"] == "none", f"320px last should be hidden: {narrow}"
    assert narrow["prevDisplay"] == "inline-flex", f"320px prev should be visible: {narrow}"

    wide = res["wide"]
    assert wide["firstDisplay"] == "inline-flex", f"640px first should be visible: {wide}"
    assert wide["lastDisplay"] == "inline-flex", f"640px last should be visible: {wide}"
    assert wide["navScrollWidth"] <= wide["navClientWidth"], f"640px nav overflow: {wide}"

    touch = res["touchProfile320"]
    assert touch["firstDisplay"] == "none", f"320px touch first should be hidden: {touch}"
    assert touch["lastDisplay"] == "none", f"320px touch last should be hidden: {touch}"
    assert touch["minTouch"] >= 44, f"320px touch target < 44px: {touch}"
    assert touch["navScrollWidth"] <= touch["navClientWidth"], f"320px touch profile nav overflow: {touch}"
    assert not touch["overflowLinks"], f"320px touch profile links overflow nav: {touch}"
    assert touch["docScrollWidth"] <= 320, f"320px touch profile page overflow: {touch}"

    print("check_built_css OK:", json.dumps(res, ensure_ascii=False))


if __name__ == "__main__":
    main()
