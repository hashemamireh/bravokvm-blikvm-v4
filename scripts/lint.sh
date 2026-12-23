#!/bin/bash
# Quick checks of everything that is code, without building: shell scripts
# (shellcheck), Python (does it parse), package recipes (bash -n) and the
# GitHub workflows (actionlint). CI runs this on every pull request.
#
#   scripts/lint.sh        needs shellcheck, actionlint and python3
set -euo pipefail
cd "$(dirname "$0")/.."
for tool in shellcheck actionlint python3; do
	command -v "$tool" >/dev/null || { echo "$tool is not installed" >&2; exit 2; }
done
shell=() python=() recipes=()
while IFS= read -r f; do
	[ -f "$f" ] || continue
	case $f in
		packages/*/PKGBUILD|*.install) recipes+=("$f"); continue ;;
		scripts/versions.env) recipes+=("$f"); continue ;;
	esac
	first=$(head -c 80 "$f" | head -1 | tr -d '\0')
	case $first in
		'#!'*python*) python+=("$f") ;;
		'#!'*/sh*|'#!'*bash*) shell+=("$f") ;;
	esac
done < <(git ls-files --cached --others --exclude-standard)
fails=0
# Warnings and errors, except: X= Y= on one line, ls in pipes, and variables
# that a sourced file (common.sh, a PKGBUILD) sets or uses.
shellcheck -S warning -e SC1007,SC2010,SC2011,SC2034,SC2154 "${shell[@]}" || fails=1
shellcheck -S warning -s bash -e SC1007,SC2010,SC2034 scripts/common.sh || fails=1
for f in "${recipes[@]}"; do bash -n "$f" || fails=1; done
python3 - "${python[@]}" <<'PY' || fails=1
import ast, sys
bad = 0
for path in sys.argv[1:]:
    try:
        ast.parse(open(path, encoding="utf-8").read(), path)
    except SyntaxError as err:
        print(f"{path}:{err.lineno}: {err.msg}")
        bad = 1
sys.exit(bad)
PY
actionlint || fails=1
echo "${#shell[@]} shell scripts, ${#python[@]} Python files, ${#recipes[@]} recipes, $(find .github/workflows -name '*.yml' | wc -l | tr -d ' ') workflows checked"
[ "$fails" = 0 ] || { echo "problems found, see above" >&2; exit 1; }
