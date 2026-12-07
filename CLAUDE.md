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
bin/qa                                               # regenerate ./qa from scratch, then `cd qa && git diff`
```

`bin/qa` commits the plain `rails new` output first, so `git diff` in `qa/` shows only what Suspenders changed.

## Layout

- `exe/suspenders` — arg parsing; calls `Suspenders::CLI.run`.
- `lib/suspenders/cli.rb` — shells out to `rails new` with `BASE_OPTIONS` and the template.
- `lib/suspenders/gemfile_consolidator.rb` — merges duplicate `group ... do` blocks in the generated Gemfile. Only gem code with unit specs.
- `lib/templates/web.rb` — the template. `install_gems` runs during `rails new`; everything else is one `configure_*` / `setup_*` method called in order from the `after_bundle` block.
- `lib/templates/**` — files copied into the generated app. `source_paths` points at this dir, so `copy_file "spec/support/driver.rb"` resolves to `lib/templates/spec/support/driver.rb`.

## Testing the template

No unit specs cover `web.rb`. CI's `test-template` job is the real test:

- `suspenders new test_app` against Postgres + Redis
- runs the generated app's spec suite, including a system spec (Chrome)
- checks `.claude/CLAUDE.md` and `.claude/rules/` were downloaded (`add_ai_harness` fetches them from thoughtbot/guides at generation time)
- boots `bin/dev` and curls `localhost:3000`

Locally, verify template changes with `bin/qa` or `rake install && suspenders new`.

## When changing what the generated app gets

Update all of these together:

- `FEATURES.md`
- the README text in `update_readme` inside `web.rb`
- `NEWS.md` under `Unreleased` (`Added:` / `Updated:` / `Removed:` / `Fixed:` prefixes)

## Versions

- Gem version is a date: `20261207.0` in `lib/suspenders/version.rb`.
- Ruby floor is set in three places that must agree: `version.rb` (`MINIMUM_RUBY_VERSION`, used by the gemspec), `.standard.yml`, and the CI matrix in `.github/workflows/main.yml`.
- Releases: see `RELEASING.md`.
