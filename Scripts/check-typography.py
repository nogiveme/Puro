"""Enforce Puro's semantic typography API in application Swift sources."""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
RULES = (
    (r"\.\s*(?:font|fontWeight|fontDesign|bold)\s*\(", "Use appFont or appNumber, or appSymbol for an Image."),
    (r"\b(?:Font|UIFont)\s*[.(]", "Define font styles in DesignSystem/Typography.swift."),
    (r"\.\s*(?:appFont|appNumber)\s*\(\s*\d", "Use a named style instead of a point size."),
    (r"\.\s*environment\s*\(\s*\\\.(?:font|dynamicTypeSize)\b", "Do not override the app typography environment."),
    (r"\.\s*dynamicTypeSize\s*\(", "Only ContentView may apply the font size setting."),
)


def violations(path, source):
    if path == "DesignSystem/Typography.swift":
        return
    for pattern, message in RULES:
        for match in re.finditer(pattern, source):
            if path == "ContentView.swift" and match.group().startswith(".dynamicTypeSize"):
                continue
            line = source.count("\n", 0, match.start()) + 1
            yield f"Puro/{path}:{line}: error: {message}"


if __name__ == "__main__":
    app = ROOT / "Puro"
    issues = []
    files = sorted(app.rglob("*.swift"))
    for file in files:
        issues.extend(violations(file.relative_to(app).as_posix(), file.read_text(encoding="utf-8")))
    if issues:
        print("\n".join(issues), file=sys.stderr)
        sys.exit(1)
    print(f"Typography check passed ({len(files)} Swift files).")
