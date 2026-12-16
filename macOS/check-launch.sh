#!/bin/bash
# Reject incompatible signatures before invoking dyld on the release executable.
set -euo pipefail
app=${1:?Pass a signed application}
team() { codesign -dv "$1" 2>&1 | sed -n 's/^TeamIdentifier=//p'; }
owner=$(team "$app")
if [[ -z "$owner" || "$owner" == 'not set' || "$owner" != "$(team "$app/Contents/Frameworks/Sparkle.framework")" ]]; then
    echo "Application and Sparkle require the same signing team." >&2
    exit 1
fi
python3 - "$app/Contents/MacOS/MahasibiMac" <<'PY'
import mmap, subprocess, sys
# Older builds ignore the argument and open the real workspace.
with open(sys.argv[1], 'rb') as executable, mmap.mmap(executable.fileno(), 0, access=mmap.ACCESS_READ) as data:
    if data.find(b"--check-release-launch") < 0:
        sys.exit("Application lacks the release launch probe")
result = subprocess.run([sys.argv[1], "--check-release-launch"], stdout=subprocess.PIPE, timeout=20, check=True)
if result.stdout.strip() != b"MahasibiMac-launch-ok":
    sys.exit("Missing release launch confirmation")
PY
