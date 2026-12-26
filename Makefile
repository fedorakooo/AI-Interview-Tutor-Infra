.PHONY: help setup check up dev ps smoke logs down test test-gateway

help check up dev ps smoke logs down:
	@bash scripts/stack.sh $@

setup: check

test:
	@for script in scripts/*.sh self-hosted/*.sh tests/*.sh; do bash -n "$$script" || exit 1; done
	@bash tests/stack.sh

test-gateway:
	@bash tests/gateway.sh
