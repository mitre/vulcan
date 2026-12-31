# Vulcan

[![CI](https://github.com/mitre/vulcan/actions/workflows/ci.yml/badge.svg)](https://github.com/mitre/vulcan/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/License-Apache%202.0-blue.svg)](https://opensource.org/licenses/Apache-2.0)
[![Latest Release](https://img.shields.io/github/v/release/mitre/vulcan)](https://github.com/mitre/vulcan/releases/latest)
[![Docker Pulls](https://img.shields.io/docker/pulls/mitre/vulcan)](https://hub.docker.com/r/mitre/vulcan)

## Overview

Vulcan is a comprehensive tool designed to streamline the creation of STIG-ready security guidance documentation and InSpec automated validation profiles. It bridges the gap between security requirements and practical implementation, enabling organizations to develop both human-readable instructions and machine-readable validation code simultaneously.

### What is Vulcan?

Vulcan models the Security Technical Implementation Guide (STIG) creation process, facilitating the alignment of security controls from high-level DISA Security Requirements Guides (SRGs) into [STIGs](https://public.cyber.mil/stigs/) tailored to specific system components. Content developed with Vulcan can be submitted to DISA for peer review and formal publication as official STIGs.

### Key Features

- **📋 STIG Process Modeling**: Manages the complete workflow between vendors and sponsors
- **🔍 InSpec Integration**: Write and test validation code locally or across SSH, AWS, and Docker targets
- **📊 Control Management**: Track control status, revision history, and relationships
- **👥 Collaborative Authoring**: Multiple authors can work on control sets with built-in review workflows
- **🔗 Cross-Reference Capabilities**: Look up related controls across published STIGs
- **📚 STIG Library**: View and reference DISA-published STIG content
- **🔒 Security**: PBKDF2-SHA512 password hashing, DoD-aligned password policy, account lockout, rate limiting, session limits, and a full audit trail
- **🔑 Flexible Authentication**: Support for local, GitHub, LDAP, and OIDC/OKTA providers
- **📬 Notifications**: Email and Slack integration for workflow updates

## 🚀 Quick Start

### Latest Release: [v2.4.2](https://github.com/mitre/vulcan/releases/tag/v2.4.2)

```bash
# Pull the latest released Docker image.
# Released tags carry no leading "v" (the release workflow strips it), so pin a
# specific release as mitre/vulcan:<x.y.z> when you need a fixed version.
docker pull mitre/vulcan:release-latest

# Or use docker compose for a complete setup
wget https://raw.githubusercontent.com/mitre/vulcan/master/docker-compose.yml
wget https://raw.githubusercontent.com/mitre/vulcan/master/setup-docker-secrets.sh
chmod +x setup-docker-secrets.sh
./setup-docker-secrets.sh
docker compose up
```

The first user to register becomes admin automatically.

For detailed release notes, see the [Changelog](./CHANGELOG.md).

## 📚 Documentation

- **[📖 Full Documentation](https://mitre.github.io/vulcan/)** - the published copy of
  Vulcan's documentation site. A running Vulcan instance serves the same site at `/docs`.
  The site's About page is the authoritative project overview; installation,
  configuration, the user guide, and the API reference live there too.
- [Security Guidance Training](https://mitre.github.io/saf-training/courses/guidance/) - MITRE SAF training course
- [Contributing Guidelines](./CONTRIBUTING.md)

### Working with Documentation

The documentation uses [VitePress](https://vitepress.dev/) in `docs/` with its own Vue 3 dependencies (isolated from the Rails app's Vue 2). All commands run from the project root:

```bash
npm ci                # Once: the tool that the next command uses
npm run openapi:docs  # First time, and after a spec change: the API reference data
npm run docs:dev      # Dev server at http://localhost:5173/vulcan/
npm run docs:build    # Build static site
npm run docs:preview  # Preview production build
```

## 🛠️ Technology Stack

Exact versions are pinned in `.ruby-version`, `Gemfile.lock` and `package.json` — treat those as the source of truth.

### Core Framework
- **Ruby 3.4** with **Rails 8.1**
- **PostgreSQL 18** database
- **Node.js 24 LTS** for JavaScript runtime

### Frontend
- **Vue 2.7** (separate instance per page — no shared SPA, no Turbolinks/Turbo)
- **Bootstrap 4** with **Bootstrap-Vue 2**
- **vue-router 3** in hash mode for in-page routing within the component editor and triage views
- **esbuild** for JavaScript bundling (replaced Webpacker)

### Testing & Quality
- **RSpec** for Ruby backend testing
- **Vitest** for Vue component testing
- **ESLint** & **Prettier** for JavaScript linting
- **RuboCop** for Ruby style enforcement
- **Brakeman** for security scanning
- **bundler-audit** for dependency vulnerability scanning

### DevOps & Deployment
- **Docker** with optimized UBI 9 production images (~529MB)
- **GitHub Actions** for CI/CD
- **Heroku** compatible
- **SonarCloud** integration for code quality

## 💻 Development Setup

### Prerequisites

- [mise](https://mise.jdx.dev), which installs the pinned Ruby and Node.js (npm comes with Node.js)
- PostgreSQL 18

### Local Installation

```bash
# Clone the repository
git clone https://github.com/mitre/vulcan.git
cd vulcan

# Install Ruby and Node.js at the versions in mise.lock
mise trust && mise install

# Install the gems and the npm packages, build the assets and the
# documentation site, then create the database with sample data
bin/setup --skip-server

# Start the development server
foreman start -f Procfile.dev

# Or start services separately
rails server
npm run build:watch
```

Access the application at `http://localhost:3000`

### Running Tests

```bash
# Run full backend suite (parallel — 3-4x faster than serial, capped at 8 workers)
bin/parallel_rspec spec/

# Run specific test file
bundle exec rspec spec/models/user_spec.rb

# Run frontend tests
npm run test:unit

# IMPORTANT: After running db:migrate, sync all parallel test databases.
# Parallel tests use separate databases (one per CPU core). New migrations
# only apply to the primary test DB — parallel:prepare propagates to all.
bundle exec rake parallel:prepare

# Run linters
bundle exec rubocop --autocorrect-all
npm run lint

# Security scanning
bundle exec brakeman
bundle exec bundler-audit
```

## 🐳 Docker Deployment

### Production-Ready Docker Setup

1. **Generate secure configuration**:
   ```bash
   ./setup-docker-secrets.sh
   # Choose option 2 for production
   ```

2. **Configure environment** (edit `.env`):
   - Authentication settings (OIDC/LDAP)
   - Application URL and contact email
   - SMTP configuration for notifications

3. **Add SSL certificates** (if behind corporate proxy):
   ```bash
   cp /path/to/certificate.pem ./certs/
   ```

4. **Start the application**:
   ```bash
   docker compose up -d
   ```

5. **Database setup** is automatic — `db:prepare` runs on container start via the Docker entrypoint. No manual step needed.

### Docker Image Features

- **Optimized size**: ~529MB on Red Hat UBI 9 Minimal (Iron Bank / DISA aligned)
- **Memory efficiency**: jemalloc (compiled from source) + YJIT for 20-40% reduction
- **Multi-stage builds** for security and size (Ruby + jemalloc compiled in build stage, stripped before production COPY)
- **Health checks** configured
- **Non-root user** execution (UID 1000)

## 🔐 Authentication Configuration

### OIDC/OKTA Setup (Auto-Discovery)

Vulcan v2.2+ includes automatic OIDC endpoint discovery — the essential configuration:

```bash
VULCAN_ENABLE_OIDC=true
VULCAN_APP_URL=https://your-vulcan-app.com
VULCAN_OIDC_ISSUER_URL=https://your-domain.okta.com/oauth2/default
VULCAN_OIDC_CLIENT_ID=your-client-id
VULCAN_OIDC_CLIENT_SECRET=your-client-secret
VULCAN_OIDC_REDIRECT_URI=https://your-vulcan-app.com/users/auth/oidc/callback
```

Register **two** URIs in your provider's app settings:
- Sign-in: `<app_url>/users/auth/oidc/callback`
- Sign-out: `<app_url>/users/signed_out` (required — providers reject Vulcan's logout without it)

See the **Okta/OIDC setup guide** in the documentation — a running instance serves it
at `/docs/deployment/auth/oidc-okta`, and the [published documentation](https://mitre.github.io/vulcan/)
carries the same page — for the full settings tables, verification checklist, and
troubleshooting.

Supported providers:
- **Okta**
- **Auth0**
- **Keycloak**
- **Azure AD**
- Any OIDC-compliant provider

### LDAP Configuration

```bash
VULCAN_ENABLE_LDAP=true
VULCAN_LDAP_HOST=ldap.example.com
VULCAN_LDAP_PORT=636
VULCAN_LDAP_BASE=dc=example,dc=com
VULCAN_LDAP_BIND_DN=cn=admin,dc=example,dc=com
VULCAN_LDAP_BIND_PASSWORD=your-password
```

## 📋 Maintenance Tasks

### Pull Latest STIGs/SRGs

```bash
# Manual execution
bundle exec rails stig_and_srg_puller:pull

# Schedule in production (cron example)
0 2 * * * cd /app && bundle exec rails stig_and_srg_puller:pull
```

## 🤝 Contributing

We welcome contributions! Please see our [Contributing Guidelines](./CONTRIBUTING.md) for details.

### Development Workflow

1. Fork the repository
2. Create a feature branch (`git checkout -b feature/amazing-feature`)
3. Commit your changes (`git commit -m 'feat: add amazing feature'`)
4. Push to the branch (`git push origin feature/amazing-feature`)
5. Open a Pull Request

### Code Standards

- Follow Ruby style guide (enforced by RuboCop)
- Follow JavaScript style guide (enforced by ESLint)
- Write tests for new features
- Update documentation as needed
- Ensure all tests pass before submitting PR

## 📈 Roadmap

### Upcoming Features

- **Vue 3 Migration**: Modernize frontend framework
- **Bootstrap 5 Upgrade**: Update UI components
- **API v2**: Enhanced REST API with GraphQL support
- **Multi-tenancy**: Support for multiple organizations
- **Advanced Reporting**: Custom dashboards and metrics

See our [detailed roadmap](./ROADMAP.md) for more information.

## 🙏 Acknowledgments

- DISA for STIG and SRG specifications
- The InSpec community for validation framework
- All contributors who have helped improve Vulcan

## 📞 Support

- **Issues**: [GitHub Issues](https://github.com/mitre/vulcan/issues)
- **Discussions**: [GitHub Discussions](https://github.com/mitre/vulcan/discussions)
- **Wiki**: [Project Wiki](https://github.com/mitre/vulcan/wiki)
- **Security Issues**: saf-security@mitre.org
- **General Inquiries**: saf@mitre.org

## 🏢 About MITRE SAF

Vulcan is part of the [MITRE Security Automation Framework (SAF)](https://saf.mitre.org/), a comprehensive suite of tools and libraries designed to automate security validation and compliance checking.

### Related SAF Projects

- **[InSpec](https://www.inspec.io/)**: Compliance automation framework
- **[Heimdall](https://github.com/mitre/heimdall2)**: Security results visualization
- **[SAF CLI](https://github.com/mitre/saf)**: Command-line tools for security automation
- **[SAF Training](https://mitre.github.io/saf-training/)**: Training resources

---

<p align="center">
  Made with ❤️ by the <a href="https://saf.mitre.org/">MITRE Security Automation Framework</a> team
  <br>
A <a href="https://saf.mitre.org">MITRE SAF</a> Initiative
</p>
