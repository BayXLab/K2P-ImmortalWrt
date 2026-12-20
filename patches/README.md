# Custom Source Patches

Place custom `.patch` files targeting the `immortalwrt/` source tree in this directory.

- **Format**: Unified diffs applicable with `patch -p1` relative to the `immortalwrt/` root directory (e.g., `a/...` and `b/...`).
- **Order**: `scripts/diy-part2.sh` applies `patches/*.patch` in `LC_ALL=C` filename order.
- **Timing**: Runs after `./scripts/feeds install` and before `scripts/singbox-trim.sh` and `make defconfig`.
- **Re-runs**: `diy-part2.sh` checks `patch -R --dry-run` before applying so already-applied patches are skipped idempotently.
- **CI trigger**: Only `patches/*.patch` triggers a CI build (editing this `README.md` does not).
