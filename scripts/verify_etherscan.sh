#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
verify_etherscan.sh

Verifies the app output against Etherscan API (v2) for Ethereum mainnet.

Requirements:
  - ETHERSCAN_API_KEY env var
  - curl, jq
  - built binary ./web3-rpc-app (or run `make build`)

Usage:
  ./scripts/verify_etherscan.sh --block 19000000 [--top 20] [--rpc https://...]
  ./scripts/verify_etherscan.sh --block latest --rpc https://...

Notes:
  - Etherscan v2 uses `chainid`. This script defaults to chainid=1 (Ethereum).
  - Address casing differs across sources; comparisons are normalized to lowercase.
EOF
}

need() {
  command -v "$1" >/dev/null 2>&1 || { echo "missing dependency: $1" >&2; exit 2; }
}

BLOCK=""
TOP=20
RPC_URL="${RPC_URL:-https://ethereum-rpc.publicnode.com}"
CHAINID=1

while [[ $# -gt 0 ]]; do
  case "$1" in
    --block) BLOCK="${2:-}"; shift 2;;
    --top) TOP="${2:-}"; shift 2;;
    --rpc) RPC_URL="${2:-}"; shift 2;;
    --chainid) CHAINID="${2:-}"; shift 2;;
    -h|--help) usage; exit 0;;
    *) echo "unknown arg: $1" >&2; usage; exit 2;;
  esac
done

if [[ -z "${BLOCK}" ]]; then
  echo "error: --block is required" >&2
  usage
  exit 2
fi

if [[ -z "${ETHERSCAN_API_KEY:-}" ]]; then
  echo "error: ETHERSCAN_API_KEY is required" >&2
  exit 2
fi

need curl
need jq

if [[ ! -x "./web3-rpc-app" ]]; then
  echo "error: ./web3-rpc-app not found or not executable. Run: make build" >&2
  exit 2
fi

tmp="$(mktemp -t web3rpc-verify.XXXXXX.json)"
cleanup() { rm -f "$tmp"; }
trap cleanup EXIT

echo "==> Running app (rpc=${RPC_URL}, block=${BLOCK}, top=${TOP})"
./web3-rpc-app --rpc "${RPC_URL}" --block "${BLOCK}" --output json --top "${TOP}" >"$tmp"

app_block_dec="$(jq -r '.block.number' "$tmp")"
app_tx_count="$(jq -r '.block.tx_count' "$tmp")"

block_hex="$(printf '0x%x\n' "${app_block_dec}")"

etherscan_url="https://api.etherscan.io/v2/api?chainid=${CHAINID}&module=proxy&action=eth_getBlockByNumber&tag=${block_hex}&boolean=true&apikey=${ETHERSCAN_API_KEY}"

echo "==> Fetching block from Etherscan (block=${app_block_dec}, tag=${block_hex})"
es="$(curl -sS "$etherscan_url")"

status="$(echo "$es" | jq -r '.status // empty')"
message="$(echo "$es" | jq -r '.message // empty')"
if [[ "${status}" == "0" && "${message}" == "NOTOK" ]]; then
  echo "error: Etherscan returned NOTOK:" >&2
  echo "$es" | jq -r '.result' >&2
  exit 3
fi

eth_tx_count="$(echo "$es" | jq '.result.transactions | length')"

echo "==> Comparing TX count"
echo "App tx_count:       ${app_tx_count}"
echo "Etherscan tx_count: ${eth_tx_count}"

if [[ "${app_tx_count}" != "${eth_tx_count}" ]]; then
  echo "FAIL: tx_count mismatch" >&2
  exit 4
fi

top_senders_es="$(echo "$es" \
  | jq -r '.result.transactions[] | .from' \
  | tr '[:upper:]' '[:lower:]' \
  | sort \
  | uniq -c \
  | awk '{print $2" "$1}' \
  | sort -k2,2nr -k1,1 \
  | head -n "${TOP}")"

top_receivers_es="$(echo "$es" \
  | jq -r '.result.transactions[] | (.to // "contract_creation")' \
  | tr '[:upper:]' '[:lower:]' \
  | sort \
  | uniq -c \
  | awk '{print $2" "$1}' \
  | sort -k2,2nr -k1,1 \
  | head -n "${TOP}")"

top_senders_app="$(jq -r '.by_sender[] | (.address|ascii_downcase) + " " + (.count|tostring)' "$tmp" | head -n "${TOP}")"
top_receivers_app="$(jq -r '.by_receiver[] | (.address|ascii_downcase) + " " + (.count|tostring)' "$tmp" | head -n "${TOP}")"

echo
echo "==> Comparing Top senders (address count)"
if diff -u <(echo "$top_senders_app") <(echo "$top_senders_es") >/dev/null; then
  echo "OK: top senders match (top=${TOP})"
else
  echo "FAIL: top senders mismatch" >&2
  echo "--- app"; echo "$top_senders_app"
  echo "--- etherscan"; echo "$top_senders_es"
  exit 5
fi

echo
echo "==> Comparing Top receivers (address count)"
if diff -u <(echo "$top_receivers_app") <(echo "$top_receivers_es") >/dev/null; then
  echo "OK: top receivers match (top=${TOP})"
else
  echo "FAIL: top receivers mismatch" >&2
  echo "--- app"; echo "$top_receivers_app"
  echo "--- etherscan"; echo "$top_receivers_es"
  exit 6
fi

echo
echo "PASS: App results verified against Etherscan for block ${app_block_dec} (chainid=${CHAINID})."
