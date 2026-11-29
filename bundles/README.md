# Offline bundles

[fpga-zeta-516210a-offline.tar](fpga-zeta-516210a-offline.tar)
contains the complete tracked `zeta/` and top-level `rtl/` trees at
commit `516210a`, plus the four generated Euler–Maclaurin ROM files in
`zeta/sim_build/zeta_formal/`.

[SHA-256](fpga-zeta-516210a-offline.tar.sha256) · [MD5](fpga-zeta-516210a-offline.tar.md5)

On Unix, verify and unpack the bundle from the directory containing both files.

```sh
sha256sum -c fpga-zeta-516210a-offline.tar.sha256
tar -xf fpga-zeta-516210a-offline.tar
cd fpga-zeta-516210a/zeta
```

The standalone JasperGold launcher can use the ROMs provided in the bundle.
See the [standalone launcher instructions](../zeta/formal/euler_maclaurin/README.md)
and [compositional suite instructions](../zeta/formal/em_compositional/README.md).
