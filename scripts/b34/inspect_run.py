"""Compact synthetic test evidence. No artifact upload."""
import base64
import hashlib
import json
from pathlib import Path

root = Path("build/b25")
found = list(root.glob("*/*/verdict.json"))
for verdict in sorted(found):
    data = json.loads(verdict.read_bytes())
    print("RESULT34", verdict.parent.name, json.dumps(data, ensure_ascii=False, separators=(",",":")))
    for image in sorted((verdict.parent / "attachments").glob("*.png")):
        print("SHOT34", verdict.parent.name, image.name, hashlib.sha256(image.read_bytes()).hexdigest())
    for snapshot in sorted((verdict.parent / "evidence").glob("*/snapshot*.json")):
        print("SNAP34", verdict.parent.name, snapshot.name, hashlib.sha256(snapshot.read_bytes()).hexdigest())
for path in root.glob("*/vcf/*"):
    if path.name in ("manifest.json", "shared.vcf"):
        print("SHARE34", path.name, base64.b64encode(path.read_bytes()).decode("ascii"))
if not found:
    raise SystemExit("no verdicts")
