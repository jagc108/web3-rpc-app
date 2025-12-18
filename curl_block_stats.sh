#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
curl_block_stats.sh

Prints:
  - tx count
  - top senders
  - top receivers (to=null => contract_creation)

Modes:
  --mode etherscan   Uses Etherscan API v2 (requires ETHERSCAN_API_KEY)
  --mode rpc         Uses JSON-RPC directly (default RPC: https://ethereum-rpc.publicnode.com)

Usage:
  # Etherscan mode (needs key)
  ETHERSCAN_API_KEY=... ./scripts/curl_block_stats.sh --mode etherscan --block latest --top 20
  ETHERSCAN_API_KEY=... ./scripts/curl_block_stats.sh --mode etherscan --block 19000000 --top 20

  # RPC mode (no key)
  ./scripts/curl_block_stats.sh --mode rpc --block latest --top 20 --rpc https://ethereum-rpc.publicnode.com
  ./scripts/curl_block_stats.sh --mode rpc --block 19000000 --top 20

Args:
  --block   latest | <decimal block number> | 0x<hex>   (required)
  --top     N (default 20)
  --mode    etherscan | rpc (default rpc)
  --rpc     RPC URL (only for --mode rpc)
  --chainid chain id for etherscan (default 1)

EOF
}

need() { command -v "$1" >/dev/null 2>&1 || { echo "missing dependency: $1" >&2; exit 2; }; }

MODE="rpc"
BLOCK=""
TOP=20
RPC_URL="https://ethereum-rpc.publicnode.com"
CHAINID=1

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode) MODE="${2:-}"; shift 2;;
    --block) BLOCK="${2:-}"; shift 2;;
    --top) TOP="${2:-}"; shift 2;;
    --rpc) RPC_URL="${2:-}"; shift 2;;
    --chainid) CHAINID="${2:-}"; shift 2;;
    -h|--help) usage; exit 0;;
    *) echo "unknown arg: $1" >&2; usage; exit 2;;
  esac
done

[[ -z "${BLOCK}" ]] && { echo "error: --block is required" >&2; usage; exit 2; }

need curl
need jq
need sort
need uniq
need head

hex_to_dec() {
  local h="${1}"
  h="${h#0x}"; h="${h#0X}"
  # bash supports 64-bit ints; Ethereum block numbers fit comfortably.
  printf "%d" $((16#$h))
}

block_to_tag() {
  local b="${1}"
  b="$(echo "$b" | tr '[:upper:]' '[:lower:]' | xargs)"
  if [[ "${b}" == "latest" ]]; then
    echo "latest"
    return 0
  fi
  if [[ "${b}" =~ ^0x[0-9a-f]+$ ]]; then
    echo "${b}"
    return 0
  fi
  # decimal -> hex
  printf '0x%x\n' "${b}"
}

fetch_latest_tag_etherscan() {
  [[ -z "${ETHERSCAN_API_KEY:-}" ]] && { echo "error: ETHERSCAN_API_KEY is required for --mode etherscan" >&2; exit 2; }
  local url="https://api.etherscan.io/v2/api?chainid=${CHAINID}&module=proxy&action=eth_blockNumber&apikey=${ETHERSCAN_API_KEY}"
  local res
  res="$(curl -sS "${url}")"

  # Etherscan returns .result like "0x1234..."
  local tag
  tag="$(echo "$res" | jq -r '.result')"

  # handle NOTOK
  local status msg
  status="$(echo "$res" | jq -r '.status // empty')"
  msg="$(echo "$res" | jq -r '.message // empty')"
  if [[ "${status}" == "0" && "${msg}" == "NOTOK" ]]; then
    echo "error: Etherscan NOTOK: $(echo "$res" | jq -r '.result')" >&2
    exit 3
  fi

  [[ "${tag}" == "null" || -z "${tag}" ]] && { echo "error: could not resolve latest block via Etherscan" >&2; exit 3; }
  echo "${tag}"
}

fetch_latest_tag_rpc() {
  local res
  res="$(curl -sS -X POST "${RPC_URL}" \
    -H 'content-type: application/json' \
    --data '{"jsonrpc":"2.0","method":"eth_blockNumber","params":[],"id":1}')"

  local tag
  tag="$(echo "$res" | jq -r '.result')"
  [[ "${tag}" == "null" || -z "${tag}" ]] && { echo "error: could not resolve latest block via RPC" >&2; echo "$res" | jq . >&2; exit 3; }
  echo "${tag}"
}

fetch_block_etherscan() {
  local tag="${1}"
  local url="https://api.etherscan.io/v2/api?chainid=${CHAINID}&module=proxy&action=eth_getBlockByNumber&tag=${tag}&boolean=true&apikey=${ETHERSCAN_API_KEY}"
  curl -sS "${url}"
}

fetch_block_rpc() {
  local tag="${1}"
  curl -sS -X POST "${RPC_URL}" \
    -H 'content-type: application/json' \
    --data "{\"jsonrpc\":\"2.0\",\"method\":\"eth_getBlockByNumber\",\"params\":[\"${tag}\", true],\"id\":1}"
}

# Resolve tag (and decimal) if latest
TAG=""
BLOCK_DEC=""

case "${MODE}" in
  etherscan)
    [[ -z "${ETHERSCAN_API_KEY:-}" ]] && { echo "error: ETHERSCAN_API_KEY is required for --mode etherscan" >&2; exit 2; }
    if [[ "$(echo "$BLOCK" | tr '[:upper:]' '[:lower:]' | xargs)" == "latest" ]]; then
      TAG="$(fetch_latest_tag_etherscan)"
      BLOCK_DEC="$(hex_to_dec "${TAG}")"
    else
      TAG="$(block_to_tag "${BLOCK}")"
      if [[ "${TAG}" =~ ^0x ]]; then BLOCK_DEC="$(hex_to_dec "${TAG}")"; else BLOCK_DEC="${BLOCK}"; fi
    fi
    JSON="$(fetch_block_etherscan "${TAG}")"
    ;;
  rpc)
    if [[ "$(echo "$BLOCK" | tr '[:upper:]' '[:lower:]' | xargs)" == "latest" ]]; then
      TAG="$(fetch_latest_tag_rpc)"
      BLOCK_DEC="$(hex_to_dec "${TAG}")"
    else
      TAG="$(block_to_tag "${BLOCK}")"
      if [[ "${TAG}" =~ ^0x ]]; then BLOCK_DEC="$(hex_to_dec "${TAG}")"; else BLOCK_DEC="${BLOCK}"; fi
    fi
    JSON="$(fetch_block_rpc "${TAG}")"
    ;;
  *)
    echo "error: invalid --mode ${MODE} (use etherscan|rpc)" >&2
    exit 2
    ;;
esac

TXS_PATH='.result.transactions'

# Sanity check
if ! echo "${JSON}" | jq -e '.result != null' >/dev/null 2>&1; then
  echo "error: unexpected response (no .result). Full response:" >&2
  echo "${JSON}" | jq . >&2 || echo "${JSON}" >&2
  exit 3
fi

echo "Mode:      ${MODE}"
echo "Block arg: ${BLOCK}"
echo "Resolved:  ${BLOCK_DEC} (tag=${TAG})"
[[ "${MODE}" == "rpc" ]] && echo "RPC URL:   ${RPC_URL}"
[[ "${MODE}" == "etherscan" ]] && echo "Chain ID:  ${CHAINID}"
echo

echo "TX count:"
echo "${JSON}" | jq "${TXS_PATH} | length"
echo

echo "Top senders:"
echo "${JSON}" \
  | jq -r "${TXS_PATH}[] | .from" \
  | sort | uniq -c | sort -nr | head -"${TOP}"
echo

echo "Top receivers:"
echo "${JSON}" \
  | jq -r "${TXS_PATH}[] | (.to // \"contract_creation\")" \
  | sort | uniq -c | sort -nr | head -"${TOP}"