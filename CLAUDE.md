# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A gem that wraps `rails new` with an application template. `suspenders new my_app` runs:

```
rails new my_app -d=postgresql --skip-test --skip-solid -m=lib/templates/web.rb
```

Almost all behavior lives in that template, not in the gem's Ruby code.

`GOALS.md` describes a move to a library of `rails g suspenders:*` generators. That is not the current design. Changes go in the template.

## Commands

```bash
bin/setup                                            # install deps
bundle exec rake                                     # specs + standardrb (what CI runs per Ruby)
bundle exec rspec spec/suspenders/gemfile_consolidator_spec.rb:12   # single spec
bundle exec rake standard:fix                        # autofix lint
bundle exec rake install && suspenders new my_app    # try the template for real
bin/qa                                               # regenerate ./qa from scratch
```

The template makes 2 commits in the generated app (skipped when `CI` is set): one after `rails new`, one at the end. `cd qa && git show HEAD` shows what Suspenders added. Gemfile changes land in the first commit, since `install_gems` runs during `rails new`.

## Layout

- `exe/suspenders` — arg parsing; calls `Suspenders::CLI.run`.
- `lib/suspenders/cli.rb` — shells out to `rails new` with `BASE_OPTIONS` and the template. Specs in `spec/suspenders_spec.rb`.
- `lib/suspenders/gemfile_consolidator.rb` — merges duplicate `group ... do` blocks in the generated Gemfile.
- `lib/templates/web.rb` — the template. `install_gems` runs during `rails new`; everything else is a method called in order from the `after_bundle` block.
- `lib/templates/**` — files copied into the generated app. `source_paths` points at this dir, so `copy_file "spec/support/driver.rb"` resolves to `lib/templates/spec/support/driver.rb`.

## Testing the template

No unit specs cover `web.rb`. CI's `test-template` job is the real test:

- `suspenders new test_app` against Postgres + Redis
- runs the generated app's spec suite, including a system spec (Chrome)
- checks `.claude/CLAUDE.md` and `.claude/rules/` were downloaded (`add_ai_harness` fetches them from thoughtbot/guides at generation time)
- boots `bin/dev` and curls `localhost:3000`

`add_ai_harness` hits the GitHub API unauthenticated, so a red `test-template` can be rate limiting or an upstream change, not the template.

Locally, verify template changes with `bin/qa` or `rake install && suspenders new`.

## When changing what the generated app gets

Update all of these together:

- `FEATURES.md`
- the README text in `update_readme` inside `web.rb`
- `NEWS.md` under `Unreleased` (`Added:` / `Updated:` / `Removed:` / `Fixed:` prefixes)

## Versions

- Gem version is a date, `YYYYMMDD.N`, in `lib/suspenders/version.rb`.
- Ruby floor lives in `version.rb` (`MINIMUM_RUBY_VERSION`, used by the gemspec) and `.standard.yml`. Keep `.ruby-version`, the CI matrix, and the `test-template` job's pinned Ruby in `.github/workflows/main.yml` in step with it.
- Releases: see `RELEASING.md`.
