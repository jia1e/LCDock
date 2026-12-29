# Contributing

Thanks for considering a contribution to LCDock.

- Open an issue before making a large behavioral change. Include the
  LiveContainer version, iOS version, and device model for bugs.
- Keep changes focused. The plugin supports the LiveContainer **main**
  multitasking implementation; compatibility fixes should avoid modifying
  LiveContainer itself.
- Update `CHANGELOG.md` for user-visible changes.
- The technical docs are in [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) and
  [`docs/BUILDING.md`](docs/BUILDING.md).
- Run `scripts/build.sh` (or let CI build) before opening a pull request.
  Device testing is welcome and should be mentioned if performed.

By contributing, you agree that your contributions are licensed under the
project's AGPL-3.0 license.
