PLENARY_DIR ?= .tests/plenary.nvim
PLENARY_URL ?= https://github.com/nvim-lua/plenary.nvim
NVIM ?= nvim
# Isolate stdpath() directories from the developer's own configuration.
export NVIM_APPNAME := plantview-test
export PLENARY_DIR

.PHONY: test deps check clean

test: deps
	$(NVIM) --headless --noplugin -u tests/minimal_init.lua \
		-c "PlenaryBustedDirectory tests/spec { minimal_init = 'tests/minimal_init.lua', sequential = true, timeout = 180000 }"

# Run a single spec: make test-file FILE=tests/spec/config_spec.lua
test-file: deps
	$(NVIM) --headless --noplugin -u tests/minimal_init.lua \
		-c "PlenaryBustedDirectory $(FILE) { minimal_init = 'tests/minimal_init.lua', timeout = 180000 }"

deps:
	@if [ ! -d "$(PLENARY_DIR)" ]; then \
		git clone --depth 1 $(PLENARY_URL) "$(PLENARY_DIR)"; \
	fi

clean:
	rm -rf .tests
