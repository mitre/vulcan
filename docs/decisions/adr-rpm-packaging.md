# ADR: Package Vulcan as a Standard RPM on Distribution Runtimes

**Status:** Proposed
**Date:** 2026-12-22
**Author:** Aaron Lippold
**Branch:** `feat/rpm-packaging`
**Epic:** `v2-lqu0`
**Related:** heimdall2 ADR-011, "Package heimdall-server as a Standard RPM on Distribution
Runtimes" (see "Relationship to heimdall2 ADR-011")

Evidence markers: **(V)** verified, with how it was checked; **(U)** not verified.

## Context

Vulcan is delivered as a container image and as a manual bare-metal install
(`docs/site/deployment/bare-metal.md`). Sites on RHEL-family hosts (EL8, EL9, EL10; x86_64 and
aarch64) want an RPM. Many of them are disconnected, run SELinux enforcing, fapolicyd and FIPS
mode, and patch from mirrored Red Hat repositories.

heimdall2 is doing the same job for a Node.js application. Its ADR-011 set the design, and its
draft package (`packaging/rpm/draft` in heimdall2: a spec, a service unit, a launcher, a database
helper and a sysusers file) is that design written down. The draft is modelled on Fedora's
`grafana` spec, a Go and Node.js application, so it does not show how to package a Ruby one. Red
Hat's own `pcs` package does: it is a Ruby web service that ships its own gems and runs on the
release's Ruby. This ADR takes the Ruby parts from `pcs` and the parts the two products share from
heimdall2's draft.

Forces:

- **The standard.** The Fedora Packaging Guidelines say to avoid bundling, to build with no
  network access, to use the systemd, sysusers and SELinux macros, and that scriptlets exit
  zero. **(V)** read 2026-12-20; links under "What to read".
- **Vulcan pins a Ruby that Red Hat does not ship.** The Gemfile requires exactly 3.4.13. Red
  Hat's streams are 3.1, 3.3 and 4.0. **(V)** see "Verified facts".
- **Vulcan's gems do not exist as RPMs.** Of 218 production gems, the distribution and EPEL
  provide 5 (EL8), 16 (EL9) and 17 (EL10) at a usable version, nearly all of them gems built
  into Ruby. Rails, Puma, Devise and OmniAuth are packaged for no release. **(V)** repository
  metadata read 2026-12-21.
- **Patching and FIPS.** A runtime inside the package is updated only by a new Vulcan RPM. The
  distribution's Ruby is updated by the site's errata process and links the host's OpenSSL.
- **Disconnected sites** already mirror the distribution's repositories.

## Decision

Build the package to the Fedora packaging standard. Red Hat's `pcs` spec is the reference for
everything Ruby; heimdall2's draft package is the reference for what the two products share.
Direction set by Aaron Lippold on 2026-12-22, reference corrected on 2026-12-29.

1. **Runtimes come from the distribution.** Ruby by a `Requires` on the release's Ruby;
   PostgreSQL and the reverse proxy as distribution packages, weak dependencies so that an
   external database or proxy remains possible. No interpreter in the package and no
   third-party software compiled in `%build` except the gems' own extensions.
2. **The package builds two things only:** the application with its gems, and the
   administration CLI. Bundling the gems follows Red Hat's own `pcs` package, whose Ruby daemon
   ships its gems the same way (D8).
3. **The build is offline.** Every gem and JavaScript dependency arrives in a vendor tarball
   listed as a `Source`, produced ahead of the build by one script,
   `packaging/rpm/scripts/create-vendor-bundle.sh`. `rpmbuild` runs with the network disabled.
4. **Standard macros, not hand-written scriptlets:** `%systemd_post`, `%systemd_preun`,
   `%systemd_postun_with_restart`; a `sysusers.d` file for the service account; the SELinux
   policy in a `-selinux` subpackage built as the SELinux Independent Policy guide's daemon
   example shows, with custom interfaces under the `ipp_` prefix.
5. **Ordinary packaging hygiene:** configuration under `/etc` as `%config(noreplace)`, nothing
   marked `%config` under `/usr`, a real `%check`, and `rpmlint` on the spec and the built
   packages with every waiver justified in `.rpmlintrc`.
6. **Two references, each for its own part.**
   - **Red Hat's `pcs` spec, for everything Ruby:** how the package requires Ruby, bundles and
     declares the gems, builds them offline and ships their licenses.
   - **heimdall2's draft, for the shared parts:** the files `vulcan.spec`, `vulcan.service`,
     `vulcan.sh` (the launcher), `vulcan-db-setup.sh` and `vulcan.sysusers` in `packaging/rpm`,
     the one definition of the interpreter path, the vendor tarball and the `-selinux`
     subpackage.

   Vulcan has no earlier package, so the files go straight into `packaging/rpm`; heimdall2
   keeps a `draft` folder only because it is replacing one.
7. **The repository moves from Yarn 4 to npm** (D4), so the build uses the package manager
   that ships with the distribution's Node.js. Node.js is a build requirement only.

## Rulings on the open decisions

Ruled by the owner on the date given. The D numbers match heimdall2 ADR-011 where the subject
is the same.

- **D1. Where the work lands.** On `feat/rpm-packaging` in the Vulcan repository.
- **D2. Releases.** EL8, EL9 and EL10 are supported (2026-12-17). EL9 is built first, then
  EL10, then EL8, so EL8 never blocks the other two.
- **D3. Proxy.** nginx is the default that setup installs and manages; Caddy (EPEL) stays
  supported (2026-12-20). Same as heimdall2.
- **D4. Package manager.** npm (2026-12-20). Same as heimdall2.
- **D5. Install location.** The package follows the filesystem standard in full (2026-12-20):
  application code and gems, which include compiled extensions, under `/usr/lib/vulcan`; built
  static assets under `/usr/share/vulcan`. Same rule as heimdall2; fapolicyd's RPM trust then
  covers the compiled files. Every path is listed in `packaging/rpm/LAYOUT.md`.
- **D6. Ruby.** Red Hat's Ruby 3.3 on EL8 and Ruby 4.0 on EL9 and EL10 (2026-12-20). The
  Gemfile's exact pin becomes a range that accepts 3.3 through 4.0, so one source tarball and
  one lockfile build on all three releases.
- **D7. Upgrades.** A package upgrade only replaces files and leaves the service stopped. The
  operator runs setup, which backs up, migrates and starts, in that order, and refuses to
  migrate if the backup fails (2026-12-20). Same as heimdall2. **The `License:` line** and any
  notice text are the owner's wording; a factual list of the licenses of the bundled gems is
  produced for the owner first.
- **D8. Gems.** Bundled in the main `vulcan` package, in the pattern of Red Hat's `pcs`
  (2026-12-21): each gem declared with `Provides: bundled(rubygem-NAME) = VERSION`, built from
  local copies only, native extensions compiled in the build against the distribution's
  libraries, each gem's license file shipped with `%license`. No gem subpackage.
- **D9. PostgreSQL.** Vulcan supports 16 and 18 (2026-12-20). The package depends on the
  client library only; a local server comes from the distribution's own packages and most
  deployments use a separate database server.
- **D10. Setup tool.** It builds on Vulcan's existing `vulcan` Go CLI (2026-12-20).
- **D11. How sites get the packages.** Connected sites install from the team's Copr repository.
  Disconnected sites have the options under "Disconnected installs" (2026-12-28). The package
  itself is the same everywhere; no option puts a runtime inside it.

## Disconnected installs

Three ways to install without network access, all from the same standard packages:

1. **A mirror of the repositories.** A site that already mirrors its distribution's
   repositories also mirrors our Copr repository (`dnf reposync`) and installs with `dnf`.
   Nothing extra is needed from us.
2. **An archive with a collection script.** We publish one archive per release and
   architecture: the Vulcan packages, checksums, the script and instructions. On a connected
   machine of the same release, the script enables the Ruby stream where there is one and
   downloads the packages that machine lacks, from the site's own repositories
   (`dnf install --downloadonly --downloaddir=`). The offline host installs the folder with
   `dnf install --disablerepo='*' --setopt=localpkg_gpgcheck=1 ./*.rpm`. The connected machine
   must be a clean, minimal install: a package it already has is not collected.
3. **A published dependency set (option, not decided; open decision 7).** The same archive with
   the distribution's packages already in it, unmodified, laid out as a local repository so that
   `dnf` takes only what the host lacks. NVIDIA ships CUDA this way. It would hold only packages
   from Red Hat's UBI repositories. Those have Ruby, Bundler, libpq, nginx and the SELinux
   tools, but not the PostgreSQL server, so a site that wants a local database gets that from
   its own repositories. It needs a scheduled rebuild for every security update of a package in
   it.

**Copr's part.** Copr builds from source packages only, signs its repositories, and has build
roots for EL8, EL9 and EL10 on x86_64 and aarch64. It is where our signed packages come from in
all three options. It cannot hold Red Hat's packages, so it does not replace option 2 or 3.

An RPM that installs other RPMs from a scriptlet is not an option: RPM holds its transaction
lock while scriptlets run.

## Open decisions

1. **Setup tool source and name.** The existing CLI's source is not on this line of the
   repository, and its command is `vulcan`, the name of the package's launcher in the draft's
   layout. Where the source is taken from, and what the installed command is called.
2. **Setup scope.** heimdall2 ruled that its tool configures PostgreSQL, the proxy and the
   service on the host and can repair them (its Decision 8). Not yet ruled for Vulcan.
3. **What `%check` runs.** The draft checks that the build produced the application and a
   runnable CLI. The full suite needs PostgreSQL, which a clean build root lacks.
4. **License and notice wording** for a package that ships its gems (D7).
5. **EL8 after March 2027,** when Red Hat retires Ruby 3.3 there.
6. **Which single Ruby development and the container image pin.**
7. **Whether we publish the distribution's packages** (option 3 under "Disconnected installs").
   The owner rules on redistribution. heimdall2 ruled against a bundle of dependency packages
   (its D8), so the two products would differ unless that ruling changes too.

## Alternatives considered

### Alternative A: One RPM per gem (Foreman's model)

- **Pros:** the distribution's preferred form; each gem patched on its own.
- **Cons:** about 200 packages to create and keep current on three releases; the Rails stack in
  every existing repository is older than Vulcan's lockfile. **(V)** Fedora rawhide has Rails
  8.1.3.1 and Puma 6.4.2; the lockfile has 8.1.4.1 and 8.1.2.
- **Why rejected:** the packages do not exist.

### Alternative B: Ship our own Ruby in the package

- **Pros:** one Ruby on every release; no dependence on Red Hat's stream calendar.
- **Cons:** we own every interpreter CVE and the FIPS evidence; departs from the standard;
  scanners do not match a private interpreter to Red Hat's advisories.
- **Why rejected:** Red Hat ships a Ruby Vulcan runs on for every release today. It remains
  the fallback for EL8 alone (open decision 5).

### Alternative C: A packaging tool (pkgr and similar)

- **Cons:** installs under `/opt`, downloads during the build, generates its own service
  scripts; pkgr lists no support for EL8. **(V)** read from its README.
- **Why rejected:** it produces the self-contained design this ADR avoids.

### Alternative D: Do nothing

The container image and the manual install remain. Sites that require RPMs keep installing
Ruby and gems by hand, outside `dnf` and outside their scanners.

## Consequences

**What becomes easier:**

- Security updates for Ruby, OpenSSL, libpq and the proxy arrive through the site's patching.
- FIPS posture follows the host: one OpenSSL, Red Hat's.
- Scanners see every bundled gem and its version.
- The package is checked with the tools every RPM is checked with, and Vulcan and Heimdall are
  operated the same way.

**What becomes harder:**

- A CVE in a gem is fixed by a new Vulcan release, not by `dnf update`.
- Vulcan must pass on two Rubies, and developers move from Yarn to npm.
- Ruby is a module stream on EL8 and EL9 that the host and the build root must enable; on EL10
  Ruby 4.0 installs versioned commands (`ruby4.0`).
- The package is architecture-specific: two builds per release.

**Risks:**

- **The ported spec does not build as written.** Mitigation: Phase 1 proves it on EL9 before
  anything else is planned in detail.
- **One lockfile on two Rubies.** Bundler's deployment mode refused a lockfile whose recorded
  Ruby differed from the running one. **(V)** offline test, 2026-12-21, which rewrote the
  version per release. Mitigation: the toolchain phase proves the range with the unmodified
  lockfile before the spec depends on it.
- **A future gem with a non-Ruby toolchain.** Mitigation: the vendor-bundle script fails if a
  locked gem ships a `Cargo.toml` it has no vendored crates for.
- **heimdall2's package is still being built.** Vulcan runs in parallel (ruled 2026-12-22), so
  a problem may be met here first. Mitigation: record it where heimdall2 can use it.

## Implementation plan

### Scope

**IN scope:**

- The spec, service unit, launcher, database helper, sysusers file and SELinux subpackage.
- The Ruby range, and moving the repository from Yarn to npm.
- The vendor-bundle script and an offline build.
- The setup tool, once its open decisions are ruled.
- Host qualification: SELinux enforcing, FIPS mode, fapolicyd, x86_64.

**OUT of scope:**

- Setting up the Copr project and publishing to it. The packages here are built so that Copr
  can build them; the project itself is its own work.
- Submitting to EPEL or Fedora.
- Changes to the container image beyond what the Ruby range and npm require.
- Debian and Ubuntu packages.

### Quality standards (inherited by every card)

Carried over from heimdall2 ADR-011, where the owner ruled them:

- **Use what RPM and the distribution provide.** A macro before a hand-written scriptlet; a
  distribution package before a download; `postgresql-setup`, `semanage` and `firewall-cmd`
  before a reimplementation.
- **Port before inventing.** Before writing a packaging file, read its reference (the `pcs` spec
  for the Ruby parts, heimdall2's file of the same role for the shared parts) and the guideline
  that governs it. A departure from either is the first thing reported.
- **Standard tools before custom tests.** A check that `rpmlint`, `rpminspect` or a tmt plan
  already makes is that tool's configuration, not a script of ours.
- **Test strategy per layer.** Application: RSpec, the full suite once per card. Spec:
  `rpmspec` parse, offline `rpmbuild`, `rpmlint`. Scriptlets and layout: install, upgrade and
  erase in a container. Host policy (SELinux, fapolicyd, firewalld, FIPS): a real host; a
  container result is not evidence for these.
- **Security in every card.** Root never acts on a path a service account controls; secrets
  never appear in arguments, logs or process listings; nothing is downloaded without
  verification; configuration files are parsed as data, never executed.
- **Verification commands are sourced from CI,** not composed for the card.
- **Procedures an administrator follows are written to the ASD-STE100 writing rules.**

### Shared abstractions (built first)

- **The vendor-bundle script** is the only place that knows how the bundle is filled.
- **One definition of the Ruby interpreter path** (`/usr/bin/ruby`, or the `ruby4.0` command on
  EL10), used by the spec, the launcher and the unit, as the draft does for Node.js.
- **The generated lists:** the `bundled()` provides and the gem license list come from the
  lockfile, never from hand edits.

### Phases

The cards are on epic `v2-lqu0`. Each card is re-read against the code, this ADR and its
reference (Decision 6) before work on it starts.

#### Phase 0: Agree and record (no code)

- [x] Decisions D1 to D10 ruled.
- [ ] This ADR reviewed and its status set.
- [ ] A factual list of the licenses of the gems the package ships, for the owner (D7).

#### Toolchain: Ruby range and npm (first; blocks the build steps of Phase 1)

- [ ] The Gemfile accepts Ruby 3.3 through 4.0; the lockfile lists the `ruby` platform; the
      pin-consistency spec still ties development, CI and the image to one version.
- [ ] `bundle install` in deployment mode succeeds with the unmodified lockfile on Ruby 3.3
      and on Ruby 4.0.
- [ ] CI runs the backend suite on Ruby 3.3 and 4.0.
- [ ] `package-lock.json` replaces `yarn.lock`; no tracked file outside history mentions Yarn;
      a clean install, the build, lint and every test suite pass on npm.

#### Phase 1: Prove the path on EL9 (build steps blocked by the toolchain phase)

**Files:**

- Create: `packaging/rpm/scripts/create-vendor-bundle.sh`
- Create: `packaging/rpm/vulcan.spec`, `packaging/rpm/vulcan.service`, `packaging/rpm/vulcan.sh`,
  `packaging/rpm/vulcan-db-setup.sh`, `packaging/rpm/vulcan.sysusers` (references: Decision 6)
- Create: `packaging/rpm/Makefile`, `packaging/rpm/LAYOUT.md`, `packaging/rpm/REFERENCES.md`
- Test: a container build script under `packaging/rpm/tests`

**Acceptance criteria:**

- [ ] The vendor bundle holds every production gem (source platform), the lockfile's Bundler
      and the JavaScript build dependencies; installing from it works with the network off.
- [ ] The unit is ordered after `postgresql.service`; its pre-start check and the launcher use
      the distribution's Ruby through the one shared definition of its path.
- [ ] The launcher and `vulcan-db-setup.sh` read the environment file as data, not as shell.
- [ ] `rpmspec -P` parses the spec on EL9.
- [ ] `rpmbuild` completes with the container's network disabled, using only the source and
      vendor tarballs.
- [ ] `rpmlint` runs on the spec and both built packages; every remaining message is fixed or
      waived with a reason.
- [ ] The package installs with `dnf` on a clean EL9 container with the Ruby stream enabled.
- [ ] The application starts under its unit against the distribution's PostgreSQL and answers
      on its port. The test creates the role and database by hand.

**Verification:** fixed when the phase starts; it must run the build with no network.

#### Phase 2: Complete the package (blocked by Phase 1)

- [ ] The layout in `packaging/rpm/LAYOUT.md` is what the package installs (D5).
- [ ] sysusers file, `-selinux` subpackage with `ipp_`-prefixed interfaces, `%check`.
- [ ] Upgrade flow (D7): scriptlets only replace files, print nothing and leave the service
      stopped until setup has migrated.
- [ ] Builds and installs on EL10, then on EL8 (D2); x86_64 and aarch64.

#### Phase 3: The setup tool (blocked by Phase 2 and open decisions 1 and 2)

- [ ] Setup on a clean host ends with a working Vulcan, and is safe to run again.
- [ ] On upgrade, setup backs up, then migrates, then starts, and refuses to migrate when the
      backup fails (D7).

#### Phase 4: Tests and CI (blocked by Phase 3)

- [ ] Whether tmt runs the RPM tests is decided, following heimdall2.
- [ ] CI runs install, upgrade, erase, backup and restore on each release's PostgreSQL.

#### Phase 5: Host qualification (blocked by Phase 4)

- [ ] SELinux enforcing run, FIPS-mode run and fapolicyd run on RHEL hosts, x86_64 included.
- [ ] Red Hat's Ruby confirmed as using the host's FIPS provider.
- [ ] fapolicyd trusts the files under `/usr/lib/vulcan` with no entries of ours (D5).

#### Phase 6: Merge readiness (blocked by Phase 5)

- [ ] The deployment guide and the packaging README match the shipped behaviour.
- [ ] The collection script gathers the packages on a connected host, and Vulcan installs from
      that folder with the network off, on each release.
- [ ] Review threads answered; scanner findings resolved; the branch is up to date.

### How the work is recorded across sessions

- **This ADR:** the design and the rulings. Each decision is recorded here once.
- **The board:** cards for the current phase, evidence in card notes, and one state note on
  epic `v2-lqu0` rewritten at the end of every session.

## Relationship to heimdall2 ADR-011

- **The same:** runtimes from the distribution, the offline build from a vendor tarball, the
  standard macros, the `-selinux` subpackage, the `/usr/lib` and `/usr/share` split, nginx by
  default, files-only upgrades, npm, EL9 then EL10 then EL8, the quality standards.
- **Different because of Rails:** the interpreter and its per-release packaging (D6); a Ruby
  range in place of a pin; gems bundled in the `pcs` pattern (D8); PostgreSQL 16 or 18 only
  (D9); the gem steps of the vendor bundle.
- **Not carried over:** heimdall2's history of an earlier bundled design, its `draft` folder,
  and its Go FIPS decision, which concerns its own CLI.

## Verified facts

- **What Red Hat ships (V, Application Streams life cycle page and UBI and Rocky Linux
  repositories, 2026-12-17).** EL8: Ruby 3.3 as the `ruby:3.3` stream, retiring March 2027; no
  newer Ruby; PostgreSQL 16 as a stream, to May 2029; no 18. EL9: Ruby 3.3 (to March 2027) and
  4.0 (to March 2029) as streams; PostgreSQL 16 or 18 as streams; the plain package is 13.
  EL10: Ruby 3.3 as the base package and 4.0 as `ruby4.0` packages (to March 2029); PostgreSQL
  16 as the base package, 18 as a stream.
- **Vulcan on those versions (V, run 2026-12-17 to 2026-12-22, upstream Ruby).** The full
  backend suite gives 4552 examples, 0 failures on Ruby 3.3.14, 3.4.13 and 4.0.10 with
  PostgreSQL 18, and on 3.3.14 with PostgreSQL 16. Ruby 4.0 needed the `benchmark` gem. A
  production boot and the container image built with Ruby 4.0.10 serve requests.
- **Offline gem install on Red Hat's Ruby (V, 2026-12-21, UBI containers with the network
  off, aarch64).** `bundle install --local` in deployment mode passed on EL8 (Ruby 3.3.14,
  OpenSSL 1.1.1k), EL9 and EL10 (Ruby 4.0.10, OpenSSL 3.5.10): 220 gems, 23 compiled
  extensions, `pg` linked to the system libpq, Nokogiri on the system libxml2, the application
  eager-loading in production mode. It needed: `bundle lock --add-platform ruby`; Bundler 4's
  `cache_all` setting; the lockfile's Bundler shipped as a `.gem`, because EL8's Bundler 2.5
  cannot use a cache made by Bundler 4; and `build.nokogiri --use-system-libraries`.
- **Gem RPM availability (V, repository metadata, 2026-12-21).** See Context. 79 of the 218
  gems are packaged nowhere checked (EL, EPEL, Fedora 43, rawhide, Foreman's repository).
- **How `pcs` bundles gems (V, its spec in CentOS Stream 8, 9 and 10).** Each gem a `Source`;
  `Provides: bundled(rubygem-NAME) = VERSION`; a build from the local copies only; extensions
  compiled with `gcc` and `ruby-devel`, then stripped; gems under `%{_libdir}`; each gem's
  license file shipped with `%license`.
- **Offline install of Red Hat's Ruby (V, 2026-12-28, UBI containers, aarch64).** Ruby, Bundler
  and libpq were downloaded in one container and installed in another with the network off and
  signatures required. EL8: 11 packages, 6.1 MB, Ruby 3.3.14. EL9: 14 packages, 8.6 MB, Ruby
  4.0.10. EL10: 5 packages, 9.3 MB, Ruby 4.0.10. `dnf` accepted the module-stream packages
  because they were named on the command line. Downloading every dependency
  (`dnf download --resolve --alldeps`) failed at install: it brought core packages that
  conflicted with the host's.
- **Copr (V, its user documentation and build-root list, 2026-12-28).** Signed repositories,
  source packages only, module streams selectable per build root.
- **Not verified (U):** x86_64; option 3's local repository, because UBI has no `createrepo_c`; whether `dnf` enables a module stream by itself; everything
  that needs a real host.

## What to read

- Red Hat's `pcs` spec, the reference for everything Ruby:
  <https://gitlab.com/redhat/centos-stream/rpms/pcs/-/blob/c9s/pcs.spec>.
- heimdall2, for the shared parts: `packaging/rpm/draft` (the spec, unit, launcher, database
  helper and sysusers file), `packaging/rpm/LAYOUT.md`, `packaging/rpm/REFERENCES.md` and ADR-011.
- [Fedora Packaging Guidelines](https://docs.fedoraproject.org/en-US/packaging-guidelines/):
  bundling, build-time network access, configuration files, rpmlint, test suites.
- [Scriptlets](https://docs.fedoraproject.org/en-US/packaging-guidelines/Scriptlets/),
  [Users and Groups](https://docs.fedoraproject.org/en-US/packaging-guidelines/UsersAndGroups/),
  [Systemd](https://docs.fedoraproject.org/en-US/packaging-guidelines/Systemd/).
- [Ruby Packaging Guidelines](https://docs.fedoraproject.org/en-US/packaging-guidelines/Ruby/),
  the "Applications" section.
- [SELinux Independent Policy](https://fedoraproject.org/wiki/SELinux/IndependentPolicy).
- [EPEL packaging](https://docs.fedoraproject.org/en-US/epel/epel-packaging/).
- [RHEL Application Streams Life Cycle](https://access.redhat.com/support/policy/updates/rhel-app-streams-life-cycle).
- Testing RPMs: [Fedora CI](https://docs.fedoraproject.org/en-US/ci/) and
  [tmt](https://tmt.readthedocs.io/en/stable/).
