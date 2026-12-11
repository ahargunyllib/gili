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

### Signing

macOS remembers permissions (Keychain, Screen Recording, Automation, Location) by code signature. Ad-hoc signing changes the signature on every build, so the prompts would come back after each rebuild. So every build is signed with one stable identity: the owner's Apple Development certificate, team `W357R45696`.

- **First build:** macOS asks whether `codesign` may use the key. Enter your login password and click **Always Allow**.
- **Check:** `codesign -d -r- build/Build/Products/Debug/Gili.app` names the certificate, not a hash, so the requirement stays the same across builds.
- **Without that certificate:** sign with your own team, `make run XCODEFLAGS="DEVELOPMENT_TEAM=<your team>"`, or ad-hoc, `make run XCODEFLAGS="CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM="`. With ad-hoc, the permission prompts come back after each build.
- **CI** builds with `CODE_SIGNING_ALLOWED=NO`.

The project uses folder-synced groups: every file under `Gili/` is part of the app target, and every file under `GiliTests/` is part of the test target. To add a file, create it in the right folder. You don't need to edit the project file.

## Make a change

1. Create a branch from `main`, named `type/short-name`.
2. Make the change, with the docs it affects.
3. Open a pull request with a Conventional Commits title, for example `feat(nowplaying): show album art in peek`. Squash merge it.

## Add a widget

1. Create `Gili/Widgets/<Name>/` with a class that conforms to `GiliWidget`. Copy [ClockWidget.swift](Gili/Widgets/Clock/ClockWidget.swift) as a start.
2. Add one line for it in [WidgetRegistry.swift](Gili/Widgets/WidgetRegistry.swift). The list order is the tab order.

Keep data in an `@Observable` service that the widget owns, show pops with `island.pop(_:)`, and store settings and files through `WidgetStorage`. See PRODUCT.md, section **Widgets**.
