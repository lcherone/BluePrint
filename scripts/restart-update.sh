#!/bin/bash
# Run the already bundled installer after Blueprint exits, then reopen the installed or restored app.
set -euo pipefail
umask 077
[[ $# -eq 6 ]] || exit 2
pid="$1"
source_app="$2"
destination="$3"
expected_hash="$4"
log="$5"
result="$6"
installer="$(dirname "$0")/install.sh"
[[ ! -L "$log" && ! -L "$result" ]] || exit 1
exec >"$log" 2>&1
for ((attempt=0; attempt<120; attempt++)); do
    if ! kill -0 "$pid" 2>/dev/null; then break; fi
    sleep 0.25
done
if kill -0 "$pid" 2>/dev/null; then
    echo 'Blueprint did not exit before the update deadline.' > "$result"
    exit 1
fi
if BLUEPRINT_INSTALL_EXPECTED_CDHASH="$expected_hash" /bin/bash "$installer" --source "$source_app" "$destination"; then
    echo 'Blueprint local update installed.' > "$result"
else
    status=$?
    if [[ "$status" -eq 75 ]]; then
        echo 'Local update failed because Blueprint reopened before installation was complete. The previous version is still installed. Choose Check for local Blueprint update again, then wait for Blueprint to reopen on its own.' > "$result"
    else
        echo "Local update failed. The previous app was retained where possible. Details: $log" > "$result"
    fi
fi
if [[ -d "$destination" ]]; then /usr/bin/open -a "$destination"; fi
