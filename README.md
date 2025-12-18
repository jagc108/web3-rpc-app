# Web3 RPC Block Analyzer (Go)

A small CLI app written in Go that connects to an **Ethereum (or any EVM-compatible) JSON-RPC** endpoint, fetches a block (by number or `latest`), extracts all transactions, and produces a structured report with:

- **TX count** (total number of transactions in the block)
- **Top senders** (addresses that sent the most transactions in that block)
- **Top receivers** (addresses that received the most transactions in that block)
- Handles **contract creation** transactions (`to == nil`) by grouping them under `contract_creation`
- Output as `json` or `text`

> Useful for quick debugging, block-level traffic inspection, and validating RPC provider behavior.

---

## Components

- `main.go`: core logic (RPC → block → txs → aggregation)
- `Dockerfile`: multi-stage build + distroless runtime (non-root)
- `Makefile`: shortcuts for build/run/verify
- `.devcontainer/`: reproducible environment (VS Code / Codespaces) without installing Go locally
- `scripts/verify_etherscan.sh`: reproducible validation against Etherscan (API v2)

---

## Requirements

### Option A) Local
- Go **1.22+**
- `curl` and `jq` (for the verification script)

### Option B) No local Go install (recommended)
- VS Code + Dev Containers (or GitHub Codespaces)
- Docker (if running locally)

---

## Configuration

The app accepts flags and/or environment variables.

### Flags
- `--rpc` (string): JSON-RPC URL
- `--block` (string): `"latest"` or a decimal block number (e.g. `19000000`)
- `--output` (string): `json` | `text`
- `--top` (int): top N addresses (0 = show all)
- `--include-hashes` (bool): include a few tx hashes per address
- `--hashes-per-addr` (int): max hashes stored per address when `--include-hashes=true`
- `--timeout` (duration): request timeout (`15s`, `30s`, `1m`)

### Environment variables
- `RPC_URL` (default: `https://ethereum-rpc.publicnode.com`)
- `BLOCK` (default: `latest`)
- `OUTPUT` (default: `json`)
- `TOP` (default: `20`)
- `INCLUDE_HASHES` (default: `false`)
- `HASHES_PER_ADDR` (default: `10`)
- `TIMEOUT` (default: `30s`)

---

## Build & Run (local)

```bash
go mod tidy
go build -o web3-rpc-app .
```

Run examples:
```bash
export RPC_URL="https://ethereum-rpc.publicnode.com"

./web3-rpc-app --rpc "$RPC_URL" --block latest --output text
./web3-rpc-app --rpc "$RPC_URL" --block 19000000 --output json
./web3-rpc-app --rpc "$RPC_URL" --block 19000000 --top 15 --output text
```

---

## Example output

```text
./web3-rpc-app --rpc $RPC_URL --block 19000000 --output text
RPC URL:   https://ethereum-rpc.publicnode.com
Chain ID:  1
Block:     19000000
Hash:      0xcf384012b91b081230cdf17a3f7dd370d8e67056058af6b272b3d54aa2714fac
Timestamp: 1705173443
Tx count:  133

Top senders:
   1) 0x6c69fa64EC451b1Bc5b5FBAa56CF648a281634Be  -> 16 tx
   2) 0xf89d7b9c864f589bbF53a82105107622B35EaA40  -> 3 tx
   3) 0x267be1C1D684F78cb4F6a176C4911b741E4Ffdc0  -> 2 tx
   4) 0x8eF57238Cd4178EEd96Cd30a13CBc7448925328e  -> 2 tx
   5) 0x000000fFa51E8fd8dC15c5B77990234810A640E8  -> 1 tx
   6) 0x038Dc0AEa8aAEECAc40339ac9a28555825c88D7a  -> 1 tx
   7) 0x0403479BfEFE8EEdcC662B9c6BE459004B177F14  -> 1 tx
   8) 0x077D360f11D220E4d5D831430c81C26c9be7C4A4  -> 1 tx
   9) 0x0888D8A81DeD107B9119593C9400121eAD73Fd34  -> 1 tx
  10) 0x09D617F9079936b979CC0086993c3eB833b9AD27  -> 1 tx
  11) 0x0aFaD7f20d337943C51C4Afb122a3507cA12A691  -> 1 tx
  12) 0x18BAb7B630de1b03F38AB130Def5db98bBC095D6  -> 1 tx
  13) 0x1b9B430CED9022604700B63537dbf88bFdeB2577  -> 1 tx
  14) 0x1bB4c1F3bEdD1aC34091543f9866537152f7235a  -> 1 tx
  15) 0x1c0436980C9c18133C43d590823282c45467BdBA  -> 1 tx
  16) 0x1f0b4CC102bb1d312605FFC414B4846129011d30  -> 1 tx
  17) 0x21a31Ee1afC51d94C2eFcCAa2092aD1028285549  -> 1 tx
  18) 0x23d3526Cc1da71646dF07BF1956dC10B41A8Ffa7  -> 1 tx
  19) 0x2581f70e8c65e357c01cFb591397c39004B3fa4A  -> 1 tx
  20) 0x25A13B4f420318EeC16A9b0EF1221e258a189a24  -> 1 tx

Top receivers:
   1) 0xb131f4A55907B10d1F0A50d8ab8FA09EC342cd74  -> 19 tx
   2) 0xdAC17F958D2ee523a2206206994597C13D831ec7  -> 12 tx
   3) 0x0000000000000000000000000000000000000000  -> 7 tx
   4) 0x3fC91A3afd70395Cd496C647d5a6CC9D4B2b7FAD  -> 6 tx
   5) 0x80a64c6D7f12C47B7c66c5B4E20E72bc1FCd5d9e  -> 5 tx
   6) 0x7a250d5630B4cF539739dF2C5dAcb4c659F2488D  -> 4 tx
   7) 0xb2ecfE4E4D61f8790bbb9DE2D1259B9e2410CEA5  -> 3 tx
   8) 0x0000001D0000F38CC10d0028474a9c180058B091  -> 2 tx
   9) 0x0aBbc482FBD91DBF413E3D6Cc5622e03552AC13a  -> 2 tx
  10) 0x360E051A25ca6DecD2f0e91ea4c179a96C0E565e  -> 2 tx
  11) 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48  -> 2 tx
  12) 0x000000000dFDe7deaF24138722987c9a6991e2D4  -> 1 tx
  13) 0x00000047bB99ea4D791bb749D970DE71EE0b1A34  -> 1 tx
  14) 0x08BFC2829f96Ec102e034Da64C4B6424Edb33821  -> 1 tx
  15) 0x0dD0b7D82116C0Dc94A2d0ceaC053AA429D057d2  -> 1 tx
  16) 0x1111111254EEB25477B68fb85Ed929f73A960582  -> 1 tx
  17) 0x139A254FCB4BA2c23832af21B9D8b83B45255752  -> 1 tx
  18) 0x16C525C7cD751C19aDF26F39118154d7C4BD0088  -> 1 tx
  19) 0x17c7B5966e14b48e6327059b0B061DB83487CA75  -> 1 tx
  20) 0x1aEE23F1209f6aE2C579f443EdD9EE36C8c37f05  -> 1 tx
```

---

## Verify against Etherscan (script)

This repo includes a script that validates (for **Ethereum mainnet**) that the app output matches Etherscan (API v2):

- `tx_count`
- top N senders (address + count)
- top N receivers (address + count; `to=null` is compared as `contract_creation`)

### Requirements
- `ETHERSCAN_API_KEY` (from your Etherscan account)
- `curl` and `jq`

### Usage
```bash
export ETHERSCAN_API_KEY="YOUR_API_KEY"
export RPC_URL="https://ethereum-rpc.publicnode.com"

# 1) build
make build

# 2) verify a specific block (decimal) vs Etherscan
./scripts/verify_etherscan.sh --block 19000000 --top 20 --rpc "$RPC_URL"

# or via Makefile
make verify-etherscan BLOCK=19000000 TOP=20 RPC_URL="$RPC_URL"
```

> Note: If you pass `--block latest`, the script first resolves the exact block number via your RPC (by running the app), then verifies that number in Etherscan.

---

## Docker

Build:
```bash
docker build -t web3-rpc-app:local .
```

Run:
```bash
docker run --rm web3-rpc-app:local --rpc https://ethereum-rpc.publicnode.com --block 19000000 --output text --top 20
```

---

## Dev Container (VS Code / Codespaces)

1. Open the repo in VS Code
2. **Reopen in Container**
3. Run:
```bash
make run BLOCK=19000000
```


### Apple Silicon / multi-arch note
The Dockerfile uses `TARGETOS/TARGETARCH`, so it will build the correct binary for your platform by default.

If you want to explicitly build for a specific platform:
```bash
docker buildx build --platform linux/amd64 -t web3-rpc-app:amd64 --load .
docker buildx build --platform linux/arm64 -t web3-rpc-app:arm64 --load .
```
