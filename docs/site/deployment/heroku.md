# Heroku Deployment

This guide covers deploying Vulcan to Heroku, a platform-as-a-service (PaaS) that enables developers to build and run applications entirely in the cloud.

## Prerequisites

- Heroku account with a payment method; Heroku has no free plan
- Heroku CLI installed locally
- Git repository with Vulcan code
- PostgreSQL add-on (Heroku Postgres)

## Quick Deploy

### Deploy with Heroku Button

[![Deploy to Heroku](https://www.herokucdn.com/deploy/button.svg)](https://heroku.com/deploy?template=https://github.com/mitre/vulcan)

::: warning
Use the button only to try Vulcan out. The app is public as soon as it is deployed, and the first person to
register becomes its administrator. For anything you want to keep, use the manual deployment, which creates
the administrator before the app opens.
:::

### Manual Deployment

1. **Create a new Heroku app**:
```bash
heroku create your-vulcan-app
```

2. **Add PostgreSQL database**:
```bash
heroku addons:create heroku-postgresql:essential-0
```

3. **Set required environment variables**:
```bash
# Ruby buildpack configuration
heroku config:set RAILS_ENV=production

# Application configuration
heroku config:set SECRET_KEY_BASE=$(rails secret)
heroku config:set VULCAN_CONTACT_EMAIL=admin@example.com

# The app's address. Heroku adds an identifier to the name, so ask for it
heroku config:set VULCAN_APP_URL="$(heroku apps:info -s | sed -n 's#^web_url=\(.*\)/$#\1#p')"

# The first administrator, created in step 5
heroku config:set VULCAN_FIRST_USER_ADMIN=false
heroku config:set VULCAN_ADMIN_EMAIL=admin@example.com

# Keep the app closed until that administrator exists. Otherwise a stranger could register with that
# address first, and step 5 would make their account the administrator
heroku maintenance:on
```

   Add the buildpacks in this order (`app.json` lists the same three, but Heroku reads it only for Heroku Button and review apps):
   ```bash
   heroku buildpacks:add heroku/nodejs
   heroku buildpacks:add https://github.com/gaffneyc/heroku-buildpack-jemalloc.git
   heroku buildpacks:add heroku/ruby

   # The jemalloc buildpack does nothing until this is set
   heroku config:set JEMALLOC_ENABLED=true
   ```
   The Node.js buildpack takes the Node.js release line from `engines.node` in `package.json`, and installs the packages with npm because the lockfile it finds is `package-lock.json`. npm comes with Node.js; the Ruby buildpack installs the Ruby version recorded in `Gemfile.lock`.

4. **Deploy the application**:
```bash
git push heroku master
```

Migrations run automatically via the Procfile release phase (`bundle exec rails db:migrate`). No manual migration step is needed.

5. **Create the administrator** with the address from step 3. The release phase runs `db:migrate`, not
   `db:prepare`, so this does not happen by itself:

   ```bash
   heroku run rake admin:bootstrap
   ```

   The output has to say `Admin user ... created successfully`. It also shows the generated password once. To
   choose the password yourself, set `VULCAN_ADMIN_PASSWORD` before this step. It needs at least 15 characters,
   with two each of upper case, lower case, digits and special characters; with a weaker one the output says
   `Failed to create admin user` and no account exists.

6. **Open the app**, but only when step 5 created the administrator. Then sign in and change the password:

   ```bash
   heroku maintenance:off
   ```

## Configuration

### Essential Environment Variables

```bash
# Database (automatically set by Heroku Postgres)
DATABASE_URL=postgres://...

# Rails configuration
SECRET_KEY_BASE=your-secret-key
RAILS_ENV=production

# Vulcan configuration
VULCAN_CONTACT_EMAIL=admin@example.com
VULCAN_APP_URL=https://your-app-1234567890ab.herokuapp.com   # the Web URL of `heroku apps:info`
VULCAN_WELCOME_TEXT="Welcome to Vulcan"

# Email configuration (Community Best Practice)
# Simple setup: Most deployments only need VULCAN_CONTACT_EMAIL
# Following Rails community standard like OpenProject/Alonetone
VULCAN_CONTACT_EMAIL=support@yourcompany.com

# Recommended: Use professional email service (avoid Gmail SMTP)
# Option 1: Mailgun (Free tier: 100 emails/day)
heroku addons:create mailgun:starter
VULCAN_ENABLE_SMTP=true
VULCAN_SMTP_ADDRESS=smtp.mailgun.org
VULCAN_SMTP_PORT=587
VULCAN_SMTP_AUTHENTICATION=plain
# VULCAN_SMTP_SERVER_USERNAME automatically defaults to VULCAN_CONTACT_EMAIL
VULCAN_SMTP_SERVER_PASSWORD=your-mailgun-password
VULCAN_SMTP_DOMAIN=your-app.herokuapp.com
VULCAN_SMTP_ENABLE_STARTTLS_AUTO=true

# Option 2: SendGrid (if you need different SMTP username)
VULCAN_ENABLE_SMTP=true
VULCAN_SMTP_ADDRESS=smtp.sendgrid.net
VULCAN_SMTP_PORT=587
VULCAN_SMTP_AUTHENTICATION=plain
VULCAN_SMTP_SERVER_USERNAME=apikey  # Override when different from contact_email
VULCAN_SMTP_SERVER_PASSWORD=your-sendgrid-api-key
VULCAN_SMTP_DOMAIN=heroku.com
VULCAN_SMTP_ENABLE_STARTTLS_AUTO=true
```

### Classification Banner & Consent Modal

For DoD/government deployments, enable the classification banner and consent modal:

```bash
# Classification banner (top + bottom of every page)
heroku config:set VULCAN_BANNER_ENABLED=true
heroku config:set VULCAN_BANNER_TEXT=UNCLASSIFIED
heroku config:set VULCAN_BANNER_BACKGROUND_COLOR=#007a33
heroku config:set VULCAN_BANNER_TEXT_COLOR=#ffffff

# Consent/terms-of-use modal (blocks access until acknowledged)
heroku config:set VULCAN_CONSENT_ENABLED=true
heroku config:set VULCAN_CONSENT_VERSION=1
heroku config:set VULCAN_CONSENT_TITLE="Acceptable Use Policy"
heroku config:set VULCAN_CONSENT_CONTENT="By using this system you agree to the **acceptable use policy**."
heroku config:set VULCAN_CONSENT_TTL=0
```

Consent acknowledgment is tracked server-side in the Rails session (AC-8 compliant). `VULCAN_CONSENT_TTL=0` means consent is required every session (DoD default). Set to `24h` or `12h` for less strict environments. Consent content supports Markdown. Increment `VULCAN_CONSENT_VERSION` to re-prompt all users after policy changes.

See [Configuration](/getting-started/configuration#configure-classification-banner) for the full DoD color table.

### Authentication Providers

For OAuth/OIDC authentication, add:

```bash
# OIDC
VULCAN_ENABLE_OIDC=true
VULCAN_OIDC_ISSUER_URL=https://your-provider.com
VULCAN_OIDC_CLIENT_ID=your-client-id
VULCAN_OIDC_CLIENT_SECRET=your-client-secret
```

GitHub OAuth has no environment-variable form — Devise reads it from `Settings.providers`, which
exists only in `config/vulcan.yml`. See [GitHub OAuth setup](auth/github.md).

## Add-ons

### Recommended Add-ons

1. **Heroku Postgres** (Required)
   ```bash
   heroku addons:create heroku-postgresql:essential-0
   ```

2. **SendGrid** (Email service)
   ```bash
   heroku addons:create sendgrid:essentials50k
   ```

3. **Papertrail** (Logging)
   ```bash
   heroku addons:create papertrail:choklad
   ```

4. **New Relic** (Application monitoring)
   ```bash
   heroku addons:create newrelic:wayne
   ```

5. **Heroku Scheduler** (Background jobs)
   ```bash
   heroku addons:create scheduler:standard
   ```

## Scaling

### Dyno Configuration

```bash
# Scale web dynos
heroku ps:scale web=1

# For production workloads
heroku ps:scale web=2:standard-2x
```

Vulcan has no worker process: the `Procfile` defines only `web` and `release`.

A basic dyno has 512 MB, which fits one Vulcan process. Set `WEB_CONCURRENCY` above `0` only on a larger
dyno; see [Environment Variables](/getting-started/environment-variables).

### Database Scaling

```bash
# To another plan of the same tier; `heroku addons` shows the add-on's name
heroku addons:upgrade postgresql-example-12345 heroku-postgresql:essential-1
```

From an Essential plan to a Standard one, create a new database and copy the data. A write that arrives after
the copy has started is lost, so everything that writes has to stop first. Take one step at a time, and go on
only when the step before worked:

1. Create the new database and wait until it is ready. `heroku addons` then shows the name to use in place of
   `HEROKU_POSTGRESQL_COLOR`:
   ```bash
   heroku addons:create heroku-postgresql:standard-0
   heroku pg:wait
   ```

2. Close the app and stop everything that writes. Maintenance mode only blocks requests: dynos and scheduled
   jobs go on. Note the numbers that `heroku ps` shows, set each process type to `0`, and disable the jobs of
   Heroku Scheduler if you use it:
   ```bash
   heroku maintenance:on
   heroku ps
   heroku ps:scale web=0
   ```

3. Copy the data. If this fails, the app still has its old database: go to step 6.
   ```bash
   heroku pg:copy DATABASE_URL HEROKU_POSTGRESQL_COLOR_URL
   ```

4. Make the new database the app's database:
   ```bash
   heroku pg:promote HEROKU_POSTGRESQL_COLOR_URL
   ```

5. Read the result. The command also ends without an error when the release that attaches the database failed.
   `heroku releases` must show no failed `Attach DATABASE` release, and `heroku pg:info` must show
   `DATABASE_URL` at the new database. If not, leave the app closed and fix the cause; `heroku releases:retry`
   runs a failed release again:
   ```bash
   heroku releases
   heroku pg:info
   ```

6. Start the dynos with the numbers from step 2, enable the scheduled jobs, and open the app:
   ```bash
   heroku ps:scale web=1
   heroku maintenance:off
   ```

Keep the old database until you have checked the app. See
[Changing the plan of a Heroku Postgres database](https://devcenter.heroku.com/articles/updating-heroku-postgres-databases).

## Maintenance

### Updates and Migrations

Migrations run automatically during the Procfile release phase on every deploy. Manual migration is rarely needed.

```bash
# Deploy updates (migrations run automatically)
git push heroku master

# Manual migration (only if needed)
heroku run rails db:migrate

# For large migrations, enable maintenance mode first
heroku maintenance:on
git push heroku master
heroku maintenance:off
```

### Backup and Restore

```bash
# Create backup
heroku pg:backups:capture

# List backups
heroku pg:backups

# Download backup
heroku pg:backups:download

# Restore from backup
heroku pg:backups:restore b001 DATABASE_URL
```

### Logs

```bash
# View recent logs
heroku logs --tail

# View specific process logs
heroku logs --source app --tail

# Export logs to file
heroku logs -n 1500 > production.log
```

## Review Apps

A Review App is a temporary Heroku app for one pull request, with its own fresh database.

### How It Works

The `app.json` in the repository root configures review apps:

| Phase | Command | When | Purpose |
|-------|---------|------|---------|
| **Release** | `db:migrate` (Procfile) | Every deploy | Runs pending migrations (no-op on first deploy) |
| **Postdeploy** | `db:schema:load db:seed admin:bootstrap` | First deploy only | Loads schema, seeds data, creates admin |

`app.json` has two lists of settings. Heroku does not merge them: for a review app, `environments.review.env`
replaces the general `env`, so it repeats every setting of the general list. The Heroku Button uses the general
one.

The postdeploy uses `DISABLE_DATABASE_ENVIRONMENT_CHECK=1` because review apps run with `RAILS_ENV=production` and `db:schema:load` (the rake task) checks for protected environments. This flag is safe here — review apps always have fresh, empty databases.

> **Important**: `DISABLE_DATABASE_ENVIRONMENT_CHECK` must NEVER be set for production or staging. It only appears in the review app postdeploy script. See `spec/config/database_safety_spec.rb` for regression tests enforcing this.

### Database Strategy

| Environment | DB Command | Safety |
|-------------|-----------|--------|
| **Production** | `db:migrate` (Procfile release) | Only runs pending migrations, never destructive |
| **Staging** | `db:migrate` (Procfile release) | Same as production |
| **Review Apps** | `db:schema:load` (postdeploy, once) | Fresh DB only, flag scoped to one-time script |
| **Docker** | `db:prepare` (entrypoint) | Creates if missing, migrates if exists, no flag needed |

### Setup

1. The `app.json` is already configured in the repository root
2. Enable Review Apps in your Heroku Pipeline settings
3. Create a review app from the pipeline's page in the Heroku Dashboard, or from the command line. If the
   pipeline is set to create them automatically, each pull request gets one by itself.
   ```bash
   heroku reviewapps:create -p your-pipeline -b your-branch --wait
   ```

Each review app has:

- A fresh PostgreSQL database (Essential-0 plan) with the schema from `db/schema.rb`
- Demo data and the [demo accounts](/development/seed-system). They have the default password from the
  repository and the app is public, so put nothing real in it.

Heroku deletes a review app when its pull request closes only if it was created automatically. Delete one that
you created yourself, because it costs money while it exists:

```bash
heroku apps:destroy -a name-of-the-review-app
```

## Troubleshooting

### Common Issues

1. **Assets not loading**

   The assets are built during the deploy. Rails 8 serves them by default, so there is no
   `RAILS_SERVE_STATIC_FILES` to set — if assets 404, they were not built. `heroku run` cannot repair that: it
   works in a dyno of its own, whose files are thrown away. Read the build log and deploy again:
   ```bash
   git commit --allow-empty -m "Build again"
   git push heroku master
   ```

2. **Database connection errors**
   ```bash
   # Check database URL
   heroku config:get DATABASE_URL
   
   # Restart database
   heroku pg:restart
   ```

3. **Memory issues**
   ```bash
   # A dyno that needs more memory than it has logs "Error R14"
   heroku logs -n 1500 | grep R14
   
   # Scale to larger dyno
   heroku ps:resize web=standard-2x
   ```

4. **Deployment failures**
   ```bash
   # The builds commands are a plugin; install it once
   heroku plugins:install @heroku-cli/heroku-builds

   # Check build log
   heroku builds:output
   
   # Clear build cache
   heroku builds:cache:purge
   ```

## Security Considerations

1. **Use strong SECRET_KEY_BASE**
   ```bash
   heroku config:set SECRET_KEY_BASE=$(openssl rand -hex 64)
   ```

2. **Enable HTTPS only**
   - Heroku provides SSL certificates automatically
   - Force SSL in Rails configuration

3. **Restrict database access**
   - Use Heroku Private Spaces for sensitive data
   - Enable database encryption at rest

4. **Regular updates**
   ```bash
   # Buildpacks track their latest release on each deploy; check the order
   heroku buildpacks
   
   # Update dependencies
   bundle update --conservative
   ```

## Cost Optimization

- Use Eco dynos for development ($5/month for the account); they sleep after 30 minutes without traffic
- Use Heroku Postgres Essential-0 for small projects ($5/month)
- Delete review apps that you no longer need
- Monitor usage with `heroku ps:type`

## Additional Resources

- [Heroku Ruby Support](https://devcenter.heroku.com/articles/ruby-support)
- [Heroku Postgres Documentation](https://devcenter.heroku.com/articles/heroku-postgresql)
- [Rails on Heroku Guide](https://devcenter.heroku.com/articles/getting-started-with-rails8)