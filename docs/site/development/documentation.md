# Documentation System Guide

How to work with Vulcan's documentation.

## Overview

Vulcan uses [VitePress](https://vitepress.dev/) for documentation:
- Fast development with hot-reload
- Vue 3 powered components
- Markdown-centric with Vue enhancements
- Static site generation for GitHub Pages

## Separate Dependencies (Vue 2/3 Isolation)

The documentation has its own `package.json` in `docs/` — separate from the Rails app. This is intentional:

- **Rails app**: Vue 2.7 + Bootstrap 4 (in root `package.json`)
- **Documentation**: VitePress with Vue 3 (in `docs/package.json`)

The root `package.json` scripts (`npm run docs:dev`, etc.) handle this transparently — they install the docs dependencies with `npm ci` before running VitePress. You never need to `cd docs` manually.

## Commands (from project root)

```bash
npm run openapi:docs  # First time, and after a spec change: generate the API reference data
npm run docs:dev      # Start dev server at http://localhost:5173/vulcan/
npm run docs:build    # Build static site to docs/.vitepress/dist/
npm run docs:preview  # Preview the production build locally
```

These build a standalone site. The copy the application serves at `/docs` has another base path and
is built with `bundle exec rails docs:build`. Both write to `docs/.vitepress/dist/`, so run the Rails
command again before you open `/docs` in the application or run the full RSpec suite.

## Directory Structure

Publishing is structural: `srcDir` points VitePress at the curated site root
`docs/site/`, so everything under it is published and nothing outside it can
be. There is no exclude list.

```
docs/
├── .vitepress/
│   ├── config.mjs       # Sidebar, nav, VitePress settings (srcDir: 'site')
│   └── theme/           # Custom theme (Mermaid, styles)
├── package.json         # Docs-specific dependencies (Vue 3)
├── package-lock.json    # Dependency lock file
├── site/                # THE PUBLISHED SITE ROOT — every page lives here
│   ├── index.md         # Homepage
│   ├── about.md         # About page
│   ├── api/             # API documentation
│   ├── data/            # Generated data (openapi.json — gitignored)
│   ├── deployment/      # Deployment + upgrade guides
│   ├── development/     # Developer documentation (this file)
│   ├── disa-process/    # DISA STIG vendor process
│   ├── getting-started/ # Setup, config, env vars, troubleshooting
│   ├── public/          # Static assets (logos, favicons, attachments)
│   ├── release-notes/   # Per-version release notes
│   ├── security/        # Security controls + compliance
│   └── user-guide/      # End-user documentation
├── plans/               # Internal working docs — never published
├── decisions/           # Architecture decision records — never published
├── research/            # Research notes — never published
└── superpowers/         # Development artifacts — never published
```

## Adding Documentation

### Creating New Pages

1. Create a `.md` file in the appropriate directory **under `docs/site/`** — a
   page outside the site root is never built
2. Add frontmatter if needed:
   ```yaml
   ---
   title: Page Title
   description: Page description
   ---
   ```
3. Write content using Markdown

### Updating Navigation

Edit `.vitepress/config.mjs` to add pages to the sidebar (links are relative
to the site root, so `docs/site/development/setup.md` is `/development/setup`):

```javascript
{
  text: "Development",
  items: [
    { text: "Setup", link: "/development/setup" },
    { text: "Your New Page", link: "/development/your-page" },
  ],
},
```

Both the top-level nav and the path-specific sidebar sections need to be updated — the config has two sidebar definitions (one for the main nav, one for path-specific).

## Markdown Features

Standard Markdown plus VitePress extensions:

### Custom Containers

```markdown
::: tip
Helpful information
:::

::: warning
Important caveat
:::

::: danger
Critical warning
:::
```

### Mermaid Diagrams

````markdown
```mermaid
graph TD
    A[Start] --> B{Decision}
    B -->|Yes| C[Do this]
    B -->|No| D[Do that]
```
````

## Build Configuration

### Unpublished Content

Curation has exactly one mechanism: `srcDir: 'site'` in `.vitepress/config.mjs`.
Internal working documents (`docs/plans/`, `docs/decisions/`, `docs/research/`,
`docs/superpowers/`) live outside the site root, so VitePress never processes
them — there is no exclude list to maintain, and a new internal directory is
unpublished by default. The guard spec
`spec/config/docs_site_curation_spec.rb` proves every built page originates
under the site root.

### Build Verification

Always build before committing doc changes:

```bash
npm run docs:build
```

If the build fails, check for:
- Raw HTML in markdown that Vue interprets as template syntax
- Unclosed tags or duplicate attributes

If a new page does not appear in the build, check that it lives under
`docs/site/` — pages outside the site root are silently never built.

## Deployment

### Automatic (GitHub Actions)

Documentation deploys when changes are pushed to `master` or `main` in the `docs/` directory. The `.github/workflows/docs.yml` workflow builds and deploys to GitHub Pages.

### Manual

GitHub Actions → "Deploy VitePress Documentation" → "Run workflow" builds the site and tests it in a browser. It does
not publish it: only a push does. To publish the same content again, open the last run that a push started and choose
"Re-run all jobs".

## Content Guidelines

1. **Source verification** — read the source code before documenting it
2. **Code examples** — include practical, runnable examples from real Vulcan usage
3. **Cross-references** — link to related pages (use relative links: `[setup](setup)`)
4. **No fabrication** — don't document features that don't exist
5. **Keep current** — when code changes, update the docs in the same commit

### Commit Messages

```bash
git commit -m "docs: add upgrade system developer guide"
git commit -m "docs: update env vars for port standardization"
```

## Troubleshooting

### Port Already in Use

VitePress auto-increments:
```
➜  Local: http://localhost:5174/vulcan/
```

### Module Not Found

```bash
npm run docs:build    # Installs the docs dependencies again before building
```

If the missing module is `openapi.json`, generate it with `npm run openapi:docs`.

### Internal Docs and the Build

Internal working docs contain raw markdown that Vue's template compiler would
reject, but the build never sees them: they live outside `docs/site/`, and
VitePress only processes the site root. New internal docs go anywhere outside
`docs/site/`; new published pages go under it. Nothing to configure either way.

## Resources

- [VitePress Guide](https://vitepress.dev/guide/getting-started)
- [Markdown Reference](https://www.markdownguide.org/)
- [Mermaid Diagrams](https://mermaid.js.org/)
