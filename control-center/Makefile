# Bullet Farm control center — Go service.
#
#   make build     embed web/dist (if built) and compile bin/bulletfarm-cc
#   make test      run the Go tests
#   make lint      gofmt check, go vet, and staticcheck when installed
#   make run       build and run against the city found from the working directory
#   make dev       run with the UI proxied to the Vite dev server (start Vite in web/ yourself)
#   make generate  regenerate server types from api/openapi.yaml
#
# Pass flags to the binary with ARGS, e.g. make run ARGS="-city ~/my-city".

GO        ?= go
BIN       := bin/bulletfarm-cc
PKG       := github.com/npavlov/bulletfarm/control-center
# The version is the pack's: pack.toml is the one place it is written.
DIRTY     := $(shell git describe --always --dirty --exclude='*' 2>/dev/null | grep -q -e '-dirty$$' && echo +dirty)
VERSION   ?= $(shell sed -n 's/^version = "\([^"]*\)".*/\1/p' ../pack.toml | head -n 1)$(DIRTY)
COMMIT    ?= $(shell git rev-parse HEAD 2>/dev/null)
DATE      ?= $(shell date -u +%Y-%m-%dT%H:%M:%SZ)
LDFLAGS   := -s -w \
	-X $(PKG)/internal/version.Version=$(VERSION) \
	-X $(PKG)/internal/version.Commit=$(COMMIT) \
	-X $(PKG)/internal/version.Date=$(DATE)
VITE_PORT ?= 5173
ARGS      ?=

WEB_DIST   := web/dist
EMBED_DIST := internal/webui/dist

export CGO_ENABLED := 0

.PHONY: build test lint run dev generate web-sync clean

build: web-sync
	$(GO) build -trimpath -ldflags '$(LDFLAGS)' -o $(BIN) ./cmd/bulletfarm-cc

# go:embed cannot reach web/dist from internal/webui, so copy it in. Without
# a web build the binary serves a placeholder page.
web-sync:
	@find $(EMBED_DIST) -mindepth 1 ! -name .gitkeep -exec rm -rf {} +
	@if [ -f $(WEB_DIST)/index.html ]; then \
		cp -Rf $(WEB_DIST)/. $(EMBED_DIST)/ && echo "embedded $(WEB_DIST)"; \
	else \
		echo "no $(WEB_DIST)/index.html: building with the placeholder UI"; \
	fi

test:
	$(GO) test ./...

lint:
	@unformatted="$$(gofmt -l cmd internal)"; \
	if [ -n "$$unformatted" ]; then echo "gofmt needed:"; echo "$$unformatted"; exit 1; fi
	$(GO) vet ./...
	@if command -v staticcheck >/dev/null 2>&1; then \
		staticcheck ./...; \
	else \
		echo "staticcheck not installed; skipped (go install honnef.co/go/tools/cmd/staticcheck@latest)"; \
	fi

run: build
	./$(BIN) $(ARGS)

dev:
	$(GO) run ./cmd/bulletfarm-cc -dev -vite-port $(VITE_PORT) -log-level debug $(ARGS)

generate:
	$(GO) generate ./internal/apigen

clean:
	rm -rf bin
	@find $(EMBED_DIST) -mindepth 1 ! -name .gitkeep -exec rm -rf {} +
