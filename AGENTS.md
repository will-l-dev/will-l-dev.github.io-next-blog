# AGENTS.md — will-l-dev.github.io-next-blog

Personal Hugo blog covering Google Cloud Next 2026. Agents help write, edit, and review posts and configuration. A human reads and approves all content before it goes live — nothing gets merged without human sign-off.

## Repository layout

```
content/               Hugo content (Markdown)
  post/                Conference session write-ups
  food-events/         Food and social event posts
  travel/              Travel notes
  agenda/              Session agenda entries
  page/                Static pages (about, archives, search)
layouts/               Hugo template overrides
  _default/
  _partials/
static/                Static assets (images, fonts)
config/_default/       Site config (hugo.toml / config.yaml)
archetypes/            Content templates
.github/workflows/     CI — GitHub Pages deploy on push to master
scripts/
  issues.sh            GitHub Issues interface (use this, not gh issue)
.opencode/agents/      Agent definitions
```

## Stack

- Hugo (extended) with Stack theme v4 via Hugo Modules
- GitHub Pages — push to `master` deploys automatically via GitHub Actions
- No build step beyond `hugo` itself

## Tooling

- **Hugo:** `hugo --minify` for a build check. `hugo server -D` locally.
- **Markdown lint:** `markdownlint content/**/*.md` if available.
- **Search:** `rg` for content, `fd` for paths.
- **GitHub:** `gh` CLI. Use `./scripts/issues.sh` for issue operations.

## Issue cache

**All issue reads/writes go through `./scripts/issues.sh`.**

```bash
./scripts/issues.sh pull
./scripts/issues.sh list --label agent:coder --label status:planned
./scripts/issues.sh view <n>
./scripts/issues.sh relabel <n> --add status:in-progress --remove status:planned
./scripts/issues.sh comment <n> -b "..."
```

## Labels

| Label | Meaning |
|---|---|
| `agent:coder` | Content/template writing — coder agent |
| `agent:infra` | CI/deploy config — infra agent |
| `status:planned` | Ready to pick up |
| `status:in-progress` | Agent actively working |
| `status:review` | PR opened, human review pending |
| `status:blocked-replan` | Needs boss or human attention |

## PR descriptions

```
## What
## Why
## Proof
(hugo build output or screenshot of rendered post)
## Caveats
```

## Human in the loop

**All PRs require human approval before merge.** The reviewer agent checks accuracy and quality but the final call on what goes on the blog is always human.

## Content conventions

- Front matter: `title`, `date`, `description`, `tags`, `categories`, `image` (optional hero).
- Posts in `content/post/` use the `post` archetype.
- Images go in `static/` or alongside the content file in a page bundle.
- Don't hardcode absolute URLs — use Hugo's `relURL`/`absURL` functions in templates.
