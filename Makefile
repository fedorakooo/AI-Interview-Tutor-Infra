.PHONY: help setup check up dev ps smoke logs down test

help check up dev ps smoke logs down:
	@./scripts/stack.sh $@

setup: check

test:
	@bash -n scripts/stack.sh
	@bash tests/stack.sh
