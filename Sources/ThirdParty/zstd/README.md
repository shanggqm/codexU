# Zstandard decoder

Pinned upstream: https://github.com/facebook/zstd/tree/v1.5.7 (BSD license in LICENSE).
`zstddeclib.c` is the unmodified output of upstream
`build/single_file_libs/create_single_file_decoder.sh` at that tag. Only the
portable decoder is included; no Homebrew, executable, dynamic library, network
fetch or compression support is needed at build/run time.

`decoder.c` is the local fd-to-fd adapter: 64 KiB input/output buffers, 64 MiB
maximum decode window, 1 GiB output and four-second deadline per source. It
validates complete/concatenated frames and rejects corrupt or truncated input.
Decoded output goes to an immediately unlinked temporary file in the isolated
reader; the OS releases it even if the reader is killed. At most two readers
hold one decoded source each. Swift translates errors into explicit coverage
states; unsupported future formats never become fabricated zero usage.
