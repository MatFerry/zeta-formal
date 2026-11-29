.PHONY: lint test regress tables formal-lint

lint test regress tables formal-lint:
	$(MAKE) -C zeta $@
