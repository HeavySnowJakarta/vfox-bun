# Introduction
vfox-bun is a plugin for [vfox](https://github.com/version-fox/vfox).
# Install
After installing vfox, run the following command to add the plugin:
```bash
vfox add bun
```

# Supported platforms

The plugin picks the asset Bun publishes for the current host, so it follows
upstream's build matrix rather than a fixed list:

| Host | Asset |
| --- | --- |
| macOS arm64 | `bun-darwin-aarch64.zip` |
| macOS x64 | `bun-darwin-x64.zip`, `bun-darwin-x64-baseline.zip` when the CPU lacks AVX2 |
| Linux x64 (glibc) | `bun-linux-x64.zip`, `bun-linux-x64-baseline.zip` without AVX2 |
| Linux x64 (musl) | `bun-linux-x64-musl.zip`, `bun-linux-x64-musl-baseline.zip` without AVX2 |
| Linux arm64 | `bun-linux-aarch64.zip`, `bun-linux-aarch64-musl.zip` on musl |
| Windows x64 | `bun-windows-x64.zip`, `bun-windows-x64-baseline.zip` without AVX2 |
| Windows arm64 | `bun-windows-aarch64.zip` |

Details:

- musl hosts are detected through `/etc/alpine-release` or `ldd --version`.
- x64 processes running on Apple Silicon (Rosetta 2) or on ARM64 Windows get
  the native aarch64 build, matching Bun's own installers.
- The AVX2 probe is best effort. When it cannot answer (for example on Windows
  PowerShell older than 7 with a locked-down .NET install), the regular build
  is installed, which is also what Bun's asset names point to for current
  releases.
- Bun publishes no builds for FreeBSD, Android, 32-bit or armv7 Linux. Such
  hosts fail with an explicit "no release build is available" error instead of
  an empty version list.
