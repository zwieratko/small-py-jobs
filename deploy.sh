#!/bin/sh
set -eu

# Safe deployment script for small-py-jobs on OpenBSD
# Usage:
#   ./deploy.sh --diff  [user@host]   (default: read-only preview)
#   ./deploy.sh --apply [user@host]   (backup + atomic install + verify)
#
# Target host can be passed as an argument, via OPENBSD_HOST env var,
# or in an ignored local .deploy.env file (OPENBSD_HOST=user@openbsd-host.local).

REPO_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
MANIFEST="$REPO_DIR/files.txt"
SECRETS_FILE="$REPO_DIR/secrets.env"
CRONTAB_TEMPLATE="$REPO_DIR/crontab.template"

ACTION="diff"
SYNC_SECRETS=1
SYNC_CRON=1
HOST="${OPENBSD_HOST:-}"
REMOTE_BASE="${REMOTE_BASE:-}"

if [ -f "$REPO_DIR/.deploy.env" ]; then
    # shellcheck disable=SC1091
    . "$REPO_DIR/.deploy.env"
    if [ -z "$HOST" ]; then
        HOST="${OPENBSD_HOST:-}"
    fi
fi

usage() {
    cat <<'EOF'
Usage: ./deploy.sh [--diff|--apply] [--no-secrets] [--no-cron] [user@host]

Options:
  --diff        Read-only preview of file/permission/crontab diffs on OpenBSD (default)
  --apply       Back up changed files & crontab, install atomically, and verify
  --no-secrets  Skip syncing local secrets.env -> <REMOTE_BASE>/.env
  --no-cron     Skip checking/updating user crontab from crontab.template
  -h, --help    Show this help

Configuration order:
  1. CLI argument [user@host]
  2. OPENBSD_HOST / REMOTE_BASE environment variables
  3. Local ignored .deploy.env file (see .deploy.env.example)
EOF
}

CLI_HOST_SET=0
while [ $# -gt 0 ]; do
    case "$1" in
        --diff)
            ACTION="diff"
            shift
            ;;
        --apply)
            ACTION="apply"
            shift
            ;;
        --no-secrets)
            SYNC_SECRETS=0
            shift
            ;;
        --no-cron)
            SYNC_CRON=0
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        -*)
            echo "ERROR: Unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
        *)
            if [ "$CLI_HOST_SET" -eq 1 ]; then
                echo "ERROR: Unexpected extra argument: $1" >&2
                exit 2
            fi
            HOST="$1"
            CLI_HOST_SET=1
            shift
            ;;
    esac
done

if [ -z "$HOST" ]; then
    echo "ERROR: Target host not specified." >&2
    usage >&2
    exit 2
fi

if [ ! -f "$MANIFEST" ]; then
    echo "ERROR: Manifest not found: $MANIFEST" >&2
    exit 1
fi

if [ "$SYNC_SECRETS" -eq 1 ] && [ ! -f "$SECRETS_FILE" ]; then
    echo "ERROR: Local secrets file not found: $SECRETS_FILE" >&2
    echo "       Copy config.example.env to secrets.env (chmod 600) or pass --no-secrets." >&2
    exit 1
fi

if [ "$SYNC_CRON" -eq 1 ] && [ ! -f "$CRONTAB_TEMPLATE" ]; then
    echo "ERROR: Crontab template not found: $CRONTAB_TEMPLATE" >&2
    exit 1
fi

echo "==> Local pre-flight checks ($ACTION -> $HOST)"
umask 077
TMPDIR_LOCAL="$(mktemp -d "${TMPDIR:-/tmp}/small_py_jobs_deploy.XXXXXX")"
trap 'rm -rf "$TMPDIR_LOCAL"' EXIT INT TERM

STAGE="$TMPDIR_LOCAL/stage"
mkdir -p "$STAGE/files"
: > "$STAGE/manifest.txt"

COUNT=0
while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
        ""|\#*) continue ;;
    esac
    # shellcheck disable=SC2086
    set -- $line
    if [ $# -ne 3 ]; then
        echo "ERROR: Invalid manifest line (expected 3 fields: mode src rel_dest): $line" >&2
        exit 1
    fi
    mode="$1"
    src="$2"
    rel_dest="$3"

    case "$mode" in
        [0-7][0-7][0-7]|[0-7][0-7][0-7][0-7]) ;;
        *)
            echo "ERROR: Invalid mode '$mode' in manifest for $src" >&2
            exit 1
            ;;
    esac
    case "$rel_dest" in
        /*|*..*|*.log|*.log.gz|*.env|.env)
            echo "ERROR: Refusing unsafe/protected relative destination: $rel_dest" >&2
            exit 1
            ;;
    esac

    src_abs="$REPO_DIR/$src"
    if [ ! -f "$src_abs" ]; then
        echo "ERROR: Source file missing: $src" >&2
        exit 1
    fi

    # Local syntax checks
    case "$src" in
        *.py)
            if command -v python3 >/dev/null 2>&1; then
                python3 -c 'import sys; src=sys.argv[1]; compile(open(src, "rb").read(), src, "exec")' "$src_abs"
            fi
            ;;
        *.sh)
            sh -n "$src_abs"
            ;;
        *)
            first_line="$(head -n 1 "$src_abs" || true)"
            case "$first_line" in
                "#!/bin/sh"*)
                    sh -n "$src_abs"
                    ;;
            esac
            ;;
    esac

    mkdir -p "$STAGE/files/$(dirname "$src")"
    cp "$src_abs" "$STAGE/files/$src"
    printf '%s %s %s\n' "$mode" "$src" "$rel_dest" >> "$STAGE/manifest.txt"
    COUNT=$((COUNT + 1))
done < "$MANIFEST"

if [ "$COUNT" -eq 0 ]; then
    echo "ERROR: Manifest has no entries." >&2
    exit 1
fi
echo "    Validated $COUNT file(s) locally."

if [ "$SYNC_SECRETS" -eq 1 ]; then
    cp "$SECRETS_FILE" "$STAGE/secrets.env"
    chmod 0600 "$STAGE/secrets.env"
    echo "    Staged local secrets.env (will install as 0600 .env)."
fi

if [ "$SYNC_CRON" -eq 1 ]; then
    cp "$CRONTAB_TEMPLATE" "$STAGE/crontab.template"
    echo "    Staged crontab.template."
fi

cat <<'REMOTE_EOF' > "$STAGE/_remote.sh"
#!/bin/sh
set -eu

ACTION="$1"
WORK="$2"
REMOTE_BASE_ARG="$3"
SYNC_SECRETS="$4"
SYNC_CRON="$5"

if [ -n "$REMOTE_BASE_ARG" ]; then
    REMOTE_BASE="$REMOTE_BASE_ARG"
else
    REMOTE_BASE="$HOME/scripts"
fi

case "$REMOTE_BASE" in
    /*) ;;
    *)
        echo "ERROR: REMOTE_BASE must be an absolute path: $REMOTE_BASE" >&2
        exit 1
        ;;
esac
case "$REMOTE_BASE" in
    *..*|/|/etc*|/usr*|/var*|/bin*|/sbin*)
        echo "ERROR: Refusing unsafe REMOTE_BASE: $REMOTE_BASE" >&2
        exit 1
        ;;
esac

MANIFEST="$WORK/manifest.txt"
BACKUP_BASE="$HOME/.local/backups/small-py-jobs"
BACKUP_DIR=""
TS="$(date '+%Y%m%d-%H%M%S')"
CHANGED=0
UNCHANGED=0

PYTHON_BIN="/usr/local/bin/python3"
if [ ! -x "$PYTHON_BIN" ]; then
    PYTHON_BIN="$(command -v python3)"
fi

if [ -x /bin/sha256 ]; then
    SHA256_BIN="/bin/sha256"
elif [ -x /sbin/sha256 ]; then
    SHA256_BIN="/sbin/sha256"
else
    SHA256_BIN="$(command -v sha256)"
fi

sha256_of() {
    "$SHA256_BIN" -q "$1"
}

norm_mode() {
    m="$1"
    while [ "${#m}" -gt 3 ] && [ "${m#0}" != "$m" ]; do
        m="${m#0}"
    done
    printf '%s' "$m"
}

ensure_backup_dir() {
    if [ -z "$BACKUP_DIR" ]; then
        mkdir -p "$BACKUP_BASE"
        chmod 0700 "$BACKUP_BASE"
        BACKUP_DIR="$BACKUP_BASE/$TS"
        mkdir -p "$BACKUP_DIR"
        chmod 0700 "$BACKUP_DIR"
    fi
}

echo "==> Remote pre-flight check on $(hostname) (target: $REMOTE_BASE, mode: $ACTION)"

# Compile-check all Python and shell files with OpenBSD's binaries BEFORE touching live files
while IFS=' ' read -r mode src rel_dest; do
    staged="$WORK/files/$src"
    case "$src" in
        *.py)
            "$PYTHON_BIN" -c 'import sys; src=sys.argv[1]; compile(open(src, "rb").read(), src, "exec")' "$staged"
            ;;
        *.sh)
            /bin/sh -n "$staged"
            ;;
        *)
            first_line="$(head -n 1 "$staged" || true)"
            case "$first_line" in
                "#!/bin/sh"*)
                    /bin/sh -n "$staged"
                    ;;
            esac
            ;;
    esac
done < "$MANIFEST"
echo "    Remote syntax checks passed ($("$PYTHON_BIN" --version 2>&1))."

process_file() {
    mode="$1"
    staged="$2"
    dest="$3"
    is_secret="$4"

    want_mode="$(norm_mode "$mode")"
    src_hash="$(sha256_of "$staged")"

    need_content=0
    need_meta=0
    exists=0
    cur_mode=""

    if [ -f "$dest" ]; then
        exists=1
        dst_hash="$(sha256_of "$dest")"
        cur_mode="$(stat -f '%Lp' "$dest")"
        if [ "$src_hash" != "$dst_hash" ]; then
            need_content=1
        fi
        if [ "$cur_mode" != "$want_mode" ]; then
            need_meta=1
        fi
    else
        need_content=1
        need_meta=1
    fi

    if [ "$need_content" -eq 0 ] && [ "$need_meta" -eq 0 ]; then
        echo "  [OK]      $dest ($want_mode)"
        UNCHANGED=$((UNCHANGED + 1))
        return 0
    fi

    CHANGED=$((CHANGED + 1))

    if [ "$ACTION" = "diff" ]; then
        if [ "$exists" -eq 0 ]; then
            if [ "$is_secret" -eq 1 ]; then
                echo "  [NEW]     $dest ($want_mode, secret content hidden)"
            else
                echo "  [NEW]     $dest ($want_mode)"
            fi
        else
            if [ "$need_content" -eq 1 ]; then
                if [ "$is_secret" -eq 1 ]; then
                    echo "  [CHANGED] $dest (secret content hidden)"
                else
                    echo "  [CHANGED] $dest"
                    diff -u "$dest" "$staged" || true
                fi
            fi
            if [ "$need_meta" -eq 1 ]; then
                echo "  [META]    $dest: $cur_mode -> $want_mode"
            fi
        fi
        return 0
    fi

    # --apply path
    if [ "$exists" -eq 1 ]; then
        ensure_backup_dir
        bdest="$BACKUP_DIR$dest"
        mkdir -p "$(dirname "$bdest")"
        cp -p "$dest" "$bdest"
    fi

    mkdir -p "$(dirname "$dest")"
    tmpdest="${dest}.deploynew.$$"
    install -m "$mode" "$staged" "$tmpdest"
    mv -f "$tmpdest" "$dest"

    # Verify installed file
    new_hash="$(sha256_of "$dest")"
    new_mode="$(stat -f '%Lp' "$dest")"
    if [ "$new_hash" != "$src_hash" ] || [ "$new_mode" != "$want_mode" ]; then
        echo "ERROR: Verification failed for $dest!" >&2
        exit 1
    fi

    if [ "$exists" -eq 0 ]; then
        echo "  [ADDED]   $dest ($want_mode)"
    else
        echo "  [UPDATED] $dest ($want_mode)"
    fi
}

if [ "$SYNC_SECRETS" -eq 1 ]; then
    process_file "0600" "$WORK/secrets.env" "$REMOTE_BASE/.env" 1
fi

while IFS=' ' read -r mode src rel_dest; do
    process_file "$mode" "$WORK/files/$src" "$REMOTE_BASE/$rel_dest" 0
done < "$MANIFEST"

if [ "$SYNC_CRON" -eq 1 ]; then
    sed "s|{{REMOTE_BASE}}|$REMOTE_BASE|g" "$WORK/crontab.template" > "$WORK/crontab.want"
    crontab -l > "$WORK/crontab.cur" 2>/dev/null || : > "$WORK/crontab.cur"

    cur_cron_hash="$(sha256_of "$WORK/crontab.cur")"
    want_cron_hash="$(sha256_of "$WORK/crontab.want")"

    if [ "$cur_cron_hash" = "$want_cron_hash" ]; then
        echo "  [OK]      crontab"
        UNCHANGED=$((UNCHANGED + 1))
    else
        CHANGED=$((CHANGED + 1))
        if [ "$ACTION" = "diff" ]; then
            echo "  [CHANGED] crontab"
            diff -u "$WORK/crontab.cur" "$WORK/crontab.want" || true
        else
            ensure_backup_dir
            cp "$WORK/crontab.cur" "$BACKUP_DIR/crontab.bak"
            chmod 0600 "$BACKUP_DIR/crontab.bak"
            crontab "$WORK/crontab.want"
            crontab -l > "$WORK/crontab.verify"
            if [ "$(sha256_of "$WORK/crontab.verify")" != "$want_cron_hash" ]; then
                echo "ERROR: Crontab verification failed!" >&2
                exit 1
            fi
            echo "  [UPDATED] crontab"
        fi
    fi
fi

if [ "$ACTION" = "apply" ]; then
    if [ -n "$BACKUP_DIR" ]; then
        echo "==> Backup saved to: $BACKUP_DIR"
    fi
    echo "==> Deploy complete: $CHANGED updated, $UNCHANGED unchanged."
else
    echo "==> Dry-run complete: $CHANGED pending change(s), $UNCHANGED unchanged. No files modified."
fi
REMOTE_EOF
chmod 0700 "$STAGE/_remote.sh"

RUN_ID="$$.$(date '+%s')"
REMOTE_TAR="/tmp/small_py_jobs_deploy_${RUN_ID}.tgz"
REMOTE_BOOT="/tmp/small_py_jobs_deploy_${RUN_ID}.sh"

cat <<BOOT_EOF > "$TMPDIR_LOCAL/_boot.sh"
#!/bin/sh
set -eu
umask 077
WORK="\$(mktemp -d /tmp/small_py_jobs_work.XXXXXX)"
cleanup() {
    rm -rf "\$WORK" "$REMOTE_TAR" "$REMOTE_BOOT"
}
trap cleanup EXIT INT TERM
tar -xzf "$REMOTE_TAR" -C "\$WORK"
rm -f "$REMOTE_TAR"
/bin/sh "\$WORK/_remote.sh" "$ACTION" "\$WORK" "$REMOTE_BASE" "$SYNC_SECRETS" "$SYNC_CRON"
BOOT_EOF

COPYFILE_DISABLE=1 tar -czf "$TMPDIR_LOCAL/bundle.tgz" -C "$STAGE" .
chmod 0600 "$TMPDIR_LOCAL/bundle.tgz" "$TMPDIR_LOCAL/_boot.sh"

echo "==> Uploading staging bundle to $HOST..."
scp -qp "$TMPDIR_LOCAL/bundle.tgz" "$HOST:$REMOTE_TAR"
scp -qp "$TMPDIR_LOCAL/_boot.sh" "$HOST:$REMOTE_BOOT"

echo "==> Running remote $ACTION..."
ssh "$HOST" /bin/sh "$REMOTE_BOOT"
