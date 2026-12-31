# Bare Metal Deployment

This guide covers deploying Vulcan directly on Linux servers without containerization, suitable for on-premises installations or dedicated servers.

## Prerequisites

- Ubuntu 20.04+ or RHEL/CentOS 8+ server
- Root or sudo access
- Minimum 2GB RAM, 2 CPU cores
- PostgreSQL database server (the project's Compose files use `postgres:18-alpine`, so 18 is the tested version)
- Domain name with SSL certificate (recommended)

## System Preparation

### 1. Update System Packages

```bash
# Ubuntu/Debian
sudo apt-get update && sudo apt-get upgrade -y

# RHEL/CentOS
sudo yum update -y
```

### 2. Install Dependencies

```bash
# Ubuntu/Debian
sudo apt-get install -y build-essential git curl wget \
  libpq-dev libssl-dev libreadline-dev zlib1g-dev \
  libyaml-dev libffi-dev libgdbm-dev libncurses5-dev \
  automake libtool bison nginx

# RHEL/CentOS
sudo yum groupinstall -y "Development Tools"
sudo yum install -y git curl wget postgresql-devel \
  openssl-devel readline-devel zlib-devel libyaml-devel \
  libffi-devel gdbm-devel ncurses-devel automake \
  libtool bison nginx
```

Node.js is installed with [mise](https://mise.jdx.dev) from the application checkout, at the version the project pins (step 3 of the application setup). npm comes with it.

### 3. Create the Application User

Vulcan is built and run by a user of its own, who needs no administrator rights:

```bash
sudo useradd -m -s /bin/bash vulcan
sudo mkdir -p /var/www/vulcan
sudo chown vulcan:vulcan /var/www/vulcan
```

**Run the commands of the next two sections, for Ruby and Node.js, and all of
[Application Deployment](#application-deployment) as this user:** `sudo su - vulcan`. Run everything else with your
own account.

## Ruby Installation

### Using rbenv (Recommended)

```bash
# Install rbenv
git clone https://github.com/rbenv/rbenv.git ~/.rbenv
echo 'export PATH="$HOME/.rbenv/bin:$PATH"' >> ~/.bashrc
echo 'eval "$(rbenv init -)"' >> ~/.bashrc
source ~/.bashrc

# Install ruby-build
git clone https://github.com/rbenv/ruby-build.git ~/.rbenv/plugins/ruby-build

# Install Ruby 3.4.13
rbenv install 3.4.13
rbenv global 3.4.13
ruby -v  # Verify installation
```

::: tip
`.ruby-version` is the source of truth. Check that file in the revision you are
deploying and install the version it names — `bundle install` fails on a mismatch.
:::

rbenv compiles Ruby against the system OpenSSL. If you install Ruby with mise instead, set `MISE_RUBY_COMPILE=true` first so it does the same; mise's default prebuilt Ruby carries its own OpenSSL, which does not use the host's FIPS-validated module on a FIPS-enabled host.

### Using RVM (Alternative)

```bash
# Install RVM
curl -sSL https://get.rvm.io | bash -s stable
source ~/.rvm/scripts/rvm

# Install Ruby 3.4.13
rvm install 3.4.13
rvm use 3.4.13 --default
ruby -v  # Verify installation
```

## Node.js Installation

The asset build runs esbuild and sass, so it needs Node.js at the version the project pins. Install
[mise](https://mise.jdx.dev/getting-started.html), which reads that version from the checkout. Run this as the
user that builds the application, `vulcan` if you followed this guide:

```bash
curl -fsSL https://mise.run | sh
echo 'eval "$(~/.local/bin/mise activate bash)"' >> ~/.bashrc
source ~/.bashrc
```

Node.js itself is installed in [step 3](#_3-install-application-dependencies) of the application setup, from the checkout.

## PostgreSQL Setup

### Install PostgreSQL

```bash
# Ubuntu/Debian
sudo apt-get install -y postgresql postgresql-contrib
sudo systemctl start postgresql
sudo systemctl enable postgresql

# RHEL/CentOS
sudo yum install -y postgresql-server postgresql-contrib
sudo postgresql-setup --initdb
sudo systemctl start postgresql
sudo systemctl enable postgresql
```

::: tip
Distribution packages often lag several major versions behind. If you want to match the version
the project tests against, install from the [PostgreSQL APT or YUM
repository](https://www.postgresql.org/download/) instead.
:::

### Create Database and User

```bash
sudo -u postgres psql

# In PostgreSQL prompt:
CREATE USER vulcan_user WITH PASSWORD 'secure_password';
CREATE DATABASE vulcan_production OWNER vulcan_user;
GRANT ALL PRIVILEGES ON DATABASE vulcan_production TO vulcan_user;
\q
```

## Application Deployment

### 1. Log in as the Application User

```bash
sudo su - vulcan
```

### 2. Clone Repository

```bash
git clone https://github.com/mitre/vulcan.git /var/www/vulcan
cd /var/www/vulcan
```

### 3. Install Application Dependencies

```bash
# Install bundler
gem install bundler

# Install Ruby dependencies
bundle config set --local deployment 'true'
bundle config set --local without 'development test'
bundle install

# Install Node.js at the version in mise.lock, then the npm packages
mise trust && mise install node
npm ci
```

::: tip
`assets:precompile` builds the assets and the documentation site on this host, so the tools for both,
such as esbuild, sass and VitePress, are regular `dependencies`. The build therefore also works when
`NODE_ENV=production` is set, which makes npm leave out `devDependencies`.
:::

### 4. Configure Application

The settings are environment variables; [Environment Variables](/getting-started/environment-variables) lists them.

```bash
# The file holds passwords and keys, so only its owner may read it
install -m 600 /dev/null .env.production

cat > .env.production << EOF
RAILS_ENV=production
DATABASE_URL=postgresql://vulcan_user:secure_password@localhost/vulcan_production
SECRET_KEY_BASE=$(openssl rand -hex 64)
# VULCAN_CONTACT_EMAIL doubles as the default SMTP username
VULCAN_CONTACT_EMAIL=admin@example.com
VULCAN_APP_URL=https://vulcan.example.com
# For SMTP email delivery, add:
# VULCAN_ENABLE_SMTP=true
# VULCAN_SMTP_ADDRESS=smtp.example.com
# VULCAN_SMTP_PORT=587
# VULCAN_SMTP_AUTHENTICATION=plain
# VULCAN_SMTP_SERVER_PASSWORD=your_smtp_password
# Note: VULCAN_SMTP_SERVER_USERNAME defaults to VULCAN_CONTACT_EMAIL
EOF
```

You need a `config/vulcan.yml` only for a setting that has no variable, such as [GitHub sign-in](auth/github.md). It
replaces `config/vulcan.default.yml` as a whole, new defaults of later releases included, so compare the two at
every [upgrade](upgrade-guide.md#your-own-settings-files).

### 5. Setup Database

```bash
# Load environment variables (set -a exports every assignment in the file,
# and sourcing tolerates the comments that `export $(... | xargs)` chokes on)
set -a && . ./.env.production && set +a

# Create the schema and run any pending migrations
bundle exec rails db:prepare

# Precompile assets. The setting skips a second install of the npm packages; step 3 did it
SKIP_YARN_INSTALL=1 bundle exec rails assets:precompile
```

### 6. Create the Admin User

`db:prepare` runs the admin bootstrap automatically when `VULCAN_ADMIN_EMAIL` is set — add it to
`.env.production` before the step above and the admin is created for you (a compliant random
password is generated and logged if `VULCAN_ADMIN_PASSWORD` is omitted).

Otherwise, create one interactively:

```bash
bundle exec rails db:create_admin
```

The task prompts for name, email and password. Passwords must satisfy the configured complexity
policy (DoD "2222" by default: 15 characters, 2 each of upper, lower, digit and special).

## Web Server Configuration

### Nginx with Puma

1. **Puma** — the repository ships `config/puma.rb`; you do not need to write one. It listens on
   `PORT` (default `3000`), sizes its thread pool from `RAILS_MAX_THREADS` (default `3`), and only
   writes a PID file when `PIDFILE` is set. Set those in `.env.production` if you want different
   values.

2. **Configure Nginx** (`/etc/nginx/sites-available/vulcan`):

```nginx
upstream vulcan_app {
    server 127.0.0.1:3000;
}

server {
    listen 80;
    server_name vulcan.example.com;
    return 301 https://$server_name$request_uri;
}

server {
    listen 443 ssl http2;
    server_name vulcan.example.com;

    ssl_certificate /etc/ssl/certs/vulcan.crt;
    ssl_certificate_key /etc/ssl/private/vulcan.key;

    root /var/www/vulcan/public;
    client_max_body_size 100M;

    location / {
        try_files $uri @app;
    }

    location @app {
        proxy_pass http://vulcan_app;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_set_header X-Forwarded-Ssl on;
        proxy_set_header X-Forwarded-Port $server_port;
        proxy_set_header X-Forwarded-Host $host;
    }

    location ~ ^/(assets|packs)/ {
        gzip_static on;
        expires 1y;
        add_header Cache-Control public;
        add_header Last-Modified "";
        add_header ETag "";
    }

    error_page 500 502 503 504 /500.html;
    error_page 404 /404.html;
    error_page 422 /422.html;
}
```

3. **Enable site**:

```bash
sudo ln -s /etc/nginx/sites-available/vulcan /etc/nginx/sites-enabled/
sudo nginx -t
sudo systemctl reload nginx
```

## Process Management with systemd

### Create systemd Service

```bash
sudo nano /etc/systemd/system/vulcan.service
```

```ini
[Unit]
Description=Vulcan Puma Application Server
After=network.target postgresql.service
Requires=postgresql.service

[Service]
Type=simple
User=vulcan
WorkingDirectory=/var/www/vulcan
Environment="RAILS_ENV=production"
EnvironmentFile=/var/www/vulcan/.env.production

ExecStart=/home/vulcan/.rbenv/shims/bundle exec puma -C config/puma.rb
ExecReload=/bin/kill -USR2 $MAINPID
ExecStop=/bin/kill -TERM $MAINPID

Restart=always
RestartSec=10

StandardOutput=append:/var/log/vulcan/puma.log
StandardError=append:/var/log/vulcan/puma.error.log

[Install]
WantedBy=multi-user.target
```

### Enable and Start Service

```bash
# Create log directory
sudo mkdir -p /var/log/vulcan
sudo chown vulcan:vulcan /var/log/vulcan

# Enable and start service
sudo systemctl daemon-reload
sudo systemctl enable vulcan.service
sudo systemctl start vulcan.service
sudo systemctl status vulcan.service
```

## SSL Certificate Setup

### Using Let's Encrypt

```bash
# Install Certbot
sudo apt-get install -y certbot python3-certbot-nginx  # Ubuntu
sudo yum install -y certbot python3-certbot-nginx      # RHEL/CentOS

# Obtain certificate
sudo certbot --nginx -d vulcan.example.com

# Auto-renewal
sudo certbot renew --dry-run
```

### Using Self-Signed Certificate (Development)

```bash
sudo openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
  -keyout /etc/ssl/private/vulcan.key \
  -out /etc/ssl/certs/vulcan.crt
```

## Firewall Configuration

```bash
# Ubuntu with ufw
sudo ufw allow 22/tcp   # SSH
sudo ufw allow 80/tcp   # HTTP
sudo ufw allow 443/tcp  # HTTPS
sudo ufw enable

# RHEL/CentOS with firewalld
sudo firewall-cmd --permanent --add-service=ssh
sudo firewall-cmd --permanent --add-service=http
sudo firewall-cmd --permanent --add-service=https
sudo firewall-cmd --reload
```

## Log Rotation

Create `/etc/logrotate.d/vulcan`:

```text
/var/log/vulcan/*.log {
    daily
    missingok
    rotate 30
    compress
    delaycompress
    notifempty
    create 0640 vulcan vulcan
    sharedscripts
    postrotate
        systemctl reload vulcan.service
    endscript
}
```

## Monitoring

### Health Check Endpoint

```bash
# Liveness check (no database)
curl https://vulcan.example.com/up

# Readiness check (database connectivity)
curl https://vulcan.example.com/health_check
```

### System Monitoring

```bash
# Install monitoring tools
sudo apt-get install -y htop iotop nethogs

# Monitor application
sudo journalctl -u vulcan -f
tail -f /var/log/vulcan/puma.log
```

## Backup Strategy

### Database Backup Script

```bash
#!/bin/bash
# /usr/local/bin/backup-vulcan.sh

BACKUP_DIR="/var/backups/vulcan"
DATE=$(date +%Y%m%d_%H%M%S)
DB_NAME="vulcan_production"

mkdir -p $BACKUP_DIR

# Database backup
pg_dump -U vulcan_user -h localhost $DB_NAME | gzip > $BACKUP_DIR/db_$DATE.sql.gz

# Application files backup
tar -czf $BACKUP_DIR/files_$DATE.tar.gz /var/www/vulcan/storage

# Keep only last 30 days of backups
find $BACKUP_DIR -type f -mtime +30 -delete
```

### Cron Job for Automated Backups

```bash
# Add to crontab
0 2 * * * /usr/local/bin/backup-vulcan.sh
```

## Performance Tuning

### PostgreSQL Optimization

Edit `/etc/postgresql/*/main/postgresql.conf`:

```ini
shared_buffers = 256MB
effective_cache_size = 1GB
maintenance_work_mem = 64MB
checkpoint_completion_target = 0.9
wal_buffers = 16MB
random_page_cost = 1.1
effective_io_concurrency = 200
min_wal_size = 1GB
max_wal_size = 4GB
```

### Application Tuning

```bash
# Set in .env.production
RAILS_MAX_THREADS=5        # Puma threads per process; also sets the Active Record pool size
WEB_CONCURRENCY=2          # Puma worker processes; omit or 0 for a single process
PORT=3000                  # Puma listen port
```

`RAILS_MAX_THREADS` sizes both halves of one process: `config/puma.rb` uses it for the thread pool
and `config/database.yml` uses it for `pool`, so those two can never drift apart. There is no
`DATABASE_POOL` variable.

`WEB_CONCURRENCY` sizes the number of processes. `config/puma.rb` starts this many workers and preloads
the application for them; unset or `0` runs a single process.

Size for the product, not for either number alone. The pool is **per process**, so
`WEB_CONCURRENCY=2` with `RAILS_MAX_THREADS=5` opens 10 database connections and runs two copies of
the application — set PostgreSQL's `max_connections` and the host's memory accordingly. Note that
`.env.production.example` ships `WEB_CONCURRENCY=2`, so a deployment built from that template is
already in cluster mode.

## Troubleshooting

### Application Won't Start

```bash
# Check service status
sudo systemctl status vulcan

# Check logs
sudo journalctl -u vulcan -n 100

# Test configuration
cd /var/www/vulcan
bundle exec rails c
```

### Database Connection Issues

```bash
# Test connection
psql -U vulcan_user -h localhost -d vulcan_production

# Check PostgreSQL status
sudo systemctl status postgresql
```

### Permission Issues

```bash
# Fix ownership
sudo chown -R vulcan:vulcan /var/www/vulcan

# Fix permissions: vulcan may write, Nginx may read. The capital X keeps scripts executable
sudo chmod -R u=rwX,go=rX /var/www/vulcan

# This file holds passwords and keys: only vulcan may read it. Do the same for config/vulcan.yml if you have one
sudo chmod 600 /var/www/vulcan/.env.production
```

::: warning If you used this section before v2.5.0
It set every file to mode 644. Every user of the server could then read `.env.production`, and the scripts were no
longer executable. Run the commands above. If other people have an account on the server, replace the database
password and `SECRET_KEY_BASE`. Then, as `vulcan`, restore the scripts and install the npm packages again:

```bash
cd /var/www/vulcan
git ls-files --stage | grep '^100755' | cut -f2 | xargs chmod a+x
npm ci
```
:::

## Security Hardening

1. **Disable root SSH login**
2. **Configure fail2ban**
3. **Enable SELinux/AppArmor**
4. **Regular security updates**
5. **Implement database connection encryption**
6. **Use secrets management for credentials**

## Maintenance Commands

```bash
# Clear cache, with the service's settings
cd /var/www/vulcan
( set -a; . ./.env.production; set +a; bundle exec rails tmp:cache:clear )

# Database maintenance (PostgreSQL autovacuum handles this routinely)
psql -U vulcan_user -h localhost -d vulcan_production -c 'VACUUM ANALYZE'
```

To update the application, follow [Bare Metal](upgrade-guide.md#bare-metal) in the Upgrade Guide. It also has
the version-specific steps — `rake upgrade:preflight`
reports what a given upgrade will change before you apply it.