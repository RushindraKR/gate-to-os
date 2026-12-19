#!/usr/bin/env python3
"""build_report.py -- report.md -> self-contained HTML (pandoc) -> PDF (headless Chrome)."""
import os
import shutil
import subprocess

HERE = os.path.dirname(os.path.abspath(__file__))
html = os.path.join(HERE, "kite_gate_to_os_report.html")
pdf = os.path.join(HERE, "kite_gate_to_os_report.pdf")
subprocess.run(["pandoc", "report.md", "-s", "--toc", "--toc-depth=2", "--embed-resources",
                "--css", "report.css", "--metadata", "lang=en", "-o", html], cwd=HERE, check=True)
chrome = shutil.which("google-chrome") or shutil.which("chromium") or shutil.which("chromium-browser")
subprocess.run([chrome, "--headless=new", "--no-sandbox", "--disable-gpu", "--no-pdf-header-footer",
                f"--print-to-pdf={pdf}", "file://" + html], check=True,
               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
print(f"wrote {os.path.relpath(pdf)} and {os.path.relpath(html)}")
