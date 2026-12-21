# Introduction
vfox-bun is a plugin for [vfox](https://github.com/version-fox/vfox).
# Install
After installing vfox, run the following command to add the plugin:
```bash
vfox add bun
```
# Canary builds
Bun publishes one rolling canary build: the prerelease tagged `canary`, whose
archives are replaced with every new build. It has no immutable version of its
own, so it is a channel rather than a version, and `vfox search bun` lists the
stable `bun-vX.Y.Z` releases only.

Install it by name:
```bash
vfox install bun@canary -y
```
It installs under `v-canary`. A plain `vfox install bun@canary` then reports it
as already installed; refresh it to the build that is current now with:
```bash
vfox install bun@canary --reinstall -y
```
`--as` keeps a snapshot next to the rolling one, so a build you want to keep
does not move under your feet:
```bash
vfox install bun@canary --as canary-20261221 -y
vfox use bun@canary-20261221
```
Canary is not what `latest` installs, and `vfox search bun` never lists it.
