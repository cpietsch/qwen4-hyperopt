#!/usr/bin/env bash
# Run the patched llama.cpp on a Linux A100 with safe defaults.
#
# The server listens on 127.0.0.1 only and always requires an API key. To use it from another
# machine, tunnel it:  ssh -L 8080:127.0.0.1:8080 <this host>
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="${WORK_DIR:-$ROOT_DIR}"
BIN_DIR="${BIN_DIR:-$WORK_DIR/llama.cpp/build/bin}"
MODEL_DIR="${MODEL_DIR:-$WORK_DIR/models}"
MODEL="${MODEL:-}"
CHOICE=qwen
DRAFTER="${DRAFTER:-}"
KEY_FILE="${KEY_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/qwen4/api_key}"
CTX=32768
PORT=8080

usage() {
    cat <<EOF
Usage: $(basename "$0") cli|server [options] [-- extra llama.cpp options]

  cli               Interactive chat; opens no network port
  server            OpenAI-compatible API on http://127.0.0.1:$PORT/v1

  --ctx <n>         Context size in tokens (default: $CTX)
  --port <n>        Server port (default: $PORT)
  --cyber           Use the Cyber model instead of normal Qwen
  --model <file>    Use another model GGUF (for a split model, its first file)
  --drafter <file>  Optional DFlash2 draft model GGUF, for higher speed. Only use one you trust.
  -h, --help        Show this help
EOF
}
die() { echo "ERROR: $*" >&2; exit 1; }

[ $# -gt 0 ] || { usage; exit 1; }
MODE="$1"; shift
case "$MODE" in
    cli|server) ;;
    -h|--help)  usage; exit 0 ;;
    *)          usage >&2; die "unknown mode: $MODE" ;;
esac
EXTRA=()
while [ $# -gt 0 ]; do
    case "$1" in
        --ctx|--port|--model|--drafter)
            [ $# -ge 2 ] || die "$1 needs a value"
            case "$1" in
                --ctx)     CTX="$2" ;;
                --port)    PORT="$2" ;;
                --model)   MODEL="$2" ;;
                --drafter) DRAFTER="$2" ;;
            esac
            shift 2 ;;
        --cyber)   CHOICE=cyber; shift ;;
        -h|--help) usage; exit 0 ;;
        --)        shift; EXTRA=("$@"); break ;;
        *)         die "unknown option: $1 (put llama.cpp options after --)" ;;
    esac
done

SETUP_HINT="./scripts/colab_a100_setup.sh"
if [ "$CHOICE" = cyber ]; then SETUP_HINT="$SETUP_HINT --cyber"; fi
if [ -z "$MODEL" ]; then
    # shellcheck source=scripts/a100_models.sh
    source "$ROOT_DIR/scripts/a100_models.sh"
    select_model "$CHOICE"
    for entry in "${MODEL_FILES[@]}"; do
        [ -f "$MODEL_DIR/${entry%% *}" ] || die "model file missing: $MODEL_DIR/${entry%% *}. Run $SETUP_HINT first."
    done
    MODEL="$MODEL_DIR/${MODEL_FILES[0]%% *}"
fi

# llama.cpp takes the last value it sees, so these would silently undo the settings below.
for a in ${EXTRA[@]+"${EXTRA[@]}"}; do
    case "$a" in
        --host*|--port*|--cors-*|--api-key*|--tools*|--allow-unauthenticated-tools|--agent|-ag|--mcp-*|--ui-mcp-*|--webui-mcp-*)
            die "$a is not allowed here because it changes the server's security settings. Run llama-server directly if you need it." ;;
    esac
done

[ -x "$BIN_DIR/llama-$MODE" ] || die "$BIN_DIR/llama-$MODE not found. Run ./scripts/colab_a100_setup.sh first."
[ -f "$MODEL" ] || die "model not found: $MODEL"
[ -z "$DRAFTER" ] || [ -f "$DRAFTER" ] || die "draft model not found: $DRAFTER"

# Drop inherited settings that could add tools, listeners or control endpoints.
for v in $(compgen -e | grep -E '^(LLAMA_ARG_|LLAMA_STEERING_|LLAMA_TELEMETRY_|LLAMA_DRAFT_LORA_HTTP$|AIP_)' || true); do
    echo "Ignoring environment variable $v" >&2
    unset "$v"
done
export LLAMA_QSA_IDX_TYPE="${LLAMA_QSA_IDX_TYPE:-q8_0}"

ARGS=(-m "$MODEL" -ngl 99 -fa on -c "$CTX" -ctk q8_0 -ctv q8_0 --offline)
if [ -n "$DRAFTER" ]; then
    ARGS+=(-md "$DRAFTER" --spec-draft-n-max 7 --spec-draft-n-min 0 --spec-draft-p-min 0)
fi

if [ "$MODE" = server ]; then
    if [ ! -s "$KEY_FILE" ]; then
        mkdir -p "$(dirname "$KEY_FILE")"
        (umask 077; od -An -N32 -tx1 /dev/urandom | tr -d ' \n' > "$KEY_FILE"; echo >> "$KEY_FILE")
        echo "Created API key: $KEY_FILE" >&2
    fi
    chmod 600 "$KEY_FILE"
    # llama.cpp skips blank and '#' lines; without a usable key it would accept everyone.
    grep -qE '^[^#[:space:]]' "$KEY_FILE" || die "no API key in $KEY_FILE. Delete the file to create a new one."
    ARGS+=(-np 1 --host 127.0.0.1 --port "$PORT" --cors-origins localhost --api-key-file "$KEY_FILE")
    echo "Serving http://127.0.0.1:$PORT/v1 (API key in $KEY_FILE)" >&2
fi

exec "$BIN_DIR/llama-$MODE" "${ARGS[@]}" ${EXTRA[@]+"${EXTRA[@]}"}
