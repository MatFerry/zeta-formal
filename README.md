# zeta-formal

The RTL builds on fpga-zeta by Daniel Riquelme
([@driquelme](https://github.com/driquelme)), under the MIT [LICENSE](LICENSE).

The maintained RTL, host software, simulation tests, and formal harnesses live in
[`zeta/`](zeta/README.md). Use that directory for builds, tests, and JasperGold.
The legacy top-level source tree was copied to `zeta-exercise` before removal.

## Quick start

```sh
cd zeta
uv sync            # install Python deps (needs uv + Python >= 3.11)
make lint          # Verilator lint + ruff + mypy
make test          # cocotb tests under Verilator + Python unit tests
```

From the checkout root, `make lint`, `make test`, `make regress`, `make tables`,
and `make formal-lint` forward to `zeta/`. CI runs its checks in that directory.

## JasperGold

Launch JasperGold from `zeta/` and follow the
[compositional proof instructions](zeta/formal/em_compositional/README.md).
