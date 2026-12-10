# Offline (Air-Gapped) Install

Vulcan can be installed on a machine with no internet access, without Docker or
Podman, by building a bundle on a connected machine and carrying it across.

The bundle contains Ruby, every gem, the compiled frontend assets and the built
documentation site. The air-gapped machine needs **PostgreSQL and nothing else**
— no compiler, no Node.js, no Yarn, no mise.

# Part 1 — Build the bundle (connected machine)

## 1. Install build dependencies

mise installs the toolchain, and it builds Ruby from source, so the compiler and
headers are needed here and never on the target. `libyaml-devel` is only in the
CodeReady Builder repository, so enable that first.

```bash
sudo dnf -y update
sudo dnf -y install dnf-plugins-core
sudo dnf config-manager --set-enabled ol8_codeready_builder
sudo dnf -y install git curl tar xz bzip2 patch which \
  gcc gcc-c++ make \
  openssl-devel libyaml-devel libffi-devel zlib-devel readline-devel

curl https://mise.run | sh
export PATH="$HOME/.local/bin:$PATH"
mise --version
```

::: tip RHEL 8 repository name
On RHEL 8 the repository is `codeready-builder-for-rhel-8-x86_64-rpms`
rather than `ol8_codeready_builder`.
:::

## 2. Choose an install prefix

Ruby is compiled with its install path baked in, so the prefix you pick here is
the path the bundle **must** be unpacked to on the target. `/opt/vulcan` is used
throughout.

mise installs under its data directory, which defaults to `~/.local/share/mise`.
Point it inside the prefix instead, so the path compiled into Ruby is one the
target can recreate.

```bash
export VULCAN_PREFIX=/opt/vulcan
export MISE_DATA_DIR="$VULCAN_PREFIX/mise"
sudo mkdir -p "$VULCAN_PREFIX"
sudo chown "$USER" "$VULCAN_PREFIX"
```

## 3. Get the source at the release you intend to ship

```bash
git clone https://github.com/mitre/vulcan.git
cd vulcan
git checkout v2.4.2     # the tag you are deploying
```

## 4. Install the toolchain with mise

`mise.lock` pins Ruby, Node.js and Yarn, and records their checksums, so there
is nothing to transcribe here. Ruby comes from `.ruby-version`, Node from
`.nvmrc` and Yarn from `packageManager` in `package.json`.

```bash
export MISE_RUBY_COMPILE=true
mise trust
mise install
eval "$(mise activate bash)"
ruby --version && node --version && yarn --version
```

::: warning MISE_RUBY_COMPILE is required
`mise.lock` sets `compile = "false"` for Ruby, so by default mise installs a
prebuilt Ruby that carries its own OpenSSL. On a FIPS-enabled host that bypasses
the validated system module. `MISE_RUBY_COMPILE=true` builds Ruby from source
against the system OpenSSL instead, which is why step 1 installs a compiler.
:::

Give the compiled Ruby a stable path. Part 2 uses it, and it keeps the archive
layout independent of the mise version directory:

```bash
ln -sfn "mise/installs/ruby/$(cat .ruby-version)" "$VULCAN_PREFIX/ruby"
"$VULCAN_PREFIX/ruby/bin/ruby" --version
```

Node and Yarn are installed on this machine only. Nothing in the running
application invokes them, so they are never shipped.

## 5. Install Bundler and the gems

Bundler's version comes from `Gemfile.lock`:

```bash
awk '/^BUNDLED WITH/{getline; print}' Gemfile.lock
```

```bash
gem install bundler -v 4.0.23 --no-document

bundle config set --local path vendor/bundle
bundle config set --local without "development test"
bundle config set --local deployment true
bundle install --jobs "$(nproc)"
```

::: tip No postgresql-devel needed
`Gemfile.lock` resolves `pg`, `nokogiri` and `ffi` to precompiled
`x86_64-linux` gems, so none of them builds against system headers.
:::

## 6. Build the assets and the documentation site

```bash
yarn install --immutable
SECRET_KEY_BASE_DUMMY=1 ./bin/rails assets:precompile
```

One command covers both: `lib/tasks/docs_site.rake` hooks `docs:build` onto
`assets:precompile`, so this produces the digested assets in `public/assets` and
the documentation site in `docs/.vitepress/dist`.

No database is needed for this step.

## 7. Strip the build-only files

This mirrors what the production container image discards.

```bash
bundle exec bootsnap precompile --gemfile
bundle exec bootsnap precompile app/ lib/

rm -rf node_modules .cache tmp/cache app/assets vendor/assets .git \
  .yarn .yarnrc.yml .nvmrc .browserslistrc yarn.lock package.json esbuild.config.js
rm -rf vendor/bundle/ruby/*/cache vendor/bundle/ruby/*/bundler/gems/*/.git
find vendor/bundle \( -name '*.o' -o -name '*.c' -o -name '*.h' \) -delete
if [ -d public/assets ]; then find public/assets -name '*.map' -delete; fi
```

Prune `docs/` to the built site, which **is** read at runtime. Deleting it makes
every documentation page 404:

```bash
find docs -mindepth 1 -maxdepth 1 ! -name .vitepress -exec rm -rf {} +
find docs/.vitepress -mindepth 1 -maxdepth 1 ! -name dist -exec rm -rf {} +
```

::: tip Keep spec/ if the target must self-verify
The commands above keep `spec/`, but the test gems were excluded in step 5, so
the suite will not run on the target. To let the target verify itself, omit
`--without "development test"` in step 5 and keep `spec/`. This roughly doubles
the gem payload.
:::

## 8. Record what the target will need

`ldd` reports the shared libraries the compiled Ruby and the native gems link
against, so the target's requirements are measured rather than guessed:

```bash
{ ldd "${VULCAN_PREFIX}/ruby/bin/ruby"
  find vendor/bundle -name '*.so' -exec ldd {} \; ; } 2>/dev/null \
  | awk '/=>/ {print $1}' | sort -u > RUNTIME_LIBRARIES.txt
cat RUNTIME_LIBRARIES.txt
```

## 9. Assemble and checksum the archive

`ruby` is a symlink, and `tar` stores symlinks rather than following them, so
the real install tree under `mise/installs/ruby` has to be named explicitly.
Naming only `ruby` produces an archive with a dangling link and no Ruby in it.
Node and Yarn are left out by naming that one subdirectory rather than `mise`.

```bash
cd ..
mv vulcan "${VULCAN_PREFIX}/app"
cd "$VULCAN_PREFIX"

bundle=~/vulcan-$(cat app/VERSION)-ol8-x86_64.tar.gz
tar -czf "$bundle" mise/installs/ruby app ruby
sha256sum "$bundle" > "$bundle.sha256"
ls -lh "$bundle"
```

Carry both files to the target.

---

# Part 2 — Install (air-gapped machine)

## 1. Install PostgreSQL from the local mirror

Vulcan is tested against PostgreSQL 18, but requires no version-specific
features: the schema needs only the `plpgsql` and `pg_trgm` extensions, and no
minimum version is enforced. PostgreSQL 16 from the Oracle Linux 8 Application
Stream is sufficient, and `pg_trgm` ships in `postgresql-contrib`.

```bash
sudo dnf -y module reset postgresql
sudo dnf -y module enable postgresql:16
sudo dnf -y install postgresql-server postgresql-contrib
sudo postgresql-setup --initdb
sudo systemctl enable --now postgresql
```

## 2. Verify the runtime libraries are present

Check every entry in the `RUNTIME_LIBRARIES.txt` you generated in Part 1,
step 8. All of them come from the BaseOS repository:

```bash
sudo dnf -y install libyaml libffi zlib openssl-libs readline
```

::: warning Verify before unpacking
If any library in `RUNTIME_LIBRARIES.txt` is missing from the local mirror, stop
here. Ruby will fail to start with a linker error that does not name the cause.
:::

## 3. Unpack to the same prefix used at build time

The path must match step 2 of Part 1 exactly, because it is compiled into Ruby:

```bash
bundle=vulcan-v2.4.2-ol8-x86_64.tar.gz    # the file you carried over
sha256sum -c "$bundle.sha256"
sudo mkdir -p /opt/vulcan
sudo tar -xzf "$bundle" -C /opt/vulcan
/opt/vulcan/ruby/bin/ruby --version
```

## 4. Create the database and role

```bash
sudo -u postgres createuser --createdb vulcan
sudo -u postgres psql -c "ALTER USER vulcan WITH PASSWORD 'change-me';"
```

## 5. Configure the environment

```bash
cd /opt/vulcan/app
cp .env.production.example .env
```

Edit `.env` and set at minimum:

- `SECRET_KEY_BASE` — generate with
  `/opt/vulcan/ruby/bin/ruby -rsecurerandom -e 'puts SecureRandom.hex(64)'`
- `DATABASE_HOST`, `DATABASE_PORT`, `POSTGRES_USER`, `POSTGRES_PASSWORD`
- `VULCAN_WELCOME_TEXT` and the `VULCAN_BANNER_*` settings your organization
  requires

See [ENVIRONMENT_VARIABLES.md](https://github.com/mitre/vulcan/blob/master/ENVIRONMENT_VARIABLES.md)
for the full list.

## 6. Prepare the database

```bash
export PATH=/opt/vulcan/ruby/bin:$PATH
cd /opt/vulcan/app
RAILS_ENV=production ./bin/rails db:prepare
RAILS_ENV=production ./bin/rails db:seed
```

`db:seed` works offline: the SRG and STIG content it loads is committed to the
repository under `db/seeds/`.

::: warning STIG content cannot be refreshed offline
`rails stig_and_srg_puller:pull` downloads from `raw.githubusercontent.com` and
will fail on an air-gapped host. To update SRG or STIG content, either build a
new bundle from a newer release or upload the XCCDF XML through the web
interface.
:::

## 7. Start Vulcan

```bash
export PATH=/opt/vulcan/ruby/bin:$PATH
export RUBY_YJIT_ENABLE=1
cd /opt/vulcan/app
RAILS_ENV=production ./bin/rails server -b 0.0.0.0 -p 3000
```

`RUBY_YJIT_ENABLE=1` matters: Ruby was built with YJIT available but it stays
off unless that variable is set.

For a long-running deployment, put the same environment and command behind a
systemd unit and a reverse proxy — see
[Bare Metal Deployment](./bare-metal.md#process-management-with-systemd) for a worked example.

## Updating an existing offline install

Build a new bundle from the newer tag, carry it over, then:

```bash
sudo systemctl stop vulcan        # or stop the server process
sudo mv /opt/vulcan/app /opt/vulcan/app.previous
sudo tar -xzf <new bundle> -C /opt/vulcan
cd /opt/vulcan/app
sudo cp /opt/vulcan/app.previous/.env .env
export PATH=/opt/vulcan/ruby/bin:$PATH
RAILS_ENV=production ./bin/rails db:migrate
```

Check [the upgrade guide](./upgrade-guide.md) for release-specific steps before
migrating.
