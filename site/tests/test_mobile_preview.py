"""Regression checks for the website's mobile preview image."""

import pathlib
import re
import unittest


SITE = pathlib.Path(__file__).resolve().parents[1]
CSS = SITE / "style.css"
HTML = SITE / "index.html"


def mobile_preview_rule():
    """Return the preview declarations inside the mobile breakpoint."""
    css = CSS.read_text(encoding="utf-8")
    match = re.search(r"@media\(max-width:720px\)\s*\{", css)
    if match is None:
        raise AssertionError("Mobile breakpoint is missing")
    start = match.end()
    depth = 1
    end = start
    while depth:
        if css[end] == "{":
            depth += 1
        elif css[end] == "}":
            depth -= 1
        end += 1
    mobile_css = css[start : end - 1]
    preview = re.search(r"#preview\s*\{([^}]*)\}", mobile_css)
    if preview is None:
        raise AssertionError("Mobile preview rule is missing")
    return dict(re.findall(r"([\w-]+)\s*:\s*([^;]+)", preview.group(1)))


class MobilePreviewTests(unittest.TestCase):
    def test_mobile_preview_keeps_entire_image_visible(self):
        declarations = mobile_preview_rule()
        self.assertEqual(declarations.get("height"), "auto")
        self.assertNotEqual(declarations.get("object-fit"), "cover")
        self.assertNotIn("object-position", declarations)

    def test_stylesheet_cache_key_updates_with_css_change(self):
        self.assertIn('href="style.css?v=7"', HTML.read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
