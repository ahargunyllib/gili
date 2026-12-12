# Gili

A living notch for my MacBook Air, built from scratch in Swift. *Gili* is the Sasak word for a small island.

Gili turns the black notch into a small island. While it's closed, it shows what's happening right now (a song, a prayer countdown, a download). Hover over it and it opens into pages: music, files, AI usage, markets, notes and tools.

**Status:** milestone M0 (the shell) in progress. See [PRODUCT.md](PRODUCT.md).

## Build from source

Gili targets macOS 15+ on a notched Apple silicon MacBook, built with Xcode 26.

```sh
make run
```

This builds the Debug app into `build/`, quits the running copy and opens the new one. To keep a copy in `/Applications`, where Spotlight finds it, run `make install`. Gili has no Dock icon: look for it in the notch and in the menu bar. See [CONTRIBUTING.md](CONTRIBUTING.md) for the other commands.
