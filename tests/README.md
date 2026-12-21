# Tests

The hook tests use vfox's local plugin runner (vfox >= 1.1.1):

```bash
vfox plugin test .
```

`tests/canary_test.lua` stubs the GitHub API with canned release pages and
stubs `io.popen`, so it checks the version list and the canary channel without
network access or host commands: only `bun-vX.Y.Z` tags with an archive for the
platform are versions, `canary` is resolved by its own tag in one request, and
`latest` stays the newest stable release.

`tests/platform_matrix_test.lua` feeds simulated host probes into the real
detection code and checks every asset Bun v1.5.0 publishes (musl, AVX2
baseline, Rosetta 2, ARM64 Windows, an x64 vfox emulated on ARM64 Windows),
plus the error for hosts Bun has no build for. It replaces `io.popen` and the
`/etc/alpine-release` check (`io.open`) as well.

The install tests stub `os.execute`, so they do not create files or download
Bun; the platform-specific command is covered for Unix (`ln`) and Windows
(`mklink`/`copy`).

For an end-to-end check against a real installation, register this repository
as a plugin in a throw-away vfox home and install a Bun release:

```bash
export VFOX_HOME=/tmp/vfox-bun-test-home
zip -qr /tmp/bun-plugin.zip . -x '.git/*' -x 'tests/*'
vfox remove -y bun || true
vfox add bun --source /tmp/bun-plugin.zip
vfox install bun@1.3.3 -y
vfox exec bun@1.3.3 -- bunx --version
```

`bunx` must exist next to `bun` in the SDK directory. Existing installs made
before this fix need `vfox install bun@1.3.3 --reinstall -y` (or a fresh
install) so that `PostInstall` runs again.

The canary channel needs an unauthenticated GitHub API request of its own, so
the end-to-end check for it looks like this:

```bash
vfox install bun@canary -y
vfox exec bun@canary -- bun --version
vfox install bun@canary --reinstall -y   # refresh to the build current now
```
