# OL8 Offline Install

## Offline VM requirements

Before Part 2, have the system administrator install these packages and their
dependencies on the **Oracle Linux 8.10 (x86_64)** VM.

| Purpose | Packages |
| --- | --- |
| System tools | `bash`, `coreutils`, `curl`, `gzip`, `shadow-utils`, `sudo`, `tar` |
| Runtime libraries | `libffi`, `libyaml`, `openssl-libs`, `readline`, `zlib`, and either `libpq` or `libpq5` |
| PostgreSQL | Client, server, and contrib packages for the installed version |

Use the PostgreSQL version already installed on the VM. PostgreSQL 18 is preferred,
but 16 and 17 also work. The server must run locally with peer authentication.

## Part 1 — Build on the connected machine

Start with an empty `/opt/vulcan`. Run all build steps in one Bash session.
Stop if a command fails.

If your network inspects HTTPS, trust your organization's CA and set
`NODE_EXTRA_CA_CERTS` to its PEM file.

### 1. Install build dependencies and mise

```bash
sudo dnf -y module enable rust-toolset
sudo dnf -y --repo=ol8_baseos_latest --repo=ol8_appstream \
  --repo=ol8_codeready_builder install \
  git curl jq tar gzip xz bzip2 patch which \
  make cargo clang \
  openssl-devel libffi-devel libyaml-devel readline-devel zlib-devel libpq-devel

set -o pipefail
curl -fsSL https://mise.run | sh
export PATH="$HOME/.local/bin:$PATH"
```

### 2. Clone the release

Set `VULCAN_TAG` to the [release tag](https://github.com/mitre/vulcan/releases) you want to build.

```bash
VULCAN_TAG=v2.4.2

sudo install -d -o "$USER" /opt/vulcan
cd /opt/vulcan
git clone --branch "$VULCAN_TAG" https://github.com/mitre/vulcan.git app
cd app
```

### 3. Compile Ruby from source and install Node.js and Yarn

```bash
export MISE_DATA_DIR=/opt/vulcan/mise
export MISE_RUBY_COMPILE=true
export RUBY_CONFIGURE_OPTS="--with-openssl-dir=/usr"
MISE_YARN_VERSION=$(
  jq -er '.packageManager | capture("^yarn@(?<v>[^+]+)").v' package.json
) &&
  export MISE_YARN_VERSION &&
  mise trust && mise install &&
  eval "$(mise env -s bash)" &&
  ruby --version && node --version && yarn --version
```

### 4. Install Bundler and production gems

```bash
bundler_version=$(
  ruby -rbundler -e 'puts Bundler.locked_gems.bundler_version'
) &&
  gem install bundler -v "${bundler_version:?}" --no-document &&
  bundle config set --local force_ruby_platform true &&
  bundle lock --add-platform ruby &&
  bundle config set --local without "development test" &&
  bundle config set --local deployment true &&
  bundle install
```

### 5. Build the assets

```bash
export YARN_PRODUCTION=false
yarn install --frozen-lockfile &&
  RAILS_ENV=production NODE_ENV=production SECRET_KEY_BASE_DUMMY=1 \
    ./bin/rails assets:precompile &&
  cp app/assets/builds/codicon-*.ttf public/assets/
```

### 6. Pack the bundle

```bash
cd /opt/vulcan
ln -sfn "mise/installs/ruby/$(cat app/.ruby-version)" ruby
bundle="vulcan-$(cat app/VERSION)-ol8-x86_64.tar.gz"

test -s app/public/assets/.manifest.json &&
test -s app/docs/.vitepress/dist/index.html &&
tar -czf "$HOME/$bundle" --no-wildcards-match-slash \
  --exclude=.git --exclude=app/app/assets --exclude='*.key' \
  --exclude='app/public/assets/*.map' \
  --exclude='mise/installs/ruby/*/share/ri' \
  --exclude='mise/installs/ruby/*/lib/ruby/gems/*/cache' \
  --exclude='mise/installs/ruby/*/lib/ruby/gems/*/bundler' \
  --exclude='app/vendor/bundle/ruby/*/cache' \
  ruby "$(readlink ruby)" app/.bundle/config \
  app/Gemfile app/Gemfile.lock app/Rakefile app/VERSION app/config.ru \
  app/app app/bin/rails app/bin/rake app/config app/db app/lib \
  app/public app/vendor/bundle app/doc/openapi.yaml \
  app/docs/.vitepress/dist app/LICENSE.md app/NOTICE.md &&
  (cd "$HOME" && sha256sum "$bundle" > "$bundle.sha256")
```

Copy the archive and its `.sha256` file from `$HOME` to the offline VM.

## Part 2 — Install on the offline machine

For an existing installation, follow the [upgrade steps](#updating-an-existing-offline-install).

### 1. Verify and unpack the archive

Create the `vulcan` account and storage directory.

```bash
sudo useradd --system --user-group --create-home \
  --home-dir /var/lib/vulcan vulcan &&
  sudo install -d -o vulcan -g vulcan /var/lib/vulcan/storage
```

Set `bundle` to the filename of the archive you copied. Run this from the directory
containing the archive and checksum. `/opt/vulcan` must not exist.

```bash
bundle=vulcan-v2.4.2-ol8-x86_64.tar.gz
sha256sum -c "$bundle.sha256" &&
  sudo mkdir /opt/vulcan &&
  sudo chown vulcan:vulcan /opt/vulcan &&
  sudo -u vulcan tar -xzf - -C /opt/vulcan < "$bundle" &&
  sudo -u vulcan mkdir -p /opt/vulcan/app/tmp/pids /opt/vulcan/app/log &&
  sudo -u vulcan ln -sT /var/lib/vulcan/storage /opt/vulcan/app/storage
```

### 2. Create the database and role

If your socket directory differs, replace `/var/run/postgresql` throughout Part 2.
Confirm the server reports the expected version and lists `plpgsql` and `pg_trgm`.

```bash
sudo -u postgres psql -X -h /var/run/postgresql -d postgres \
  -c 'SHOW server_version' \
  -c "SELECT name FROM pg_available_extensions WHERE name IN ('plpgsql', 'pg_trgm')"
```

Skip `createuser` and `createdb` if the role and database already exist.

```bash
sudo -u postgres createuser -h /var/run/postgresql vulcan
sudo -u postgres createdb -h /var/run/postgresql --owner=vulcan vulcan_production
sudo -u vulcan psql -h /var/run/postgresql -d vulcan_production \
  -c 'SELECT current_user'
```

Confirm the query prints `vulcan`.

### 3. Configure Vulcan

Run the remaining steps as `vulcan`.

```bash
sudo -H -u vulcan bash
```

Skip this block if `/var/lib/vulcan/vulcan.env` exists.

```bash
(
  umask 077
  set -o noclobber
  secret=$(/opt/vulcan/ruby/bin/ruby -rsecurerandom \
    -e 'puts SecureRandom.hex(64)') &&
  cat > /var/lib/vulcan/vulcan.env <<EOF
PATH=/opt/vulcan/ruby/bin:/usr/local/bin:/usr/bin:/bin
RAILS_ENV=production
SECRET_KEY_BASE=$secret
DATABASE_HOST=/var/run/postgresql
DATABASE_NAME=vulcan_production
POSTGRES_USER=vulcan
VULCAN_ENABLE_LOCAL_LOGIN=true
VULCAN_ENABLE_USER_REGISTRATION=false
VULCAN_FIRST_USER_ADMIN=false
RUBY_YJIT_ENABLE=1
EOF
)
```

Add any [site settings](../getting-started/configuration.md) to `vulcan.env`.
Quote values containing spaces.

### 4. Prepare the database and create an administrator

Load the settings in each new shell and after editing `vulcan.env`.

```bash
cd /opt/vulcan/app
set -a
. /var/lib/vulcan/vulcan.env
set +a
```

Check the native gems.

```bash
bundle check &&
  bundle exec ruby -ropenssl -rpg -rnokogiri -rffi -rcommonmarker \
    -e 'puts "Native gems loaded"'
```

The administrator password requires at least 15 characters, including two
uppercase letters, two lowercase letters, two digits and two special characters.

```bash
./bin/rails db:prepare && ./bin/rails db:create_admin
```

::: details Optional — load the bundled SRGs and STIGs

```bash
./bin/rails runner '
  require Rails.root.join("lib/seed_helpers")
  load Rails.root.join("db/seeds/data/02_srgs.rb")
  load Rails.root.join("db/seeds/data/03_stigs.rb")
'
```

:::

### 5. Start and verify Vulcan

```bash
RAILS_FORCE_SSL=false ./bin/rails server -b 127.0.0.1 -p 3000
```

In another terminal on the VM, confirm both requests return HTTP 200.

```bash
curl -I http://127.0.0.1:3000/up
curl -I http://127.0.0.1:3000/docs/
```

Sign in as the administrator at `http://127.0.0.1:3000`.
For SSH access, forward the port with `-L 3000:127.0.0.1:3000`.

Press Ctrl+C to stop Rails.

## Updating an existing offline install

1. Review the [upgrade guide](./upgrade-guide.md). Repeat Part 1 with the new release tag
   and verify the checksum on the offline VM.
2. Stop Rails with Ctrl+C. Back up the database and `/var/lib/vulcan`, then move
   `/opt/vulcan` to a backup location.
3. Run only the second block in [step 1](#_1-verify-and-unpack-the-archive) with the new archive name.
   Keep the existing account, storage and `vulcan.env`, including `SECRET_KEY_BASE`.
4. As `vulcan`, run the first two blocks in [step 4](#_4-prepare-the-database-and-create-an-administrator)
   to load the settings and check the gems. Then run the upgrade.

   ```bash
   ./bin/rails db:prepare &&
     ./bin/rails upgrade:auto &&
     ./bin/rails upgrade:verify
   ```

5. Resolve any errors, then [start and verify Vulcan](#_5-start-and-verify-vulcan).
