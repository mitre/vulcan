# DISA Vendor STIG Process Guide — Updating to a New Version

How to update the guide when DISA releases a new version.

The page `docs/site/disa-process/vendor-stig-process-guide.md` started as a conversion of DISA's Word document and has been edited by hand since: callouts, tables, image links and headings. Do not replace it with a new conversion. Find what DISA changed between the two Word documents, and make those changes on the page.

## Prerequisites

- **pandoc** (3.x+): `brew install pandoc` (macOS) or `apt install pandoc` (Linux)

## Steps

### 1. Convert both Word documents

The current document is in `docs/site/public/attachments/`. Convert it and the new one with the same pandoc, outside the repository:

```bash
mkdir -p /tmp/disa-guide
pandoc docs/site/public/attachments/U_Vendor_STIG_Process_Guide_V4R3.docx \
  -f docx -t gfm-raw_html --wrap=none -o /tmp/disa-guide/old.md
pandoc /path/to/new-guide.docx \
  -f docx -t gfm-raw_html --wrap=none -o /tmp/disa-guide/new.md
```

pandoc stops with an error, and writes no file, if it cannot read a document.

### 2. Compare them

```bash
git diff --no-index --word-diff /tmp/disa-guide/old.md /tmp/disa-guide/new.md
```

Words in `[-…-]` were removed and words in `{+…+}` were added. Ignore the table of contents: its page numbers change in every release. DISA's own list of changes is in the revision history table near the top.

### 3. Update the page

In `docs/site/disa-process/vendor-stig-process-guide.md`:

- Make each change that DISA made, and keep the callouts and formatting that are already there.
- Check that each callout is still true for the new text.
- Update the version in the `description` at the top, the version and date line, and the download link.

If DISA changed a figure, save the new image in `docs/site/public/attachments/` and link to it as `/attachments/<name>`.

### 4. Replace the Word document

Add the new document to `docs/site/public/attachments/` under DISA's file name, and remove the old one. That folder is the single home for downloadable attachments.

### 5. Update the other references

List every place that names the old version:

```bash
git grep -nE "V4R3|Vendor_STIG_Process_Guide"
```

Some matches are other DISA documents with the same version number, such as an SRG. For the ones about this guide:

| What | What to check |
|------|---------------|
| `docs/.vitepress/config.mjs` | The version in the menu labels |
| `docs/site/disa-process/overview.md` | The source citation, the reference table and the download link |
| `docs/site/disa-process/field-requirements.md` | The version, and the field rules if DISA changed Section 4 |
| Code comments, such as in `app/models/rule.rb` | The section numbers, if DISA renumbered them |

If DISA changed a field rule, the export code in `app/services/export/modes/vendor_submission.rb` may need to change too.

### 6. Check the result

```bash
# Preview the documentation site
yarn openapi:docs
cd docs && yarn dev
# Open /disa-process/vendor-stig-process-guide

# Build check: fails on a dead link
cd docs && yarn build
```
