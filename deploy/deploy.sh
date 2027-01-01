#!/usr/bin/env bash
#
# QuizOnline — backend update, run as `quizonline` (no sudo) by .github/workflows/deploy.yml,
# or by hand:  sudo -u quizonline bash /srv/quizonline/QuizOnline/deploy/deploy.sh [SHA]
#
# Root does everything else in the workflow: units, nginx, frontend bundle, restart.
set -euo pipefail
umask 027   # folders 750, files 640

REPO_DIR=/srv/quizonline/QuizOnline
BACKEND_DIR="$REPO_DIR/quizonline-server"
VENV="$BACKEND_DIR/.venv"
PYTHON="$VENV/bin/python"
PIP="$VENV/bin/pip"

# The CI passes the SHA that root checked is on main; a manual run follows main.
TARGET="${1:-origin/main}"
cd "$REPO_DIR"
git fetch --quiet origin main
git cat-file -e "$TARGET^{commit}"
git reset --hard --quiet "$TARGET"

# The venv must run on $BASE_PY (deadsnakes python3.14, root-owned in /usr/bin).
# A venv on another version is rebuilt at its final path — never built
# elsewhere and moved, since console-script shebangs (.venv/bin/gunicorn,
# .venv/bin/celery, used by the units) hard-code the venv path. The old one is
# kept as .venv.prev and put back if the rebuild fails. ($PYTHON is already the
# venv interpreter below, hence the different name.)
BASE_PY=/usr/bin/python3.14
PY_WANT="$("$BASE_PY" -c 'import sys; print("%d.%d" % sys.version_info[:2])')"
PY_HAVE="$("$VENV/bin/python" -c 'import sys; print("%d.%d" % sys.version_info[:2])' 2>/dev/null || echo none)"
if [ "$PY_HAVE" != "$PY_WANT" ]; then
  echo "  Rebuilding the venv: Python $PY_HAVE -> $PY_WANT..."
  rm -rf "$VENV.prev"
  if [ -e "$VENV" ]; then mv "$VENV" "$VENV.prev"; fi
  if ! { "$BASE_PY" -m venv "$VENV"          && "$PIP" install --quiet --require-hashes --no-deps -r "$BACKEND_DIR/requirements.txt"          && "$PIP" check; }; then
    echo "ERROR: venv rebuild failed; restoring the previous venv." >&2
    rm -rf "$VENV"
    if [ -e "$VENV.prev" ]; then mv "$VENV.prev" "$VENV"; fi
    exit 1
  fi
fi

# requirements.txt is a hash-pinned lock (uv pip compile from requirements.in),
# the exact set CI tested. A plain `pip install -r` of version ranges never
# upgraded what was already installed, so prod silently missed patch/security
# releases. --require-hashes refuses anything not in the lock, --no-deps refuses
# to resolve anything missing from it, and pip check fails on an incoherent set.
"$PIP" install -q --require-hashes --no-deps -r "$BACKEND_DIR/requirements.txt"
"$PIP" check
cd "$BACKEND_DIR"

# Load the SSM-fetched env (DJANGO_ENV=prod, SECRET_KEY, DB_*, …) so manage.py
# runs against the SAME prod settings + PostgreSQL as the gunicorn unit. systemd
# injects this via EnvironmentFile for the services, but a manual command does
# NOT get it. Without it, DJANGO_ENV is unset -> config.settings falls back to
# the dev/sqlite base settings and migrate/collectstatic silently target a stray
# local db.sqlite3 instead of prod PostgreSQL. Parse literally (key=value), NOT
# `source` — values may contain shell-special chars (mirrors systemd parsing).
ENV_FILE="/run/quizonline/.env"
if [ -f "$ENV_FILE" ]; then
    echo "Loading env from $ENV_FILE..."
    while IFS='=' read -r _k _v || [ -n "$_k" ]; do
        case "$_k" in ''|\#*) continue ;; esac
        export "$_k=$_v"
    done < "$ENV_FILE"
    unset _k _v
else
    echo "WARNING: $ENV_FILE missing — migrate/collectstatic may hit dev/sqlite settings." >&2
fi

"$PYTHON" manage.py migrate --noinput
"$PYTHON" manage.py collectstatic --noinput
# Compile gettext catalogs (FR/EN/NL/IT/ES) committed under quizonline-server/locale/.
# The .po sources are tracked, the .mo binaries are gitignored, so every deploy
# regenerates them. Requires GNU gettext (msgfmt) — installed alongside the
# other apt packages in deploy/README.md bootstrap.
"$PYTHON" manage.py compilemessages

# pip writes its scripts 755: back to 750/640 (OPERATIONS.md §3.1).
chmod -R g-w,o-rwx "$REPO_DIR"

echo "=== Code ready: $(git rev-parse --short HEAD) ==="
