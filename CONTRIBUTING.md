# Contributing

## Set up

You need macOS 15 or later on a notched Apple silicon MacBook, and Xcode 26.

| Command | What it does |
|---|---|
| `make build` | Builds the Debug app into `build/Build/Products/Debug/Gili.app`. |
| `make test` | Builds and runs the unit tests in `GiliTests/`. |
| `make run` | Builds, quits the running Gili, and opens the new build. |
| `make clean` | Deletes `build/`. |

You can also open `Gili.xcodeproj` in Xcode and run the `Gili` scheme.

The project uses folder-synced groups: every file under `Gili/` is part of the app target, and every file under `GiliTests/` is part of the test target. To add a file, create it in the right folder. You don't need to edit the project file.

## Make a change

1. Create a branch from `main`, named `type/short-name`.
2. Make the change, with the docs it affects.
3. Open a pull request with a Conventional Commits title, for example `feat(nowplaying): show album art in peek`. Squash merge it.
