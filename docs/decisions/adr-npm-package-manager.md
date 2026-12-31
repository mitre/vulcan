# ADR: npm as Vulcan's JavaScript Package Manager

**Status:** Accepted (2026-12-29)
**Date:** 2026-12-29
**Deciders:** Aaron Lippold (npm, 2026-12-20; confirmed against pnpm, 2026-12-29)
**Branch:** `chore/npm-move`, from `master`; one pull request

Evidence markers: **(V)** verified, with how it was checked; **(U)** not verified.

## Context

Vulcan installs its JavaScript packages with Yarn 4: the application at the repository root (Vue 2)
and the documentation site in `docs/` (Vue 3), each with its own lockfile. Yarn is also part of the
container image, continuous integration, the Git hooks, the asset build and the guides. 58 tracked
files name it.

Forces:

* **The RPM.** Vulcan will be packaged for Enterprise Linux 8, 9 and 10. As in Fedora's build
  system, that build has no network and uses the distribution's tools. Red Hat ships npm with its
  Node.js on all three releases, and neither Yarn 4 nor pnpm. **(V)** repositories of UBI and EPEL
  read 2026-12-29; EPEL has Yarn 1.22 only.
* **The references.** Red Hat's `pcs` package, the model for Vulcan's RPM, builds its web interface
  with npm. **(V)** its lockfile and spec. Heimdall is moving to npm.
* **An extra tool to pin.** Yarn is a separate download with its own version and checksum in mise,
  the Dockerfile and a consistency test. npm comes with Node.js.
* **Heroku** picks the package manager from the lockfile it finds. **(V)** its documentation and
  build scripts.

## Decision

npm is the only package manager, for the application, the documentation site, continuous integration,
the container image and Heroku. Package versions stay the same except where "Version changes" says
otherwise.

1. **Two separate packages, each with its own `package-lock.json`.** No workspaces.
2. **mise stays** and loses its Yarn entry. npm's version is the one Node.js brings.
3. **Installs are strict.** Automated installs use `npm ci --strict-allow-scripts`. `.npmrc` sets
   `strict-peer-deps` and `engine-strict`. Only `vue-demi` may run its install script, as today.
4. **Build tools are `dependencies`,** not `devDependencies`, in both packages, so that no deployment
   removes them before the assets and the documentation site are built.
5. **Every package the code imports is declared.**
6. **A check keeps Yarn out** of the scripts, the workflows and the documentation.

## Alternatives considered

### Alternative A: Stay on Yarn 4 (do nothing)

* **Pros:** no work and no risk; Yarn 4 installs the build tools whatever `NODE_ENV` says.
* **Cons:** the RPM build would have to supply Yarn itself; Vulcan and Heimdall would differ; Yarn
  stays one more tool to pin and check.
* **Why rejected:** the distribution does not ship it.

### Alternative B: pnpm

* **Pros:** faster repeated installs, less disk space for each worktree, and stricter about packages
  that are used without being declared. Grafana moved to it in October 2026 for speed and disk space,
  and Discourse uses it. **(V)** Grafana's pull request 135867 and Discourse's lockfile.
* **Cons:** it is in no Enterprise Linux, EPEL or Fedora repository, so the RPM build would have to
  supply it, the same problem as Yarn.
* **Why rejected:** its gains are for developers of large projects; the cost falls on every RPM
  build. Without the RPM it would be a serious option.

### Alternative C: npm workspaces

* **Pros:** one install and one lockfile; Heimdall does this.
* **Cons:** npm put `vitepress-openapi`, `@vitejs/plugin-vue` and `mermaid` in the root
  `node_modules`, next to Vue 2, though two of them need Vue 3. **(V)** tried 2026-12-28.
* **Why rejected:** Heimdall is a monorepo. Vulcan is one application and one documentation site.

### Alternative D: Keep the build tools in `devDependencies` and change how Rails installs

* **Pros:** `package.json` keeps the split that `jsbundling-rails` sets up.
* **Cons:** it needs a Rake override in Vulcan. It works. **(V)** tried 2026-12-29.
* **Why rejected:** Mastodon, login.gov, Forem, Greenlight and Quepid list their build tools as
  `dependencies`, which needs no code. **(V)** their `package.json` files.

## Consequences

**What becomes easier:**

* The RPM builds the JavaScript with the distribution's own tool.
* One tool fewer to install, pin and check. The Dockerfile loses a download.
* Vulcan and Heimdall work the same way.
* `node-gyp` and `tar`, which Yarn adds and Vulcan does not use, leave the tree.

**What becomes harder:**

* npm's lockfile repeats the application's version, so a release has one more file to update.
* The version of `sass` is written twice, in `dependencies` and in an override.
* npm installs peer dependencies that Yarn only mentioned, so a new one can appear in an update.

**Risks:**

* **Heroku changes by itself** at the first deployment after the merge. The sequence was acted out
  on one machine; only a real deployment proves it. *Mitigation:* the owner watches that deployment,
  and "Undo" is one revert.
* **Open pull requests that change `yarn.lock` conflict.** *Mitigation:* Dependabot opens its own
  again.
* **Old `node_modules` folders** confuse a first install. *Mitigation:* the setup guide says to
  delete both and run `npm ci`.

**Undo:** revert the pull request. Yarn's files come back with it, and Heroku and the image use Yarn
again at the next build. No data is involved.

## Evidence

Scratch copies of commit `da082592`, Node 24.22.2, npm 11.19.1, arm64, 2026-12-29.

| Question | Result |
|---|---|
| Does a strict install work? | **(V)** Yes, for both packages, and it leaves the lockfile alone |
| Is the built application the same? | **(V)** All 74 files are byte-identical to the Yarn build |
| Is the documentation site the same? | **(V)** 148 of 1062 files differ, the same 148 that differ between two Yarn builds (random ids) |
| Do the tests pass? | **(V)** Vitest: 3777 passed. ESLint: no findings |
| Does Heroku's sequence work? | **(V)** Acted out locally on 2026-12-30, with the build tools of both packages in `dependencies` and `NODE_ENV=production` in both steps: 73 asset files identical, 236 documentation pages |
| Does the container image work? | **(V)** Both targets build. The production image is 587 MB, as with Yarn; it starts, and the sign-in page and the documentation load |
| amd64, GitHub's runners, a real Heroku deployment | **(V)** After the push, on 2026-12-30: see [What was built](#what-was-built-2026-12-30) |
| A real release | **(U)** |

What the trials found, and what the plan does about it:

1. With `NODE_ENV=production` set on the application, npm leaves out `devDependencies`, and the asset
   build and the documentation build fail on Heroku; with Yarn 4 they work. Decision 4 covers both.
2. The navbar imported `semver` without declaring it. It is declared now. `@shikijs/langs` and
   `@shikijs/themes` have the same fault.
3. npm's download cache landed in the image and added 94 MB, because the home folder there is
   `/rails`. The cache becomes a build mount in the two steps that install packages.
4. npm adds `sass-embedded`, a compiled program that the build does not use, because
   `esbuild-sass-plugin` asks for it. An override gives the plugin `sass` in its place.
5. npm fetched newer versions of peer dependencies, because Yarn records those only as a range. The
   conversion ties each range to the version Yarn installed.
6. `npm ci` accepts a lockfile with an older application version, but the next `npm install`
   rewrites it. The release task updates both files.

### What Yarn does today, and what does it in npm

| Yarn feature in use | npm counterpart |
|---|---|
| `resolutions` in both `package.json` files | [`overrides`](https://docs.npmjs.com/cli/v11/configuring-npm/package-json/#overrides). npm refuses one that differs from a direct dependency's own range, so the ranges of `vite` and `lodash` are raised to match |
| `enableScripts: false` in `.yarnrc.yml`, with `dependenciesMeta.vue-demi.built` | [`allowScripts`](https://docs.npmjs.com/cli/v11/commands/npm-ci/) in `package.json`, with `--strict-allow-scripts` |
| `nodeLinker: node-modules` in `.yarnrc.yml` | None needed: a `node_modules` folder is npm's [default](https://docs.npmjs.com/cli/v11/using-npm/config/) |
| `yarn install --immutable` | [`npm ci`](https://docs.npmjs.com/cli/v11/commands/npm-ci/), which exits with an error when the lockfile and `package.json` disagree |
| `packageManager` and the mise entry | None needed: npm's version comes with the pinned Node.js |
| The checksummed Yarn download in the image | None needed: npm is inside the Node.js archive, whose checksum the Dockerfile checks |
| The `bin/yarn` wrapper | None: it finds the real Yarn when `bin/` is first on `PATH`; there is no `bin/npm` to confuse |
| Yarn's package cache in continuous integration and the image | npm's [cache](https://docs.npmjs.com/cli/v11/commands/npm-cache/) |
| `yarn npm audit --all --recursive` | [`npm audit`](https://docs.npmjs.com/cli/v11/commands/npm-audit/), which covers the whole tree |

### Installing without a network, for the RPM

The RPM build has no network. The packages reach it as npm's cache folder, filled beforehand:

1. With a network: `npm ci --cache DIR` downloads every package in the lockfile into `DIR` and checks
   each one against the lockfile's checksum.
2. In the RPM build: `npm ci --offline --cache DIR` installs from it. With
   [`offline`](https://docs.npmjs.com/cli/v11/using-npm/config/), npm makes no network request.

**(V)** tried 2026-12-29 in a container with its network off: 523 packages installed, and the 73 files
of the application build are identical to the Yarn build. With an empty cache the install fails and
names the package. Heimdall's RPM does it this way; `pcs` supplies an installed `node_modules` folder
in its place. The RPM's own work chooses between them.

### Version changes

* `@pinia/testing` 2.0.2 to 0.1.7, the line that accepts Vulcan's Pinia 2.
* `vue-loader` is removed. Nothing uses it, and npm would add about 80 packages for it.
* `sass` stays at 1.107.1.
* `image-size` 0.5.5 to 0.5.4, an optional package under `less`: hold it, or say why it moves.
* Patch versions of some indirect packages. The version report lists each one.

## Implementation plan

### Scope

**In scope:** everything in the appendix.

**Out of scope:** building the RPM's JavaScript bundle, and which esbuild the RPM build uses; Vue or Bootstrap
upgrades; any version change not listed above.

### Quality standards (inherited by every card)

* **Use what npm and Rails provide.** `overrides`, `allowScripts` and `npm ci` before a script;
  `SKIP_YARN_INSTALL`, as in Rails' own Dockerfile template, before a changed Rake task.
* **Port before inventing.** Heimdall's pull request 9188 is the pattern for the settings and the
  check. A departure from it is the first thing reported.
* **Compare, do not assume.** A step that must not change the product shows that the built files are
  identical, or explains each difference.
* **Verification commands come from continuous integration.**
* **Test first.** The consistency spec, the documentation-build spec and the version spec change
  before the code they describe.
* **Security.** No install script runs unless it is on the list. No download without a checksum.

### Shared pieces (built once)

* The lockfile conversion and the version report: used for both packages.
* `spec/config/toolchain_version_consistency_spec.rb`: the one place that says how packages are
  installed in the image and in continuous integration.

### Phase 1: Prepare, still on Yarn (2 points; start here)

* [ ] `@shikijs/langs` and `@shikijs/themes` are declared.
* [ ] `esbuild`, `esbuild-sass-plugin`, `esbuild-vue`, `sass` and `@redocly/cli` are in `dependencies`.
* [ ] `vue-loader` is gone.
* [ ] The built files are identical before and after.

**Verification:** `yarn install --immutable && yarn build && yarn test:unit && yarn lint:ci`

### Phase 2: Switch the package manager (5 points; after Phase 1)

* [ ] The changed specs fail first, then pass.
* [ ] A fresh clone installs, builds and passes every test with npm.
* [ ] `sass-embedded` is not a compiled program in either lockfile.
* [ ] `rake version:sync` updates `package.json` and `package-lock.json`, and `version_spec.rb` checks both.
* [ ] The version report explains every difference from Yarn, for both packages.
* [ ] The Git hooks fail, rather than change the lockfile, when it is out of date.

**Verification:** `npm ci --strict-allow-scripts && npm run build && npm run test:unit && npm run lint:ci && bin/parallel_rspec spec/`

### Phase 3: Continuous integration (3 points; after Phase 2)

* [ ] The setup action, `ci.yml` and `docs.yml` use npm. The other workflows do not use Node.js and do not change.
* [ ] npm's download folder is cached, keyed on both lockfiles.
* [ ] The commands of the workflows work. The run on GitHub is part of Phase 7.

**Verification:** `actionlint && bundle exec rspec spec/config/toolchain_version_consistency_spec.rb`

### Phase 4: Container image (3 points; after Phase 2)

* [ ] The Yarn download and its two build arguments are gone.
* [ ] Both targets build. The production image has the assets and the size of the Yarn one.
* [ ] The image check fails if npm's cache is in the image, shown by a deliberate break.
* [ ] The application starts from the production image and the sign-in page loads.

**Verification:** `docker build --target production .` and `docker build --target development .`

### Phase 5: Documentation (3 points; after Phases 3 and 4)

* [ ] The project's Markdown files and `docs/site` name Yarn only in records of past work, listed in the appendix.
* [ ] The changed commands were run, apart from those that need Heroku, a bare-metal host or a release.
* [ ] The setup guide says how to move an existing checkout to npm.
* [ ] The documentation site builds with no dead link.

**Verification:** `npm run docs:build`

### Phase 6: The check that keeps Yarn out (2 points; after Phase 5)

* [ ] One example in the consistency spec finds the word in any current file. It replaces the port of
  Heimdall's script (decided 2026-12-30): the same spec already covers the lockfiles and the installs in
  the scripts, the hooks, the image and the workflows.
* [ ] It also reads the project's Markdown files and `docs/site`, without the release notes of past versions.
* [ ] It passes on the branch, and fails on a planted Yarn command in a script, a workflow and a documentation page.

**Verification:** `bundle exec rspec spec/config/toolchain_version_consistency_spec.rb`

### Phase 7: Whole-branch proof (2 points; last)

* [ ] The full RSpec and Vitest suites, the documentation site's browser tests and both image targets pass.
* [ ] The application is signed in to and used in a browser.
* [ ] Every job on the pull request is green, and a later run restores npm's cache.
* [ ] A dated note in this ADR says what was built and what differs from it.

**After the merge:** watch the first deployment to staging. Then `feat/rpm-packaging` takes `master` in and
updates the comments in `mise.ruby33.toml` and `mise.ruby40.toml`.

## What was built (2026-12-30)

All six decisions are in place, on the branch `chore/npm-move`. What differs from the plan:

* **The check that keeps Yarn out** is one example in the consistency spec, not a port of Heimdall's
  script.
* **The documentation site's build tools** moved to `dependencies` as well. The first trial had installed
  that site with an extra option, which hid that its build fails with `NODE_ENV=production`.
* **The Git hooks** install a package only when its `package.json`, lockfile or npm settings changed, or
  when it has no finished install, because `npm ci` empties `node_modules` each time. They look at both
  packages. The development container does the same for the application's package when it starts.
* **An npm older than 11.19 is refused,** through `devEngines` in both packages. It does not know
  `allowScripts` and would run every install script. npm 10.8 and older ignore `devEngines` too, but no
  Node.js 24 release brings one. The Node.js release line stands there as well, because npm no longer checks
  `engines` in a package that has `devEngines`; `mise.toml` tells mise to keep to `.nvmrc`. `engines.npm` is
  not used: Heroku answers a range there by installing the newest npm that fits.
* **The setup guide** does not ask to delete `node_modules` first, because `npm ci` does that. It says to
  remove both folders only if an install still fails.
* **`docs/.npmrc`** is new: npm reads the settings of the package it installs.
* **The npm settings of both packages set `strict-allow-scripts` too.** The option in the scripts and in CI
  does not reach a plain `npm ci`, which developers and Heroku run; there npm would run an unapproved
  install script with a notice only.
* **CI** also runs its checks when only the documentation site's packages, its configuration or a workflow
  change, and builds that site again when any of its sources changes. The published site is also built again
  when the tool that writes its API reference changes. These gaps are older than this move. A change to
  documents alone still does not start them, so the check for old Yarn commands runs with the next change.
* **`image-size` stays at 0.5.5.** npm had moved it because that version is marked deprecated.
* **`semver` moved to 7.8.6, 6.3.2 and 5.7.3** for a security advisory (GHSA-rfgr-cjwv-66j6). The navbar uses
  the first, so `navbar.js` and its source map are the only built files that differ from the Yarn build. The
  other two belong to build and test tools.
* **`bin/setup`** builds the documentation site, which the full RSpec suite needs.
* **`app.json`** gives review apps every general setting. Heroku replaces the general list and does not merge
  it, so five settings never arrived. One process instead of two workers: two do not fit into a basic dyno.
  The Heroku Button now brings a database.

**Proven after the push, on 2026-12-30, with commit `477d5322`:** every check of the pull request on GitHub,
the amd64 image included, and a Heroku review app. Heroku built it from npm's lockfiles, the only ones there
are; it loaded its demo data, and it serves the sign-in page and the documentation. **Not proven:** the
deployment of the documentation site to GitHub Pages, which starts when a push to `master` touches the
documentation; and the image for both architectures, which starts when a push to `master` touches the
application, or when a release is published.

## References

* npm: [npm ci](https://docs.npmjs.com/cli/v11/commands/npm-ci/),
  [package.json](https://docs.npmjs.com/cli/v11/configuring-npm/package-json/),
  [configuration](https://docs.npmjs.com/cli/v11/using-npm/config/)
* [Heroku's Node.js support](https://devcenter.heroku.com/articles/nodejs-support)
* [Heimdall's move to npm](https://github.com/mitre/heimdall2/pull/9188)
* [Grafana's move to pnpm](https://github.com/grafana/grafana/pull/135867)
* [Rails' Dockerfile template](https://github.com/rails/rails/blob/main/railties/lib/rails/generators/rails/app/templates/Dockerfile.tt)
* [Fedora's Node.js packaging guidelines](https://docs.fedoraproject.org/en-US/packaging-guidelines/Node.js/)

## Appendix: the files, by phase

Every tracked file that names Yarn is listed once. A file that changes without naming Yarn has a star.

### Phase 2

- `package.json`: scripts call npm; `resolutions` become `overrides`; `dependenciesMeta` becomes `allowScripts`; `packageManager` goes. Phase 1 changes it too
- `mise.toml`: drop the Yarn entry, its alias and its comments
- `mise.lock`: drop the Yarn entry, written with the mise version CI pins
- `Procfile.dev`: the asset watcher
- `bin/setup`: install and build
- `lefthook.yml`: ESLint, OpenAPI and install hooks; the fallback that lets an install change the lockfile goes
- `lib/docs_site.rb`: the three commands that build the documentation site
- `lib/tasks/openapi.rake`: one message
- `app/controllers/docs_controller.rb`: one message
- `esbuild.config.js`: one comment
- `docs/playwright.config.mjs`: the preview command
- `.gitignore`: the Yarn block goes
- `.slugignore`: one comment
- `spec/config/toolchain_version_consistency_spec.rb`: the Yarn section becomes an npm one; the `bin/yarn` examples go with the file
- `spec/tasks/docs_site_spec.rb`: the expected commands
- `spec/config/openapi_spec_spec.rb`: the bundle command
- `spec/rails_helper.rb`: one message
- `spec/javascript/lib/vueDemi.spec.js`: the comment that says where the one allowed install script is set
- `bin/yarn`: a wrapper around Yarn, deleted
* \* `docs/package.json`: `resolutions` become `overrides`; the site's build tools move to `dependencies`
* \* `yarn.lock` and `docs/yarn.lock`: deleted; `package-lock.json` and `docs/package-lock.json` are new
* \* `.yarnrc.yml`: deleted; `.npmrc` and `docs/.npmrc` are new
* \* `lib/tasks/version_sync.rake`: updates the lockfile as well
* \* `spec/config/version_spec.rb`: checks the version in the lockfile as well

### Phase 3

- `.github/actions/setup-toolchain/action.yml`: install only Node; cache npm's download folder, keyed on both lockfiles; `npm ci`
- `.github/workflows/ci.yml`: lint, test and build commands; three cache keys
- `.github/workflows/docs.yml`: install, build and browser-test commands; two comments

### Phase 4

- `Dockerfile`: drop the Yarn download; `npm ci`; npm's cache as a build cache in two steps; skip Rails' second install
- `docker-compose.dev.yml`: the three commands the development container starts with
- `docker-bake.hcl`: one comment
- `.dockerignore`: the Yarn folder goes
* \* `spec/config/dockerfile_runtime_assets_spec.rb`: npm's cache must not reach the image

### Phase 5

- `README.md`: commands and the tool list
- `CONTRIBUTING.md`: commands
- `CLAUDE.md`: commands and the package-manager rule (the owner allowed this once)
- `doc/openapi/CLAUDE.md`: commands (the owner allowed this once)
- `docs/site/deployment/bare-metal.md`: install commands; the warning against a production-only install
- `docs/site/deployment/heroku.md`: what the Node.js buildpack does
- `docs/site/deployment/upgrade-guide.md`: commands; the section on matching the Yarn version goes
- `docs/site/development/api-docs.md`: commands
- `docs/site/development/architecture.md`: one mention
- `docs/site/development/disa-guide-migration.md`: preview and build commands
- `docs/site/development/documentation.md`: commands and the lockfile name
- `docs/site/development/openapi-testing.md`: commands
- `docs/site/development/setup.md`: commands, the version table, cache cleaning, the audit command
- `docs/site/development/testing.md`: commands and the CI example
- `docs/site/development/testing-pinia-composables.md`: the install command
- `docs/site/getting-started/troubleshooting.md`: commands
- `docs/site/release-notes/index.md`: the general upgrade steps
* \* `docs/site/development/release-process.md`: the lockfile joins the files a release commits, and the table of version files

### Phase 6

- `spec/config/toolchain_version_consistency_spec.rb`: one more example. Phase 2 changes it too

### Not changed: records of past work

- `.beads/issues.jsonl`: board history
- `BENCHMARK-VIEWER-DESIGN.md`: a finished design
- `CHANGELOG.md`: a past release
- `docs/decisions/adr-npm-package-manager.md`: this ADR
- `docs/decisions/bootstrap-tier-wiring-design.md`: a past decision
- `docs/decisions/design-api-filterable.md`: a past decision
- `docs/plans/effective-permissions-dedup.md`: a past plan
- `docs/plans/migration-roadmap.md`: a past plan
- `docs/plans/plan.md`: a past plan
- `docs/site/release-notes/v2.2.0.md`: that release did use Yarn
- `docs/site/release-notes/v2.3.6.md`: that release did use Yarn
- `docs/site/release-notes/v2.3.7.md`: that release did use Yarn
- `docs/superpowers/plans/2026-05-16-triage-context-panel.md`: a past plan
- `docs/superpowers/plans/2026-05-19-review-findings-fix.md`: a past plan
- `docs/superpowers/plans/2026-05-28-openapi-redo-plan.md`: a past plan
- `docs/superpowers/plans/2026-06-05-release-roadmap.md`: a past plan
