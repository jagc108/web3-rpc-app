APP=web3-rpc-app
RPC_URL?=https://ethereum-rpc.publicnode.com
BLOCK?=latest
TOP?=20

.PHONY: tidy build run run-json docker-build docker-run lint verify-etherscan

tidy:
	go mod tidy

build:
	go build -o $(APP) ./

run: build
	./$(APP) --rpc "$(RPC_URL)" --block "$(BLOCK)" --output text --top "$(TOP)"

run-json: build
	./$(APP) --rpc "$(RPC_URL)" --block "$(BLOCK)" --output json --top "$(TOP)"

docker-build:
	docker build -t $(APP):local .

docker-run:
	docker run --rm $(APP):local --rpc "$(RPC_URL)" --block "$(BLOCK)" --output text --top "$(TOP)"

lint:
	golangci-lint run ./...

verify-etherscan: build
	./scripts/verify_etherscan.sh --block "$(BLOCK)" --top "$(TOP)" --rpc "$(RPC_URL)"
