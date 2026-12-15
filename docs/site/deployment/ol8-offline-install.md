# OL8 Offline Install

## Offline VM requirements

Before Part 2, have the system administrator install these packages and their
dependencies on the **Oracle Linux 8.10 (x86_64)** VM.

| Purpose | Packages |
| --- | --- |
| System tools | `bash`, `coreutils`, `curl`, `gzip`, `shadow-utils`, `sudo`, `systemd`, `tar`, `vim-minimal` |
| Runtime libraries | `libffi`, `libyaml`, `openssl-libs`, `readline`, `zlib`, and either `libpq` or `libpq5` |
| PostgreSQL 18 (PGDG) | `postgresql18`, `postgresql18-server`, `postgresql18-contrib` |

PostgreSQL 18 must be running locally with peer authentication and the
`plpgsql` and `pg_trgm` extensions available.

## Part 1 — Build on the connected machine

Use the same OS and architecture as the offline VM. Start with an empty
`/opt/vulcan`. Run each part in a fresh Bash session. Stop if a command fails.

If your network inspects HTTPS, trust your organization's CA and set
`NODE_EXTRA_CA_CERTS` to its PEM file. Keep TLS verification enabled.

### 1. Install build dependencies and mise

```bash
sudo dnf -y module enable rust-toolset
sudo dnf -y install git curl jq tar gzip xz bzip2 patch which \
  gcc gcc-c++ make rust cargo clang pkgconf-pkg-config \
  openssl-devel libffi-devel zlib-devel libpq-devel

curl -fsSL https://mise.run | sh
export PATH="$HOME/.local/bin:$PATH"
```

### 2. Clone the release

```bash
sudo install -d -o "$USER" /opt/vulcan
cd /opt/vulcan
git clone --branch v2.4.2 https://github.com/mitre/vulcan.git app
cd app
```

### 3. Install Ruby, Node.js and Yarn

```bash
export MISE_DATA_DIR=/opt/vulcan/mise
MISE_YARN_VERSION=$(
  jq -er '.packageManager | capture("^yarn@(?<v>[^+]+)").v' package.json
) &&
  export MISE_YARN_VERSION &&
  mise trust && mise install &&
  eval "$(mise env -s bash)" &&
  ruby --version && node --version && yarn --version
```

### 4. Install Bundler and production gems from `Gemfile.lock`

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

### 5. Install JavaScript dependencies and build the assets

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
  --exclude='app/vendor/bundle/ruby/*/cache' \
  ruby "$(readlink ruby)" app/.bundle/config \
  app/Gemfile app/Gemfile.lock app/Rakefile app/VERSION app/config.ru \
  app/app app/bin/rails app/bin/rake app/config app/db app/lib \
  app/public app/vendor/bundle app/doc/openapi.yaml \
  app/docs/.vitepress/dist app/LICENSE.md app/NOTICE.md &&
  (cd "$HOME" && sha256sum "$bundle" > "$bundle.sha256")
```

Transfer the archive and its `.sha256` file from your home directory to the offline VM.

## Part 2 — Install on the offline machine

### 1. Verify and unpack the archive

On the offline VM, create the service account and storage directory once.

```bash
sudo useradd --system --user-group --create-home \
  --home-dir /var/lib/vulcan vulcan &&
  sudo install -d -o vulcan -g vulcan /var/lib/vulcan/storage
```

Run the next block from the directory containing the archive and checksum.
`/opt/vulcan` must be absent. If testing on the Part 1 VM, move the build
aside first with `sudo mv -Tn /opt/vulcan /opt/vulcan.build`. For an existing
installation, follow the [upgrade steps](#updating-an-existing-offline-install).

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

Skip `createuser` and `createdb` if the role and database already exist.
If your socket directory differs, update `psql -h` below and `DATABASE_HOST`
in step 3.

```bash
sudo -u postgres createuser vulcan
sudo -u postgres createdb --owner=vulcan vulcan_production
sudo -u vulcan psql -h /var/run/postgresql -d vulcan_production \
  -c 'SELECT current_user'
```

Confirm the query prints `vulcan`.

### 3. Configure Vulcan

In the **offline VM's terminal**, switch to `vulcan`.

```bash
sudo -H -u vulcan bash
```

To create the `.env` file at `/var/lib/vulcan/vulcan.env`, **paste the entire
block into that terminal**, including `(` and `)`. Skip this block if the
file already exists.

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

Edit the file to change `DATABASE_HOST` or add [site settings](../getting-started/configuration.md).
Quote values that contain spaces.

```bash
vi /var/lib/vulcan/vulcan.env
```

### 4. Prepare the database and sign-in account

Load the settings now, in each new `vulcan` shell and after editing `vulcan.env`.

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

Have the administrator install any missing libraries and repeat the check.
When prompted, set an administrator password with at least 15 characters,
including two uppercase letters, two lowercase letters, two digits and two
special characters.

```bash
./bin/rails db:prepare && ./bin/rails db:create_admin
```

### 5. Start and verify Vulcan

```bash
RAILS_FORCE_SSL=false ./bin/rails server -b 127.0.0.1 -p 3000
```

From another terminal on the target, confirm both requests return HTTP 200.

```bash
curl -I http://127.0.0.1:3000/up
curl -I http://127.0.0.1:3000/docs/
```

Stop the test server with Ctrl+C. In production, configure your HTTPS reverse
proxy to set `X-Forwarded-Proto` to `https`. Use the
[systemd example](./bare-metal.md#process-management-with-systemd) with these
service settings.

```ini
User=vulcan
WorkingDirectory=/opt/vulcan/app
EnvironmentFile=/var/lib/vulcan/vulcan.env
ExecStart=/opt/vulcan/app/bin/rails server -b 127.0.0.1 -p 3000
StandardOutput=journal
StandardError=journal
```

Sign in as the administrator. Upload the XCCDF files from `db/seeds/srgs/`
and `db/seeds/stigs/` on the SRGs and STIGs pages.

## Updating an existing offline install

1. Check the [upgrade guide](./upgrade-guide.md) and build the new release on
   a fresh builder. Transfer and verify the new archive and checksum.
2. Stop Vulcan. Back up the database and `/var/lib/vulcan`, then move
   `/opt/vulcan` to a backup location.
3. Run only the second block in Part 2, step 1. Reuse the existing account,
   storage and `/var/lib/vulcan/vulcan.env`, including its `SECRET_KEY_BASE`.
4. As `vulcan`, load the environment and check the gems as in Part 2, step 4. Run
   `./bin/rails db:prepare`, `./bin/rails upgrade:auto` and
   `./bin/rails upgrade:verify` in order.
5. Resolve any reported issues, restart Vulcan and check `/up` and `/docs/`.
