# libvpx (vendored, VP9 decoder only)

Source: https://github.com/webmproject/libvpx at `v1.15.2`, configured with `--target=generic-gnu` and
decoder-only options (see `scripts/update-libvpx.sh`). `config/` holds the generated headers and `vpx_config.c`.
`shim/` is Tributary's own C facade (`CVPXShim.h`), the only header Swift sees.

Regenerate with `scripts/update-libvpx.sh <tag>`; don't edit the libvpx files by hand.
