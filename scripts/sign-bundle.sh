#!/bin/bash
set -euo pipefail
bundle="${1:?Bundle path is required}"
options=(--force --sign "${CODE_SIGN_IDENTITY:--}")
if [[ -n "${CODE_SIGN_KEYCHAIN:-}" ]]; then
    options+=(--keychain "$CODE_SIGN_KEYCHAIN")
fi
# Sign real nested code from the inside out. Do not follow framework symlinks.
# A failed discovery must abort rather than leave nested code signed by someone else.
manifest="$(mktemp)"
trap 'rm -f "$manifest"' EXIT
python3 - "$bundle" > "$manifest" <<'PY'
import os
from pathlib import Path
import sys
root = Path(sys.argv[1])
if not root.is_dir() or root.is_symlink():
    raise SystemExit('Expected a real bundle directory')
magic = {bytes.fromhex(value) for value in
         ['feedface', 'cefaedfe', 'feedfacf', 'cffaedfe', 'cafebabe', 'bebafeca', 'cafebabf', 'bfbafeca']}
nested_code = []
for directory, _, files in os.walk(root, followlinks=False):
    path = Path(directory)
    for name in sorted(files):
        file = path / name
        if file.is_symlink():
            continue
        with file.open('rb') as stream:
            is_macho = stream.read(4) in magic
        if is_macho:
            nested_code.append((file, False))
    if path != root and not path.is_symlink() and path.suffix in {'.app', '.framework', '.xpc', '.appex', '.bundle', '.driver'}:
        nested_code.append((path, True))

# codesign can recognize a Mach-O as its enclosing bundle's main executable.
# A nested bundle at the same depth must already be sealed before that happens.
for path, _ in sorted(nested_code, key=lambda item: (-len(item[0].parts), not item[1], item[0])):
    sys.stdout.buffer.write(os.fsencode(path) + b'\0')
PY
while IFS= read -r -d '' nested; do
    codesign "${options[@]}" "$nested"
done < "$manifest"
codesign "${options[@]}" "$bundle"
