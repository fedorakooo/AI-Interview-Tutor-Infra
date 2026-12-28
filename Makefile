.PHONY: help setup check up dev ps smoke logs down test test-edition test-gateway

help check up dev ps smoke logs down:
	@bash scripts/stack.sh $@

setup: check

# Git grep ends with 1 when it finds nothing. Any other result is a failure.
test-edition:
	@git grep -niE 'ai[-_]interview[-_](tutor[-_])?enterprise' -- ':!*.md'; test $$? = 1 \
		|| { echo "[ERROR] The sources of the open edition name the paid module" >&2; exit 1; }

test: test-edition
	@for script in scripts/*.sh self-hosted/*.sh tests/*.sh; do bash -n "$$script" || exit 1; done
	@bash tests/stack.sh

test-gateway:
	@bash tests/gateway.sh
