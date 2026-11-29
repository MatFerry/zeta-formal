# Offline bundles

[fpga-zeta-986a861-offline.tar](fpga-zeta-986a861-offline.tar)
contains the complete tracked `zeta/` and top-level `rtl/` trees at
commit `986a861`, plus the four generated Euler–Maclaurin ROM files in
`zeta/sim_build/zeta_formal/`.

[SHA-256](fpga-zeta-986a861-offline.tar.sha256) · [MD5](fpga-zeta-986a861-offline.tar.md5)

On Unix, verify and unpack the bundle from the directory containing both files.

```sh
sha256sum -c fpga-zeta-986a861-offline.tar.sha256
tar -xf fpga-zeta-986a861-offline.tar
cd fpga-zeta-986a861/zeta
jg
```

In the JasperGold GUI console, run the small dataflow check.

```tcl
source run.tcl
```

The standalone JasperGold launcher can use the ROMs provided in the bundle.
See the [standalone launcher instructions](../zeta/formal/euler_maclaurin/README.md)
and [compositional suite instructions](../zeta/formal/em_compositional/README.md).
