"""Check production AskCore coverage, excluding test sources and the uninstrumented UI."""
import json
import sys
from pathlib import Path

report_path = sys.argv[1] if len(sys.argv) > 1 else sys.stdin.read().strip()
report = json.loads(Path(report_path).read_text(encoding="utf-8"))
files = [file for data in report["data"] for file in data["files"]
         if "/Sources/AskCore/" in file["filename"]]
if not files:
    raise SystemExit("AskCore coverage is missing")
failed = False
for metric in ("lines", "functions"):
    total = sum(file["summary"][metric]["count"] for file in files)
    covered = sum(file["summary"][metric]["covered"] for file in files)
    percent = 100 * covered / total if total else 0
    print(f"AskCore {metric}: {covered}/{total} ({percent:.2f}%)")
    failed = failed or percent < 80
raise SystemExit(1 if failed else 0)
