# AGENTS.md

## Project

Gili is a personal macOS notch app: the notch becomes a small island that shows what's happening now and opens into widget pages. [PRODUCT.md](PRODUCT.md) is the spec. Read it before any design or scope decision. If code and PRODUCT.md disagree, ask the owner before diverging.

## Code

- Follow the widget architecture in PRODUCT.md. Each feature is one widget in its own folder, registered with one line in `WidgetRegistry.swift`. Data lives in `@Observable` services, not views. Pops go through `Island`, never the window.
- Respect the non-goals and the milestone order: M0 (the shell) first, then M1, M2, and so on. Build only the simple, normal path, and log edge cases in the backlog.
- Build from scratch. Never fork another notch app, and never add a notch or island UI library. Other projects are references only.
- Swift 6 with strict concurrency, SwiftUI and AppKit. Add no dependency unless writing it yourself clearly costs more.
- Other apps' data is read-only. Never write to the T3 cache or to Claude Code's Keychain token: no refresh, no rewrite.

## Workflow

- Branch from `main` as `type/short-name`, for example `feat/now-playing` or `docs/prayer-method`.
- Every pull request has a Conventional Commits title: `type(scope)!: what changed`. Types: `feat`, `fix`, `perf`, `refactor`, `test`, `docs`, `build`, `ci`, `chore`, `revert`. Pull requests are squash merged.
- CI must pass: `PR title`, `Secret scan` and `Ready` (the Xcode build, from M0 on).
- Commits and pull requests carry the owner's authorship only: no `Co-Authored-By` trailer for an AI tool and no "Generated with" line. Put this rule in the brief of any session or subagent you start.
- Write pull request descriptions with [.github/pull_request_template.md](.github/pull_request_template.md).

## Writing

Write docs in plain English: short sentences, active voice, one term per concept. Link with relative Markdown links.

## Agent skills

### Issue tracker

Issues live in GitHub Issues for `ahargunyllib/gili`, through the `gh` CLI. See [docs/agents/issue-tracker.md](docs/agents/issue-tracker.md).

### Triage labels

The five default labels: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See [docs/agents/triage-labels.md](docs/agents/triage-labels.md).

### Domain docs

Single-context: one `GLOSSARY.md` and `docs/adr/` at the repo root. See [docs/agents/domain.md](docs/agents/domain.md).
