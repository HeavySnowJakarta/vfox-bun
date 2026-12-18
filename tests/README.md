# Tests

The hook tests use vfox's local plugin runner (vfox >= 1.1.1):

```bash
vfox plugin test .
```

They stub `os.execute`, so they do not create files or download Bun. The
platform-specific command is covered for Unix (`ln`) and Windows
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
