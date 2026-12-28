#!/usr/bin/env bash
# main.sh - ensure the metasploit stack is up, print the Hayduk URL and the
# msfrpcd connect details (host/port/user/password).
#
#   main.sh            full guidance
#   main.sh -q         print only the URL (for scripts / open)
set -euo pipefail

cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")"

PORT="${HAYDUK_PORT:-8083}"
URL_ONLY=0
case "${1:-}" in
  -q | --quiet | --url-only) URL_ONLY=1 ;;
  -h | --help) printf 'usage: %s [-q|--quiet]\n' "$0"; exit 0 ;;
  '') ;;
  *) printf 'main.sh: unknown argument: %s\n' "$1" >&2; exit 2 ;;
esac

COMPOSE=(docker compose)

say() { [[ $URL_ONLY -eq 1 ]] || printf '%s\n' "$@"; }
warn() { printf 'main.sh: %s\n' "$*" >&2; }

env_val() {
  local key="$1" line
  [[ -f .env ]] || return 1
  line="$(grep -E "^${key}=" .env | tail -n 1)" || return 1
  line="${line#*=}"
  line="${line%\"}"; line="${line#\"}"
  line="${line%\'}"; line="${line#\'}"
  printf '%s' "$line"
}

detect_ip() {
  if [[ -n "${HAYDUK_HOST:-}" ]]; then
    printf '%s\n' "$HAYDUK_HOST"
    return 0
  fi
  local ip
  ip="$(ip -4 route get 1.1.1.1 2>/dev/null |
    awk '{for (i = 1; i <= NF; i++) if ($i == "src") { print $(i + 1); exit }}')"
  [[ -n "$ip" ]] || ip="$(hostname -I 2>/dev/null | awk '{print $1}')"
  if [[ -z "$ip" ]]; then
    warn "could not detect host IP; export HAYDUK_HOST=<ip>"
    return 1
  fi
  printf '%s\n' "$ip"
}

# 1. Bring the stack up (idempotent; progress goes to stderr so stdout stays clean)
"${COMPOSE[@]}" up -d >&2

# 2. Current token: hayduk mints one per process start and prints it once.
cid="$("${COMPOSE[@]}" ps -q hayduk)"
if [[ -z "$cid" ]]; then
  warn "hayduk container is not running"
  exit 1
fi
started="$(docker inspect -f '{{.State.StartedAt}}' "$cid")"

token=""
for _ in $(seq 1 60); do
  token="$("${COMPOSE[@]}" logs --since "$started" hayduk 2>/dev/null |
    grep -oE 'token=[0-9a-f]+' | tail -n 1 | cut -d= -f2)" || token=""
  [[ -n "$token" ]] && break
  sleep 1
done
if [[ -z "$token" ]]; then
  warn "hayduk did not print a token; see: docker compose logs hayduk"
  exit 1
fi

# 3. Is msfrpcd ready yet?
rpc_ready=0
aid="$("${COMPOSE[@]}" ps -q app)"
if [[ -n "$aid" ]]; then
  astarted="$(docker inspect -f '{{.State.StartedAt}}' "$aid")"
  for _ in $(seq 1 60); do
    if "${COMPOSE[@]}" logs --since "$astarted" app 2>/dev/null | grep -q 'MSGRPC ready'; then
      rpc_ready=1
      break
    fi
    sleep 1
  done
fi

# 4. URL + liveness check
ip="$(detect_ip)"
url="http://${ip}:${PORT}/?token=${token}"
code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$url" || true)"

# 5. RPC password from .env
rpc_pass="$(env_val MSF_RPC_PASS || true)"

if [[ $URL_ONLY -eq 1 ]]; then
  printf '%s\n' "$url"
  exit 0
fi

say "============================================================"
say " Hayduk is up"
say "============================================================"
say ""
say "Open in browser:"
say "  ${url}"
say ""
say "  (one-time link: it sets an auth cookie, then / works as usual)"
say ""
say "Connect dialog (appears right after the page loads):"
say "  Host      app"
say "  Port      55553"
say "  User      msf"
say "  Password  ${rpc_pass:-<MSF_RPC_PASS not found in .env>}"
say "  Use SSL   off"
say ""
say "Notes:"
say "  - Hayduk never stores the password; you retype it on each fresh browser."
say "  - The token changes on every hayduk restart. If you get"
say "    'invalid or missing token', just rerun this script."
say "  - First connect can take 15-30s while msfrpcd warms its modules."
say "  - Get the URL alone with: $0 -q"

if [[ "$code" != "302" && "$code" != "200" ]]; then
  warn "warning: ${url} returned HTTP ${code:-000} (is the port published on this interface?)"
fi
if [[ $rpc_ready -eq 0 ]]; then
  warn "warning: msfrpcd has not logged 'MSGRPC ready' yet; the first connect may fail, retry in ~30s"
fi
