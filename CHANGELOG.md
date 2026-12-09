# Changelog

Notable changes to GitIsle. Releases follow [semantic versioning](https://semver.org).

## [0.5.3](https://github.com/ppazosp/gitisle/compare/v0.5.2...v0.5.3) (2026-12-09)


### Features

* close a draft or open PR, and revert a merged one, from its menu ([#117](https://github.com/ppazosp/gitisle/issues/117)) ([7f1c4d4](https://github.com/ppazosp/gitisle/commit/7f1c4d41942fffc1e40309d602d1625be656c1ba))

## [0.5.2](https://github.com/ppazosp/gitisle/compare/v0.5.1...v0.5.2) (2026-12-03)


### Bug Fixes

* the board and list merge in place; only a merge past the queue needs the PR's page ([#115](https://github.com/ppazosp/gitisle/issues/115)) ([bc566b7](https://github.com/ppazosp/gitisle/commit/bc566b715d9a6b0e0d784468e200bdc29cb01340))

## [0.5.1](https://github.com/ppazosp/gitisle/compare/v0.5.0...v0.5.1) (2026-12-03)


### Features

* a commit graph of your PRs, a third Activity layout beside List and Board ([#114](https://github.com/ppazosp/gitisle/issues/114)) ([abf3a40](https://github.com/ppazosp/gitisle/commit/abf3a40e10bab8b575812ab4ec27ea83a3ebe3f7))
* change a PR's state from the list and the board ([#112](https://github.com/ppazosp/gitisle/issues/112)) ([9447bbb](https://github.com/ppazosp/gitisle/commit/9447bbb61792929476d79fb93d3e371bbb15eb4a))

## [0.5.0](https://github.com/ppazosp/gitisle/compare/v0.3.12...v0.5.0) (2026-12-02)


### Features

* "What's new" after an update, a page per new feature ([#103](https://github.com/ppazosp/gitisle/issues/103)) ([7629e5a](https://github.com/ppazosp/gitisle/commit/7629e5a9c839bf3bae33868c36d064187f98305c))
* a failed Actions check opens to the end of its log ([#97](https://github.com/ppazosp/gitisle/issues/97)) ([a750161](https://github.com/ppazosp/gitisle/commit/a7501613c51c0e31c4fdf641429b8d9ec2ffd9d8))
* a PR's comments as a thread under its checks, with reactions and a box to add one ([#96](https://github.com/ppazosp/gitisle/issues/96)) ([d30878d](https://github.com/ppazosp/gitisle/commit/d30878d38727c2c2f40c1ce221a6f0c56d3f6ba2))
* change a PR's state from its page, with a press-and-hold merge ([#91](https://github.com/ppazosp/gitisle/issues/91)) ([1c3ef3a](https://github.com/ppazosp/gitisle/commit/1c3ef3a34bd79a82d3a8d43492f3d7aa63706f97))
* new app icon, the notch as an island with a check ring ([#94](https://github.com/ppazosp/gitisle/issues/94)) ([0545289](https://github.com/ppazosp/gitisle/commit/05452899244accebcacc19d400b5d6c1978b619b))
* re-run a PR's failed checks, and copy a branch name with a click ([#90](https://github.com/ppazosp/gitisle/issues/90)) ([adaea0b](https://github.com/ppazosp/gitisle/commit/adaea0beb841116bcc8fecabf713138fcbd668f4))
* share cards on the island, for one PR or several merged ones ([#100](https://github.com/ppazosp/gitisle/issues/100)) ([9c69265](https://github.com/ppazosp/gitisle/commit/9c692656ddc00fbb0a6ae042492aa8652becf755))
* smoother hover, scroll bars that show while scrolling, a quota bar, and a taller PR page ([#95](https://github.com/ppazosp/gitisle/issues/95)) ([5dee5b2](https://github.com/ppazosp/gitisle/commit/5dee5b21d6becfd5c23aa1e453438979a7d7ac35))


### Bug Fixes

* a folded stack's whole row opens it, with the outline stack icon ([#102](https://github.com/ppazosp/gitisle/issues/102)) ([0e6167f](https://github.com/ppazosp/gitisle/commit/0e6167f9d158c56c6cd5105ffbed17ddf51b6676))
* a GitHub server error retries a read once, then says what happened ([#104](https://github.com/ppazosp/gitisle/issues/104)) ([2d467a0](https://github.com/ppazosp/gitisle/commit/2d467a0346934b5d6751b21fb49cf54a671b533c))
* a PR page loads in three sections, and loading shows only the spinner ([#101](https://github.com/ppazosp/gitisle/issues/101)) ([4c407ac](https://github.com/ppazosp/gitisle/commit/4c407ac0c2461bc51377635f1f0ca03b7d29d6de))
* the quota bar runs from grey to amber to red, without green ([#99](https://github.com/ppazosp/gitisle/issues/99)) ([43d9b09](https://github.com/ppazosp/gitisle/commit/43d9b092097b18439cc4098f5ee4c8c01547a604))


### Performance Improvements

* read GitHub less, and waste less work ([#105](https://github.com/ppazosp/gitisle/issues/105)) ([c59c931](https://github.com/ppazosp/gitisle/commit/c59c931dd5d139ce973a30cf3ab6fa25feab8044))

## [0.3.12](https://github.com/ppazosp/gitisle/compare/v0.3.11...v0.3.12) (2026-12-01)


### Bug Fixes

* bigger text and controls in the island ([#93](https://github.com/ppazosp/gitisle/issues/93)) ([b11f081](https://github.com/ppazosp/gitisle/commit/b11f081d552b22625ff831132c9a9eb9a728afd6))
* hover labels in the island, clearer dropdowns and board columns, preview times ([#92](https://github.com/ppazosp/gitisle/issues/92)) ([f5ec315](https://github.com/ppazosp/gitisle/commit/f5ec315d0590cdfcf3ebcddee79daf8430d86cf9))
* live PR preview in its checks popover, clearer board columns ([#88](https://github.com/ppazosp/gitisle/issues/88)) ([81045b9](https://github.com/ppazosp/gitisle/commit/81045b940ca51ce8a4f1b776392ea8e634daf7d7))

## [0.3.11](https://github.com/ppazosp/gitisle/compare/v0.3.10...v0.3.11) (2026-12-01)


### Bug Fixes

* select all Activity statuses by default ([#86](https://github.com/ppazosp/gitisle/issues/86)) ([8a1506d](https://github.com/ppazosp/gitisle/commit/8a1506ddb778f4d5c9aab78f9bb79992f92b5bc7))

## [0.3.10](https://github.com/ppazosp/gitisle/compare/v0.3.9...v0.3.10) (2026-11-22)


### Bug Fixes

* restore Activity date filters ([#84](https://github.com/ppazosp/gitisle/issues/84)) ([a9b5d95](https://github.com/ppazosp/gitisle/commit/a9b5d95f93793442067eb06b5f95f1d657c0e34e))

## [0.3.9](https://github.com/ppazosp/gitisle/compare/v0.3.8...v0.3.9) (2026-11-22)


### Features

* search and page through Activity pull requests ([#82](https://github.com/ppazosp/gitisle/issues/82)) ([665fe3a](https://github.com/ppazosp/gitisle/commit/665fe3a2bc36987b835c990dbc8fd8c7030a266e))

## [0.3.8](https://github.com/ppazosp/gitisle/compare/v0.3.7...v0.3.8) (2026-11-22)


### Bug Fixes

* match selected Activity filter backgrounds ([#80](https://github.com/ppazosp/gitisle/issues/80)) ([575af54](https://github.com/ppazosp/gitisle/commit/575af549dcb31ab538e5b0b7aa78ac4f51e71d95))
* restore hover at the top screen edge ([#78](https://github.com/ppazosp/gitisle/issues/78)) ([10883f2](https://github.com/ppazosp/gitisle/commit/10883f2f8aea7c28e6feb82a45e7999320dd60ef))

## [0.3.7](https://github.com/ppazosp/gitisle/compare/v0.3.6...v0.3.7) (2026-11-21)


### Bug Fixes

* make Settings more compact ([#76](https://github.com/ppazosp/gitisle/issues/76)) ([2510de1](https://github.com/ppazosp/gitisle/commit/2510de19bd5267474649ca95368dfddc6063b4c2))

## [0.3.6](https://github.com/ppazosp/gitisle/compare/v0.3.5...v0.3.6) (2026-11-20)


### Bug Fixes

* bound Activity layout work during island animations ([#74](https://github.com/ppazosp/gitisle/issues/74)) ([dc3ccd7](https://github.com/ppazosp/gitisle/commit/dc3ccd74ce08df63ca614637c60cec38c94d99a8))
* remove Stats and agent usage tracking ([#73](https://github.com/ppazosp/gitisle/issues/73)) ([10c1f81](https://github.com/ppazosp/gitisle/commit/10c1f811fd8bbb0581928b39f225203151ec9689))

## [0.3.5](https://github.com/ppazosp/gitisle/compare/v0.3.4...v0.3.5) (2026-11-20)


### Bug Fixes

* exclude Activity states and smooth filter resizing ([#71](https://github.com/ppazosp/gitisle/issues/71)) ([b860607](https://github.com/ppazosp/gitisle/commit/b8606072c3a0b2bebcfb04f9f4227beeae8e907d))

## [0.3.4](https://github.com/ppazosp/gitisle/compare/v0.3.3...v0.3.4) (2026-11-19)


### Bug Fixes

* keep zero-count Activity filters selectable ([#67](https://github.com/ppazosp/gitisle/issues/67)) ([eebc00f](https://github.com/ppazosp/gitisle/commit/eebc00f046c555d92c057445d8a75170637b6939))
* open checks on click and deployment menus on hover ([#70](https://github.com/ppazosp/gitisle/issues/70)) ([162aa96](https://github.com/ppazosp/gitisle/commit/162aa96382c4aba5fdab976a4d1828bb3b52ee5b))
* reopen GitIsle after installing an update ([#68](https://github.com/ppazosp/gitisle/issues/68)) ([1ef1034](https://github.com/ppazosp/gitisle/commit/1ef1034d507b51b44aaa68cc8fe849bf37f1d832))

## [0.3.3](https://github.com/ppazosp/gitisle/compare/v0.3.2...v0.3.3) (2026-11-19)


### Bug Fixes

* expand pull request stacks by default ([#64](https://github.com/ppazosp/gitisle/issues/64)) ([58c1ec4](https://github.com/ppazosp/gitisle/commit/58c1ec433e6ab6d9c3fe6b80501983a199bdd895))
* sort Activity pull requests by latest activity ([#65](https://github.com/ppazosp/gitisle/issues/65)) ([4f5e821](https://github.com/ppazosp/gitisle/commit/4f5e821a43ae4c0ca9fa9a3231504313b062eaa9))

## [0.3.2](https://github.com/ppazosp/gitisle/compare/v0.3.1...v0.3.2) (2026-11-05)


### Bug Fixes

* Activity lists repositories by their newest activity ([#62](https://github.com/ppazosp/gitisle/issues/62)) ([3469890](https://github.com/ppazosp/gitisle/commit/346989038b8297a9ad12e7e31c9ef2c1c10420d5))

## [0.3.1](https://github.com/ppazosp/gitisle/compare/v0.3.0...v0.3.1) (2026-10-25)


### Bug Fixes

* the live bar shows a PR running checks like a merging one ([#58](https://github.com/ppazosp/gitisle/issues/58)) ([7ef61a8](https://github.com/ppazosp/gitisle/commit/7ef61a8c04f37afb60ed67742f60d331b3c18db8))

## [0.3.0](https://github.com/ppazosp/gitisle/compare/v0.2.2...v0.3.0) (2026-10-21)


### Features

* an activity row and inbox in the open island, and a cycling live bar ([#54](https://github.com/ppazosp/gitisle/issues/54)) ([bd2766c](https://github.com/ppazosp/gitisle/commit/bd2766c27258cb075da10fb1fb0f6b7ca9b0eb4e))


### Bug Fixes

* repositories order by the PRs the filters show ([#55](https://github.com/ppazosp/gitisle/issues/55)) ([550762c](https://github.com/ppazosp/gitisle/commit/550762cf9aa5d755038dae785776f166ee4d05db))

## [0.2.2](https://github.com/ppazosp/gitisle/compare/v0.2.1...v0.2.2) (2026-10-20)


### Features

* a PR's number links to it on GitHub ([#49](https://github.com/ppazosp/gitisle/issues/49)) ([29ebbe9](https://github.com/ppazosp/gitisle/commit/29ebbe91cc0aa5bd8376aff52861b6a5e939e973))
* Settings fits without scrolling, and every hover delay is yours ([#50](https://github.com/ppazosp/gitisle/issues/50)) ([1eedda4](https://github.com/ppazosp/gitisle/commit/1eedda4edec73d0bd60757897b9bd5384e76bddf))
* setup shows your screens, and how to make GitIsle yours ([#48](https://github.com/ppazosp/gitisle/issues/48)) ([ae07ec8](https://github.com/ppazosp/gitisle/commit/ae07ec81e885fa13c37484ebfcfd0339913dc1a2))


### Bug Fixes

* setup and Settings never freeze the island ([#47](https://github.com/ppazosp/gitisle/issues/47)) ([40bc145](https://github.com/ppazosp/gitisle/commit/40bc14523854e3395aaafc5b23f1b73c564459d5))

## [0.2.1](https://github.com/ppazosp/gitisle/compare/v0.2.0...v0.2.1) (2026-10-19)


### Features

* the island's own dropdowns replace native menus ([#45](https://github.com/ppazosp/gitisle/issues/45)) ([8b5004f](https://github.com/ppazosp/gitisle/commit/8b5004f6f24586491607a3aa0e52a30b8ff9b663))


### Bug Fixes

* Vercel previews show while they build ([#44](https://github.com/ppazosp/gitisle/issues/44)) ([ff4fdd2](https://github.com/ppazosp/gitisle/commit/ff4fdd251517b286560521bd0a87ca6ea94f3476))

## [0.2.0](https://github.com/ppazosp/gitisle/compare/v0.1.7...v0.2.0) (2026-10-18)


### Features

* a page for each PR, with the checks that failed and why ([#35](https://github.com/ppazosp/gitisle/issues/35)) ([446c9b6](https://github.com/ppazosp/gitisle/commit/446c9b600cc7ccd6fbb6453cfa6de6c09a08fac8))
* a PR's page shows its files beside its checks, and opens a file to its diff ([#40](https://github.com/ppazosp/gitisle/issues/40)) ([275884e](https://github.com/ppazosp/gitisle/commit/275884eab2d27ef10ab99cf8a818306ef40dcbd7))
* copy or save a share card for a merged PR ([#38](https://github.com/ppazosp/gitisle/issues/38)) ([4debb57](https://github.com/ppazosp/gitisle/commit/4debb571617d7d0c0779ba6e3bc9bfcedc0e62a3))
* open a PR's preview deploy from the island, and hear when it's ready ([#36](https://github.com/ppazosp/gitisle/issues/36)) ([2b4949e](https://github.com/ppazosp/gitisle/commit/2b4949e546c28b3502ae638b1667259937e1c957))
* PRs built on each other show as a stack ([#37](https://github.com/ppazosp/gitisle/issues/37)) ([5d1a7a5](https://github.com/ppazosp/gitisle/commit/5d1a7a54e075ae80b3762c33da752636b415dc50))


### Bug Fixes

* merging follows the merge queue, with its checks, a real start time, and failures ([#39](https://github.com/ppazosp/gitisle/issues/39)) ([fb0d55d](https://github.com/ppazosp/gitisle/commit/fb0d55d441b7e1c79dd983db2b04503611902c1b))

## [0.1.7](https://github.com/ppazosp/gitisle/compare/v0.1.6...v0.1.7) (2026-10-13)


### Features

* GitIsle tells you when one of your PRs is opened, as a new PR or a new draft, and when a draft is marked ready for review. Switch it off under Settings → Announce → New PR ([#32](https://github.com/ppazosp/gitisle/issues/32)) ([b49fb28](https://github.com/ppazosp/gitisle/commit/b49fb2891a0a27bbc49429dca1eabbe7319684d5))

## [0.1.6](https://github.com/ppazosp/gitisle/compare/v0.1.5...v0.1.6) (2026-10-13)


### Features

* Pick several repositories at once. Activity, the live bar, banners, and notifications all follow your pick ([#30](https://github.com/ppazosp/gitisle/issues/30)) ([733c572](https://github.com/ppazosp/gitisle/commit/733c572062da54c8c98715936606e958833320eb))


### Performance Improvements

* GitIsle uses about half as much of your GitHub API budget. A cheap check finds what changed before any full search, and PRs refresh less often while you're away from the Mac ([#29](https://github.com/ppazosp/gitisle/issues/29)) ([bbf7bcb](https://github.com/ppazosp/gitisle/commit/bbf7bcb385ea894c92d11937fb3405e7dbd2f020))

## [0.1.5](https://github.com/ppazosp/gitisle/compare/v0.1.4...v0.1.5) (2026-10-13)


### Bug Fixes

* GitIsle looks for updates every hour and when the Mac wakes ([#27](https://github.com/ppazosp/gitisle/issues/27)) ([f196982](https://github.com/ppazosp/gitisle/commit/f19698229c0ea80e7f1c940d9eafc443cdef828e))
* setup's buttons sit as close to the bottom as the app's footer ([#26](https://github.com/ppazosp/gitisle/issues/26)) ([b7f6d6f](https://github.com/ppazosp/gitisle/commit/b7f6d6f8be7422830221dcba8ef2e58098345af1))

## [0.1.4](https://github.com/ppazosp/gitisle/compare/v0.1.3...v0.1.4) (2026-10-13)

### Features

* GitIsle updates itself. When a new release is out, a blue download button appears at the bottom right of the island; click it to download, verify, and relaunch on the new version. Releases are signed, and GitIsle installs only updates that carry its signature. Builds from source update with `git pull`.
* Your own PRs announce when they're ready to merge: checks green, reviews done, nothing in the way. Switch it off under Settings → Announce.
* The refresh button now sits at the bottom left, next to when GitIsle last updated.

## [0.1.3](https://github.com/ppazosp/gitisle/compare/v0.1.2...v0.1.3) (2026-10-13)

### Bug Fixes

* Pressing a state filter in Activity (Draft, Open, Merging, or Merged) no longer quits GitIsle.

## [0.1.2](https://github.com/ppazosp/gitisle/compare/v0.1.1...v0.1.2) (2026-10-12)

### Features

* Displays without a notch, such as external monitors, get a drawn notch that the island grows out of.

### Bug Fixes

* Setup's buttons no longer crowd the island's rounded corners.

## [0.1.1](https://github.com/ppazosp/gitisle/compare/v0.1.0...v0.1.1) (2026-10-12)

### Features

* Step-by-step setup inside the island on first launch.
* PRs that are moving refresh every 10 seconds, and new PRs show up within a minute.
* Settings save as you change them.
* A branded disk image and a shorter install command.

## 0.1.0 (2026-10-12)

- A new app icon and logo.
- Install with a one-line script, a Homebrew cask, or a DMG from GitHub releases.
- Contributor guide, code of conduct, security policy, and issue templates.
- The island lives in the notch: invisible at rest, live while your PRs merge
  or run checks, and a banner for merges, failed checks, review requests, and
  merges starting.
- Activity shows PRs by repository or as a board of GitHub states, with
  filters for state, "needs you", repository, and time.
- Stats show GitHub activity and local Claude Code and Codex usage, with
  several chart styles and euros or dollars.
- Settings live inside the island; right-click it to quit.
