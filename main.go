package main

import (
	"bytes"
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"log"
	"math/big"
	"net/http"
	"os"
	"sort"
	"strconv"
	"strings"
	"time"
)

type AddressAgg struct {
	Address  string   `json:"address"`
	Count    int      `json:"count"`
	TxHashes []string `json:"tx_hashes,omitempty"`
}

type BlockSummary struct {
	Number     uint64 `json:"number"`
	Hash       string `json:"hash"`
	Timestamp  uint64 `json:"timestamp"`
	TxCount    int    `json:"tx_count"`
	ParentHash string `json:"parent_hash"`
}

type Report struct {
	RPCURL     string       `json:"rpc_url"`
	ChainID    string       `json:"chain_id"`
	Block      BlockSummary `json:"block"`
	BySender   []AddressAgg `json:"by_sender"`
	ByReceiver []AddressAgg `json:"by_receiver"`
	Warnings   []string     `json:"warnings,omitempty"`
}

// Minimal JSON-RPC shapes (avoid strong tx decoding so new tx types won't break "latest").
type rpcRequest struct {
	JSONRPC string      `json:"jsonrpc"`
	Method  string      `json:"method"`
	Params  interface{} `json:"params"`
	ID      int         `json:"id"`
}

type rpcError struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
}

type rpcResponse struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      int             `json:"id"`
	Result  json.RawMessage `json:"result"`
	Error   *rpcError       `json:"error,omitempty"`
}

type rpcTx struct {
	From string  `json:"from"`
	To   *string `json:"to"`   // null for contract creation
	Hash string  `json:"hash"` // always present
}

type rpcBlock struct {
	Number       string  `json:"number"` // hex string
	Hash         string  `json:"hash"`
	ParentHash   string  `json:"parentHash"`
	Timestamp    string  `json:"timestamp"` // hex string
	Transactions []rpcTx `json:"transactions"`
}

func main() {
	var (
		// Use a reliable public endpoint by default (Cloudflare has been known to return "Internal error" on some methods).
		rpcURL         = flag.String("rpc", envOrDefault("RPC_URL", "https://ethereum-rpc.publicnode.com"), "Ethereum/EVM JSON-RPC URL (or set RPC_URL env var)")
		blockArg       = flag.String("block", envOrDefault("BLOCK", "latest"), `Block number (e.g. 19000000) or "latest" (or set BLOCK env var)`)
		output         = flag.String("output", envOrDefault("OUTPUT", "json"), `Output format: "json" or "text" (or set OUTPUT env var)`)
		topN           = flag.Int("top", envOrDefaultInt("TOP", 20), "Show top N senders/receivers by tx count (0 = show all)")
		includeHashes  = flag.Bool("include-hashes", envOrDefaultBool("INCLUDE_HASHES", false), "Include tx hashes per address (may be large)")
		hashesPerAddr  = flag.Int("hashes-per-addr", envOrDefaultInt("HASHES_PER_ADDR", 10), "Max tx hashes stored per address when --include-hashes=true")
		requestTimeout = flag.Duration("timeout", envOrDefaultDuration("TIMEOUT", 30*time.Second), "RPC request timeout (e.g. 10s, 1m)")
	)
	flag.Parse()

	log.SetFlags(0)

	if strings.TrimSpace(*rpcURL) == "" {
		fatal("rpc URL is required (use --rpc or RPC_URL)")
	}

	ctx, cancel := context.WithTimeout(context.Background(), *requestTimeout)
	defer cancel()

	httpClient := &http.Client{Timeout: *requestTimeout}

	senderMap := make(map[string]*AddressAgg)
	receiverMap := make(map[string]*AddressAgg)
	warnings := make([]string, 0, 4)

	chainID, err := fetchChainID(ctx, httpClient, *rpcURL)
	if err != nil {
		fatalf("failed to fetch chain ID: %v", err)
	}

	tag, err := normalizeBlockTag(*blockArg)
	if err != nil {
		fatalf("failed to resolve block %q: %v", *blockArg, err)
	}

	blk, err := fetchBlock(ctx, httpClient, *rpcURL, tag)
	if err != nil {
		fatalf("failed to fetch block %s: %v", tag, err)
	}

	blockNumber, err := parseHexUint64(blk.Number)
	if err != nil {
		fatalf("failed to parse block number %q: %v", blk.Number, err)
	}
	blockTs, err := parseHexUint64(blk.Timestamp)
	if err != nil {
		fatalf("failed to parse block timestamp %q: %v", blk.Timestamp, err)
	}

	for _, tx := range blk.Transactions {
		if strings.TrimSpace(tx.From) == "" || strings.TrimSpace(tx.Hash) == "" {
			warnings = append(warnings, fmt.Sprintf("warning: missing from/hash in tx payload (hash=%q from=%q)", tx.Hash, tx.From))
			continue
		}

		to := "contract_creation"
		if tx.To != nil && strings.TrimSpace(*tx.To) != "" {
			to = *tx.To
		}

		bump(senderMap, tx.From, tx.Hash, *includeHashes, *hashesPerAddr)
		bump(receiverMap, to, tx.Hash, *includeHashes, *hashesPerAddr)
	}

	bySender := mapToSortedSlice(senderMap)
	byReceiver := mapToSortedSlice(receiverMap)

	if *topN > 0 {
		if len(bySender) > *topN {
			bySender = bySender[:*topN]
		}
		if len(byReceiver) > *topN {
			byReceiver = byReceiver[:*topN]
		}
	}

	report := Report{
		RPCURL:  *rpcURL,
		ChainID: chainID,
		Block: BlockSummary{
			Number:     blockNumber,
			Hash:       blk.Hash,
			Timestamp:  blockTs,
			TxCount:    len(blk.Transactions),
			ParentHash: blk.ParentHash,
		},
		BySender:   bySender,
		ByReceiver: byReceiver,
		Warnings:   warnings,
	}

	switch strings.ToLower(strings.TrimSpace(*output)) {
	case "json":
		enc := json.NewEncoder(os.Stdout)
		enc.SetIndent("", "  ")
		if err := enc.Encode(report); err != nil {
			fatalf("failed to write JSON output: %v", err)
		}
	case "text":
		printText(report)
	default:
		fatalf(`invalid output format %q (use "json" or "text")`, *output)
	}
}

func rpcCall(ctx context.Context, c *http.Client, rpcURL string, method string, params interface{}, out interface{}) error {
	reqBody, err := json.Marshal(rpcRequest{
		JSONRPC: "2.0",
		Method:  method,
		Params:  params,
		ID:      1,
	})
	if err != nil {
		return err
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, rpcURL, bytes.NewReader(reqBody))
	if err != nil {
		return err
	}
	req.Header.Set("content-type", "application/json")

	resp, err := c.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()

	b, err := io.ReadAll(resp.Body)
	if err != nil {
		return err
	}

	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return fmt.Errorf("http %d: %s", resp.StatusCode, strings.TrimSpace(string(b)))
	}

	var r rpcResponse
	if err := json.Unmarshal(b, &r); err != nil {
		return fmt.Errorf("failed to decode json-rpc response: %w (body=%s)", err, strings.TrimSpace(string(b)))
	}
	if r.Error != nil {
		return fmt.Errorf("%s", r.Error.Message)
	}
	if out == nil {
		return nil
	}
	if err := json.Unmarshal(r.Result, out); err != nil {
		return fmt.Errorf("failed to decode json-rpc result: %w", err)
	}
	return nil
}

func fetchChainID(ctx context.Context, c *http.Client, rpcURL string) (string, error) {
	var hexID string
	if err := rpcCall(ctx, c, rpcURL, "eth_chainId", []any{}, &hexID); err != nil {
		return "", err
	}
	// hex string like "0x1"
	bi := new(big.Int)
	hexID = strings.TrimSpace(hexID)
	if strings.HasPrefix(hexID, "0x") || strings.HasPrefix(hexID, "0X") {
		_, ok := bi.SetString(hexID[2:], 16)
		if !ok {
			return "", fmt.Errorf("invalid chainId %q", hexID)
		}
		return bi.String(), nil
	}
	// some RPCs may return decimal (rare)
	if _, ok := bi.SetString(hexID, 10); ok {
		return bi.String(), nil
	}
	return "", fmt.Errorf("invalid chainId %q", hexID)
}

func normalizeBlockTag(blockArg string) (string, error) {
	arg := strings.TrimSpace(strings.ToLower(blockArg))
	if arg == "" || arg == "latest" {
		return "latest", nil
	}
	// Accept decimal input and convert to hex tag for eth_getBlockByNumber
	n, err := strconv.ParseUint(arg, 10, 64)
	if err != nil {
		return "", fmt.Errorf("expected decimal block number or 'latest': %w", err)
	}
	return fmt.Sprintf("0x%x", n), nil
}

func fetchBlock(ctx context.Context, c *http.Client, rpcURL string, tag string) (*rpcBlock, error) {
	var blk *rpcBlock
	if err := rpcCall(ctx, c, rpcURL, "eth_getBlockByNumber", []any{tag, true}, &blk); err != nil {
		return nil, err
	}
	if blk == nil {
		return nil, fmt.Errorf("block not found")
	}
	return blk, nil
}

func parseHexUint64(s string) (uint64, error) {
	s = strings.TrimSpace(s)
	if s == "" {
		return 0, fmt.Errorf("empty hex string")
	}
	if strings.HasPrefix(s, "0x") || strings.HasPrefix(s, "0X") {
		s = s[2:]
	}
	if s == "" {
		return 0, fmt.Errorf("empty hex value")
	}
	n, ok := new(big.Int).SetString(s, 16)
	if !ok {
		return 0, fmt.Errorf("invalid hex %q", s)
	}
	return n.Uint64(), nil
 }

func bump(m map[string]*AddressAgg, addr string, txHash string, includeHashes bool, hashesPerAddr int) {
	if _, ok := m[addr]; !ok {
		m[addr] = &AddressAgg{Address: addr, Count: 0}
	}
	m[addr].Count++
	if includeHashes && hashesPerAddr > 0 && len(m[addr].TxHashes) < hashesPerAddr {
		m[addr].TxHashes = append(m[addr].TxHashes, txHash)
	}
}

func mapToSortedSlice(m map[string]*AddressAgg) []AddressAgg {
	out := make([]AddressAgg, 0, len(m))
	for _, v := range m {
		out = append(out, *v)
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].Count == out[j].Count {
			return strings.ToLower(out[i].Address) < strings.ToLower(out[j].Address)
		}
		return out[i].Count > out[j].Count
	})
	return out
}

func printText(r Report) {
	fmt.Printf("RPC URL:   %s\n", r.RPCURL)
	fmt.Printf("Chain ID:  %s\n", r.ChainID)
	fmt.Printf("Block:     %d\n", r.Block.Number)
	fmt.Printf("Hash:      %s\n", r.Block.Hash)
	fmt.Printf("Timestamp: %d\n", r.Block.Timestamp)
	fmt.Printf("Tx count:  %d\n\n", r.Block.TxCount)

	fmt.Println("Top senders:")
	for i, a := range r.BySender {
		fmt.Printf("  %2d) %s  -> %d tx\n", i+1, a.Address, a.Count)
	}
	fmt.Println()

	fmt.Println("Top receivers:")
	for i, a := range r.ByReceiver {
		fmt.Printf("  %2d) %s  -> %d tx\n", i+1, a.Address, a.Count)
	}
	fmt.Println()

	if len(r.Warnings) > 0 {
		fmt.Println("Warnings:")
		for _, w := range r.Warnings {
			fmt.Printf("  - %s\n", w)
		}
	}
}

func envOrDefault(key, def string) string {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		return v
	}
	return def
}

func envOrDefaultInt(key string, def int) int {
	v := strings.TrimSpace(os.Getenv(key))
	if v == "" {
		return def
	}
	n, err := strconv.Atoi(v)
	if err != nil {
		return def
	}
	return n
}

func envOrDefaultBool(key string, def bool) bool {
	v := strings.TrimSpace(os.Getenv(key))
	if v == "" {
		return def
	}
	switch strings.ToLower(v) {
	case "1", "true", "t", "yes", "y":
		return true
	case "0", "false", "f", "no", "n":
		return false
	default:
		return def
	}
}

func envOrDefaultDuration(key string, def time.Duration) time.Duration {
	v := strings.TrimSpace(os.Getenv(key))
	if v == "" {
		return def
	}
	d, err := time.ParseDuration(v)
	if err != nil {
		return def
	}
	return d
}

func fatal(msg string) {
	fmt.Fprintln(os.Stderr, "error:", msg)
	os.Exit(1)
}

func fatalf(format string, args ...any) {
	fatal(fmt.Sprintf(format, args...))
}
