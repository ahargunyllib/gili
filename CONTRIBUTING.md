# Contributing

## Set up

You need macOS 15 or later on a notched Apple silicon MacBook, and Xcode 26.

| Command | What it does |
|---|---|
| `make build` | Builds the Debug app into `build/Build/Products/Debug/Gili.app`. |
| `make test` | Builds and runs the unit tests in `GiliTests/`. |
| `make run` | Builds, quits the running Gili, and opens the new build. |
| `make render` | Builds, then draws every island state with made-up data into PNG files in `build/renders/`. `OUT=<folder>` picks another folder. |
| `make install` | Builds, quits the running Gili, copies the build to `/Applications`, and opens it there. |
| `make clean` | Deletes `build/`. |

You can also open `Gili.xcodeproj` in Xcode and run the `Gili` scheme.

### Run or install

Use `make run` to try a change, and `make install` when you want that build as your everyday Gili.

- **Spotlight** finds only the copy in `/Applications`. Gili has no Dock icon and no window: look for it in the notch and in the menu bar.
- **Launch at login** opens the app from where it was when you turned the setting on. Turn it on from the copy in `/Applications`, so `make clean` doesn't break it.
- **Both copies** have the same bundle id. `make run` quits the installed Gili too, and it stays closed until you open it again or log in.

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

For `make render`, give the widget a `loadSample()` that fills its service with made-up data. Render mode never starts widgets, and it uses empty settings and files, so a widget without a sample shows its empty state. A page that reads outside data when it appears, like Notes reading its folder, must skip that read while it shows the sample.

## Release

Release once per milestone, after you have used it for a few days. M0 is `v0.1.0`, M1 is `v0.2.0`, and so on. A fix between milestones is a patch, for example `v0.2.1`.

1. Run the **Release** workflow: `gh workflow run release.yml -f version=0.2.0`. To release an older commit on `main`, add `-f ref=<sha>`.
2. The workflow tags the commit, writes the notes from the PR titles with [git-cliff](cliff.toml), and creates the GitHub Release.

The [Releases page](https://github.com/ahargunyllib/gili/releases) is the changelog. A release has no download: signing for others is a non-goal, so build it yourself. `make build` stamps the latest tag as the version and the commit count as the build number. A build from Xcode shows the version in the project file instead.

To preview the notes: `git cliff --unreleased --tag v0.2.0`.
