# AGENTS.md

## Required sync for features & bug fixes

Every new feature, user-facing behavior change, option/shortcut change, or bug fix must update all applicable docs in the same change before completion:

1. `CHANGELOG.md` — add an entry under `## [Unreleased]` (`### Added`, `### Changed`, or `### Fixed`).
2. `site/docs/index.html` — update the relevant documentation section(s). Leave `#changelog` for released versions only.
3. `site/index.html` — update when headline features, requirements, or screenshots change.
4. `README.md` — update when user-facing features, keyboard shortcuts, or build commands change.

## Cutting a release

1. Promote `## [Unreleased]` in `CHANGELOG.md` to the new version and release date.
2. Add that released version to `#changelog` at the bottom of `site/docs/index.html` (released versions only — omit `Unreleased`).

## Project guardrails

- **Xcode project generation**: `Pluck.xcodeproj` is generated and untracked. Register every new Swift file in `generate_xcodeproj.py` (`PBXBuildFile`, `PBXFileReference`, `PBXGroup`, and `PBXSourcesBuildPhase`).
- **Verification**: after Swift changes, run `make check-concurrency` (`-target arm64-apple-macosx12.0 -strict-concurrency=complete -warnings-as-errors`) and `make test` (ThreadSanitizer).
- **Website CSP (`site/_headers`)**: `site/` is static HTML/CSS/JS deployed on Cloudflare Pages with `style-src 'self'; script-src 'self'`. Put all styles in `site/styles.css` and all scripts in `site/app.js`, keeping HTML free of inline styles and inline scripts.

## Reference pointers

- Audio threading rules, CoreAudio boundaries, and PR workflow → `CONTRIBUTING.md`
- In-process AU hosting and plugin-switch relaunch constraints → `docs/plugin-loading.md`
- Plugin editor minimum sizes and resize invariants → `docs/plugin-editor-sizing.md`
- CoreMIDI UMP parsing and real-time forwarding architecture → `docs/midi-support.md`
- Website preview, screenshots, and Cloudflare Pages setup → `site/README.md`
