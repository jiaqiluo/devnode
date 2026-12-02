SHELL_FILES := $(wildcard devnode lib/*.sh tests/stubs/* tests/helpers.bash) $(shell find remote -name '*.sh' 2>/dev/null)

# Run the tests in parallel when GNU parallel is installed. Use TEST_JOBS=1 for serial.
TEST_JOBS ?= $(shell sysctl -n hw.ncpu 2>/dev/null || nproc 2>/dev/null || echo 4)

.PHONY: lint test

# terraform validate needs init. A temporary TF_DATA_DIR keeps the tree clean.
# -lockfile=readonly fails when the lock file lacks a hash for this platform.
lint:
	@if [ -n "$(SHELL_FILES)" ]; then shellcheck $(SHELL_FILES); fi
	@if ! command -v terraform >/dev/null 2>&1; then \
		echo "terraform not found: skipping terraform fmt and validate"; \
	else \
		terraform fmt -check -recursive infra || exit 1; \
		tmp="$$(mktemp -d)" && trap 'rm -rf "$$tmp"' EXIT && \
		for dir in infra/*/; do \
			data="$$tmp/$$(basename "$$dir")"; \
			out="$$(TF_DATA_DIR="$$data" terraform -chdir="$$dir" init -backend=false -input=false -lockfile=readonly -no-color 2>&1)" || { echo "$$out"; exit 1; }; \
			out="$$(TF_DATA_DIR="$$data" terraform -chdir="$$dir" validate -no-color 2>&1)" || { echo "$$out"; exit 1; }; \
		done; \
	fi

test:
	@if [ "$(TEST_JOBS)" -gt 1 ] && command -v parallel >/dev/null 2>&1; then \
		bats --jobs $(TEST_JOBS) tests; \
	else \
		bats tests; \
	fi
