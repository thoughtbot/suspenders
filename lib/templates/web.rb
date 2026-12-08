require "suspenders/version"
require "suspenders/gemfile_consolidator"
require "net/http"
require "json"

# Methods like `copy_file` will accept relative paths to the template's location.
def source_paths
  Array(super) + [__dir__]
end

def install_gems
  uncomment_lines "Gemfile", /gem\s"redis"/

  gem "inline_svg"
  gem "sidekiq"
  gem "strong_migrations"

  gem_group :test do
    # TODO: How can we ensure we're notified of new releases?
    gem "action_dispatch-testing-integration-capybara",
      github: "thoughtbot/action_dispatch-testing-integration-capybara", tag: "v0.2.0",
      require: "action_dispatch/testing/integration/capybara/rspec"
    # TODO: Switch back to the released gem once a release includes this fix.
    # https://github.com/teamcapybara/capybara/issues/2865
    gem "capybara",
      github: "teamcapybara/capybara", ref: "2171fc39b83c8711bd7d9db84785e729f4c5f466"
    gem "capybara_accessibility_audit"
    # TODO: How can we ensure we're notified of new releases?
    gem "capybara_accessible_selectors",
      git: "https://github.com/citizensadvice/capybara_accessible_selectors", tag: "v0.16.0"
    gem "selenium-webdriver"
    gem "shoulda-matchers", "~> 7.0"
    gem "webmock"
  end

  gem_group :development do
    gem "hotwire-spark"
    gem "letter_opener"
  end

  gem_group :development, :test do
    gem "factory_bot_rails"
    gem "pg_query"
    gem "prosopite"
    gem "rspec-rails", "~> 8.0.0"
    gem "rubocop-capybara", require: false
    gem "rubocop-factory_bot", require: false
    gem "rubocop-i18n", require: false
    gem "rubocop-performance", require: false
    gem "rubocop-rails", require: false
    gem "rubocop-rspec", require: false
    gem "rubocop-rspec_rails", require: false
    gem "rubocop-thoughtbot", require: false
  end
end

install_gems

after_bundle do
  consolidate_gemfile_groups
  commit_initial_application_state

  # Initializers & Configuration
  configure_database
  configure_test_suite
  configure_rubocop
  configure_ci
  configure_sidekiq
  configure_action_cable
  configure_strong_migrations
  configure_prosopite
  configure_mailer_interceptor
  configure_inline_svg
  configure_development_seeder

  # Environments
  setup_test_environment
  setup_development_environment
  setup_production_environment
  setup_application

  # Deployment and server
  update_bin_dev
  add_procfiles

  # Views
  update_layout

  # Finalization
  run_migrations
  update_readme
  add_ai_harness
  lint_codebase
  commit_final_application_state

  print_message
end

def commit_initial_application_state
  git add: ".", commit: %(-m 'Initial commit from rails new') unless ENV["CI"]
end

def consolidate_gemfile_groups
  File.write("Gemfile", Suspenders::GemfileConsolidator.call(File.read("Gemfile")))
  gsub_file "Gemfile",
    /(gem "action_dispatch-testing-integration-capybara",) (github: .+,) (require: .+)$/,
    "\\1\n      \\2\n      \\3"
end

def configure_database
  gsub_file "config/database.yml", /^production:.*?password:.*?\n/m, <<~YAML
    production:
      <<: *default
      url: <%= ENV["DATABASE_URL"] %>
  YAML
end

def configure_test_suite
  rails_command "generate rspec:install"

  # Update default configuration
  uncomment_lines "spec/rails_helper.rb", /config\.infer_spec_type_from_file_location!/
  uncomment_lines "spec/rails_helper.rb", /Rails\.root\.glob/
  gsub_file "spec/spec_helper.rb", /^=begin\n/, ""
  gsub_file "spec/spec_helper.rb", /^=end\n/, ""

  # Configure Webmock
  inject_into_file "spec/spec_helper.rb", "require \"webmock/rspec\"\n", before: /^RSpec\.configure/
  append_to_file "spec/spec_helper.rb", <<~RUBY

    WebMock.disable_net_connect!(
      allow_localhost: true,
      allow: [
        /(chromedriver|storage).googleapis.com/,
        "googlechromelabs.github.io"
      ]
    )
  RUBY

  # Custom configuration
  copy_file "spec/support/action_mailer.rb"
  copy_file "spec/support/driver.rb"
  copy_file "spec/support/i18n.rb"
  copy_file "spec/support/factory_bot.rb"
  copy_file "spec/support/shoulda_matchers.rb"

  # Custom specs
  copy_file "spec/factories_spec.rb"
  empty_directory "spec/system"
  create_file "spec/system/.gitkeep"

  # Ignore spec/examples.txt
  append_to_file ".gitignore", "/spec/examples.txt"
end

def configure_rubocop
  copy_file ".rubocop.yml"
  create_file "bin/rubocop", <<~RUBY
    #!/usr/bin/env ruby
    require "rubygems"
    require "bundler/setup"

    ARGV.unshift("--config", File.expand_path("../.rubocop.yml", __dir__))

    load Gem.bin_path("rubocop", "rubocop")
  RUBY
  # rubocop:disable Style/NumericLiteralPrefix
  chmod "bin/rubocop", 0755
  # rubocop:enable Style/NumericLiteralPrefix
  environment "config.generators.apply_rubocop_autocorrect_after_generate!", env: "development"
end

def configure_ci
  inject_into_file "config/ci.rb", %(  step "Style: Ruby", "bin/rubocop"\n), after: /step "Setup".*\n/

  append_to_file ".github/workflows/ci.yml", "\n" + <<~YAML.gsub(/^/, "  ")
    lint:
      runs-on: ubuntu-latest
      env:
        RUBOCOP_CACHE_ROOT: tmp/rubocop
      steps:
        - name: Checkout code
          uses: actions/checkout@v5

        - name: Set up Ruby
          uses: ruby/setup-ruby@v1
          with:
            bundler-cache: true

        - name: Prepare RuboCop cache
          uses: actions/cache@v4
          env:
            DEPENDENCIES_HASH: ${{ hashFiles('.ruby-version', '**/.rubocop.yml', '**/.rubocop_todo.yml', 'Gemfile.lock') }}
          with:
            path: ${{ env.RUBOCOP_CACHE_ROOT }}
            key: rubocop-${{ runner.os }}-${{ env.DEPENDENCIES_HASH }}-${{ github.ref_name == github.event.repository.default_branch && github.run_id || 'default' }}
            restore-keys: |
              rubocop-${{ runner.os }}-${{ env.DEPENDENCIES_HASH }}-

        - name: Lint code for consistent style
          run: bin/rubocop -f github
  YAML

  # https://thoughtbot.com/blog/rspec-rails-github-actions-configuration
  append_to_file ".github/workflows/ci.yml", "\n" + <<~YAML.gsub(/^/, "  ")
    test:
      runs-on: ubuntu-latest

      services:
        postgres:
          image: postgres
          env:
            POSTGRES_USER: postgres
            POSTGRES_PASSWORD: postgres
          ports:
            - 5432:5432
          options: --health-cmd="pg_isready" --health-interval=10s --health-timeout=5s --health-retries=3

        # redis:
        #   image: valkey/valkey:8
        #   ports:
        #     - 6379:6379
        #   options: --health-cmd "redis-cli ping" --health-interval 10s --health-timeout 5s --health-retries 5

      steps:
        - name: Install packages
          run: sudo apt-get update && sudo apt-get install --no-install-recommends -y libpq-dev libvips

        - name: Checkout code
          uses: actions/checkout@v5

        - name: Set up Ruby
          uses: ruby/setup-ruby@v1
          with:
            bundler-cache: true

        - name: Run Tests
          env:
            RAILS_ENV: test
            DATABASE_URL: postgres://postgres:postgres@localhost:5432
            RAILS_MASTER_KEY: ${{ secrets.RAILS_MASTER_KEY }}
            # REDIS_URL: redis://localhost:6379/0
          run: bin/rails db:setup spec

        - name: Keep screenshots from failed system tests
          uses: actions/upload-artifact@v4
          if: failure()
          with:
            name: screenshots
            path: ${{ github.workspace }}/tmp/capybara
            if-no-files-found: ignore
  YAML
end

def configure_sidekiq
  # TODO: Use #initializer instead
  copy_file "config/initializers/sidekiq.rb"

  prepend_to_file "config/routes.rb", "require \"sidekiq/web\"\n\n"
  sidekiq_route = <<-RUBY
  if Rails.env.local?
    mount Sidekiq::Web => "/sidekiq"
  end

  RUBY
  insert_into_file "config/routes.rb", sidekiq_route, after: "Rails.application.routes.draw do\n  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html\n"

  # https://github.com/sidekiq/sidekiq/wiki/Active+Job
  environment "config.active_job.queue_adapter = :sidekiq"
  environment "config.active_job.queue_adapter = :inline", env: "test"
end

def configure_action_cable
  gsub_file "config/cable.yml",
    /adapter: async/,
    "adapter: redis\n  url: redis://localhost:6379/1"

  gsub_file "config/cable.yml",
    /channel_prefix: .*$/,
    '\0' + "\n  ssl_params:\n    verify_mode: <%= OpenSSL::SSL::VERIFY_NONE %> # https://devcenter.heroku.com/articles/connecting-heroku-redis#connecting-in-ruby"
end

def configure_strong_migrations
  rails_command "generate strong_migrations:install"
end

def configure_prosopite
  initializer "prosopite.rb", <<~RUBY
    if Rails.env.local?
      require "prosopite/middleware/rack"
      Rails.configuration.middleware.use(Prosopite::Middleware::Rack)
    end
  RUBY

  environment <<~RUBY, env: "development"
    config.after_initialize do
      Prosopite.rails_logger = true
    end
  RUBY

  environment <<~RUBY, env: "test"
    config.after_initialize do
      Prosopite.rails_logger = true
      Prosopite.raise = true
    end
  RUBY
end

def configure_mailer_interceptor
  lib "email_interceptor.rb", <<~RUBY
    class EmailInterceptor
      def self.delivering_email(message)
        message.to = ENV.fetch("INTERCEPTOR_ADDRESSES", "").split(",")
      end
    end
  RUBY

  initializer "email_interceptor.rb", <<~RUBY
    Rails.application.configure do
      if ENV.fetch("INTERCEPTOR_ADDRESSES", "").split(",").any?
        config.action_mailer.interceptors = %w[EmailInterceptor]
      end
    end
  RUBY
end

def configure_inline_svg
  initializer "inline_svg.rb", <<~RUBY
    InlineSvg.configure do |config|
      config.raise_on_file_not_found = true
    end
  RUBY
end

def configure_development_seeder
  copy_file "lib/development/seeder.rb"
  copy_file "lib/tasks/development.rake"
  inject_into_file "bin/setup", after: /system!.*db:reset.*\n/ do
    "\n" + <<~RUBY.gsub(/^/, "  ")
      if ENV.fetch("RAILS_ENV", "development") == "development"
        puts "\\n== Loading development seed data =="
        system! "bin/rails development:db:seed"
      end
    RUBY
  end
end

def setup_test_environment
  gsub_file "config/environments/test.rb", /config\.action_dispatch\.show_exceptions = :rescuable/, "config.action_dispatch.show_exceptions = :none"
  uncomment_lines "config/environments/test.rb", /config\.i18n\.raise_on_missing_translations/
end

def setup_development_environment
  environment "config.active_model.i18n_customize_full_message = true", env: "development"
  uncomment_lines "config/environments/development.rb", /config\.i18n\.raise_on_missing_translations/
  insert_into_file "config/environments/development.rb",
    "  config.action_mailer.delivery_method = :letter_opener\n  config.action_mailer.perform_deliveries = true\n",
    after: /config\.action_mailer\.default_url_options.*\n/
end

def setup_production_environment
  environment "config.sandbox_by_default = true", env: "production"
  environment "config.active_record.action_on_strict_loading_violation = :log", env: "production"
  gsub_file "config/environments/production.rb", /# config\.asset_host =.*$/, 'config.asset_host = ENV["ASSET_HOST"]'
  gsub_file "config/environments/production.rb", /config\.action_mailer\.default_url_options = \{ host: .*? \}/, 'config.action_mailer.default_url_options = { host: ENV.fetch("APPLICATION_HOST") }'
end

def setup_application
  environment "config.require_master_key = true"
end

def update_bin_dev
  # https://github.com/rails/jsbundling-rails/blob/main/lib/install/dev
  # rubocop:disable Style/RedundantStringEscape
  create_file "bin/dev", force: true do
    <<~BASH
      #!/usr/bin/env sh

      if gem list --no-installed --exact --silent foreman; then
        echo "Installing foreman..."
        gem install foreman
      fi

      # Default to port 3000 if not specified
      export PORT="\${PORT:-3000}"

      exec foreman start -f Procfile.dev --env /dev/null "$@"
    BASH
  end
  # rubocop:enable Style/RedundantStringEscape

  # rubocop:disable Style/NumericLiteralPrefix
  chmod "bin/dev", 0755
  # rubocop:enable Style/NumericLiteralPrefix
end

def add_procfiles
  copy_file "Procfile"
  copy_file "Procfile.dev"
end

def update_layout
  # General partials
  copy_file "app/views/application/_form_errors.html.erb"
  copy_file "app/views/application/_flashes.html.erb"

  # Application Layout
  gsub_file "app/views/layouts/application.html.erb", /<html>/, "<html lang=\"<%= I18n.locale %>\">"
  application_html_erb = <<-ERB
    <main>
      <%= render "flashes" %>
      <%= yield %>
    </main>
  ERB
  gsub_file "app/views/layouts/application.html.erb", /^    <%= yield %>\n/, application_html_erb
  insert_into_file "app/views/layouts/application.html.erb", "    <meta name=\"turbo-prefetch\" content=\"false\">\n", after: "</title>\n"
end

def run_migrations
  rails_command "db:create"
  rails_command "db:migrate"
end

def update_readme
  create_file "README.md", force: true do
    <<~MARKDOWN
      # README

      This application was initially generated with [Suspenders][].

      [Suspenders]: https://github.com/thoughtbot/suspenders

      ## Local Development

      Run `bin/dev` to start the web server and Sidekiq worker. Then, navigate to [http://localhost:3000][local]

      [local]: http://localhost:3000

      ### Strong Migrations

      Uses [Strong Migrations][] to catch unsafe migrations in development.

      [Strong Migrations]: https://github.com/ankane/strong_migrations

      ### N+1 Query Detection

      Uses [Prosopite][] to detect N+1 queries in development and test.

      [Prosopite]: https://github.com/charkost/prosopite

      ### Seed Data

      Follows [our guidance][seed-data-guide] for managing seed data.

      Use `db/seeds.rb` for data required in **all** environments, and `development:db:seed` for data specific to development environments.

      Place idempotent seed data in `Development::Seeder`.

      To load development seed data:

      ```bash
      bin/rails development:db:seed
      ```

      To reset your database and reload seed data:

      ```bash
      bin/rails development:db:seed:replant
      ```

      The `replant` command truncates all tables and reloads the seed data, providing
      a clean slate for development.

      [seed-data-guide]: https://github.com/thoughtbot/guides/blob/main/rails/how-to/seed-data.md

      ## Environment Variables

      The following environment variables are available in `production`:

      - `APPLICATION_HOST` - The domain where your application is hosted (required)
      - `ASSET_HOST` - CDN or asset host URL (optional)
      - `RAILS_MASTER_KEY` - Used for decrypting credentials (required)

      ## Rails Console

      In deployed environments, the Rails console starts in sandbox mode by default. This means any changes made in the console will be rolled back when you exit.

      To modify data in deployed environments, you must explicitly disable sandbox mode:

      ```
      bin/rails console --no-sandbox
      ```

      This configuration helps prevent accidental data modifications in production.

      ## Configuration

      ### All Environments

      - Enables [require_master_key][].

      [require_master_key]: https://guides.rubyonrails.org/configuring.html#config-require-master-key

      ### Test

      - Enables [raise_on_missing_translations][].
      - Sets [action_dispatch.show_exceptions][] to `:none`.

      [raise_on_missing_translations]: https://guides.rubyonrails.org/configuring.html#config-i18n-raise-on-missing-translations
      [action_dispatch.show_exceptions]: https://edgeguides.rubyonrails.org/configuring.html#config-action-dispatch-show-exceptions

      ### Development

      - Enables [raise_on_missing_translations][].
      - Enables [i18n_customize_full_message][].
      - Enables [apply_rubocop_autocorrect_after_generate!][].

      [raise_on_missing_translations]: https://guides.rubyonrails.org/configuring.html#config-i18n-raise-on-missing-translations
      [i18n_customize_full_message]: https://guides.rubyonrails.org/configuring.html#config-active-model-i18n-customize-full-message
      [apply_rubocop_autocorrect_after_generate!]: https://guides.rubyonrails.org/configuring.html#configuring-generators

      ### Production

      - Enables [sandbox_by_default][].
      - Sets [action_on_strict_loading_violation][] to `:log`.

      [sandbox_by_default]: https://guides.rubyonrails.org/configuring.html#config-sandbox-by-default
      [action_on_strict_loading_violation]: https://guides.rubyonrails.org/configuring.html#config-active-record-action-on-strict-loading-violation

      ## Linting

      Uses [RuboCop][] with the official [rubocop-rails][], [rubocop-rspec][],
      [rubocop-rspec_rails][], [rubocop-capybara][], [rubocop-factory_bot][],
      [rubocop-performance][], and [rubocop-i18n][] plugins in favor of
      [rubocop-rails-omakase][]. New cops are enabled. rubocop-i18n checks for
      Rails I18n style (`t("key")`), not GetText.

      Also uses [rubocop-thoughtbot][] for thoughtbot's own opinions, like no
      `let` or `before` in specs and only resourceful controller actions.

      Run `bin/rubocop` to lint, or `bin/rubocop -a` to autocorrect.

      [RuboCop]: https://github.com/rubocop/rubocop
      [rubocop-rails]: https://github.com/rubocop/rubocop-rails
      [rubocop-rspec]: https://github.com/rubocop/rubocop-rspec
      [rubocop-rspec_rails]: https://github.com/rubocop/rubocop-rspec_rails
      [rubocop-capybara]: https://github.com/rubocop/rubocop-capybara
      [rubocop-factory_bot]: https://github.com/rubocop/rubocop-factory_bot
      [rubocop-performance]: https://github.com/rubocop/rubocop-performance
      [rubocop-i18n]: https://github.com/rubocop/rubocop-i18n
      [rubocop-thoughtbot]: https://github.com/thoughtbot/rubocop-thoughtbot
      [rubocop-rails-omakase]: https://github.com/rails/rubocop-rails-omakase

      ## Testing

      Uses [RSpec][] and [RSpec Rails][] in favor of the [default test suite][].

      The test suite can be run with `bin/rails spec`.

      Configuration can be found in the following files:

      ```
      spec/rails_helper.rb
      spec/spec_helper.rb
      spec/support/action_mailer.rb
      spec/support/driver.rb
      spec/support/i18n.rb
      spec/support/shoulda_matchers.rb
      ```

      - Uses [action_dispatch-testing-integration-capybara][] to introduce Capybara assertions into Request specs.
      - Uses [shoulda-matchers][] for simple one-liner tests for common Rails functionality.
      - Uses [webmock][] for stubbing and setting expectations on HTTP requests in Ruby.

      [RSpec]: http://rspec.info
      [RSpec Rails]: https://github.com/rspec/rspec-rails
      [default test suite]: https://guides.rubyonrails.org/testing.html
      [action_dispatch-testing-integration-capybara]: https://github.com/thoughtbot/action_dispatch-testing-integration-capybara
      [shoulda-matchers]: https://github.com/thoughtbot/shoulda-matchers
      [webmock]: https://github.com/bblimke/webmock

      ### Factories

      Uses [FactoryBot][] as an alternative to [Fixtures][] to help you define
      dummy and test data for your test suite. The `create`, `build`, and
      `build_stubbed` class methods are directly available to all tests.

      Place FactoryBot definitions in `spec/factories.rb`, at least until it
      grows unwieldy. This helps reduce confusion around circular dependencies and
      makes it easy to jump between definitions.

      [FactoryBot]: https://github.com/thoughtbot/factory_bot
      [Fixtures]: https://guides.rubyonrails.org/testing.html#the-low-down-on-fixtures

      ## Accessibility

      Uses [capybara_accessibility_audit][] and
      [capybara_accessible_selectors][] to encourage and enforce accessibility best
      practices.

      [capybara_accessibility_audit]: https://github.com/thoughtbot/capybara_accessibility_audit
      [capybara_accessible_selectors]: https://github.com/citizensadvice/capybara_accessible_selectors

      ## Mailers

      Uses [Letter Opener][] to preview emails in the browser during development instead of sending them.

      [Intercept][] emails in non-production environments by setting `INTERCEPTOR_ADDRESSES`.

      ```sh
      INTERCEPTOR_ADDRESSES="user_1@example.com,user_2@example.com" bin/rails s
      ```

      Configuration can be found at `config/initializers/email_interceptor.rb`.

      Interceptor can be found at `lib/email_interceptor.rb`.

      [Letter Opener]: https://github.com/ryanb/letter_opener
      [Intercept]: https://guides.rubyonrails.org/action_mailer_basics.html#intercepting-emails

      ## Jobs

      Uses [Sidekiq][] for [background job][] processing.

      Configures the `test` environment to use the [inline][] adapter.

      [Sidekiq]: https://github.com/sidekiq/sidekiq
      [background job]: https://guides.rubyonrails.org/active_job_basics.html
      [inline]: https://api.rubyonrails.org/classes/ActiveJob/QueueAdapters/InlineAdapter.html

      ## Layout and Assets

      ### Inline SVG

      Uses [inline_svg][] for embedding SVG documents into views.

      Configuration can be found at `config/initializers/inline_svg.rb`

      [inline_svg]: https://github.com/jamesmartin/inline_svg

      ### Layout

      - A [partial][] for [flash messages][] is located in `app/views/application/_flashes.html.erb`.
      - A [partial][] for form errors is located in `app/views/application/_form_errors.html.erb`.
      - Sets [lang][] attribute on `<html>` element to `en` via `I18n.local`.
      - Disables Turbo's [Prefetch][] in an effort to reduce unnecessary network requests.

      [partial]: https://guides.rubyonrails.org/layouts_and_rendering.html#using-partials
      [flash messages]: https://guides.rubyonrails.org/action_controller_overview.html#the-flash
      [lang]: https://developer.mozilla.org/en-US/docs/Web/HTML/Global_attributes/lang
      [title]: https://github.com/calebhearth/title
      [Prefetch]: https://turbo.hotwired.dev/handbook/drive#prefetching-links-on-hover

      ## AI Harness

      Downloads [AI rules][] from [thoughtbot/guides][] into `.claude/` at app
      generation time:

      - `.claude/CLAUDE.md` - a project brief that AI assistants load as context.
      - `.claude/rules/` - coding standards for models, controllers, testing,
        security, views, and database conventions.

      Because the files are fetched from GitHub when the app is generated, they
      always reflect the latest version of the guides at that point in time.

      ### Customize `CLAUDE.md`

      The generated `.claude/CLAUDE.md` is a starting point. Update it with
      project-specific details so AI assistants have accurate context for your
      application — including domain language, architectural decisions, and any
      conventions that diverge from the defaults in `.claude/rules/`.

      [AI rules]: https://github.com/thoughtbot/guides/tree/main/rails/ai-rules
      [thoughtbot/guides]: https://github.com/thoughtbot/guides
    MARKDOWN
  end
end

def lint_codebase
  run "bin/rubocop -A"
end

def add_ai_harness
  base_url = "https://raw.githubusercontent.com/thoughtbot/guides/main/rails/ai-rules"
  api_url = "https://api.github.com/repos/thoughtbot/guides/contents/rails/ai-rules/rules"

  empty_directory ".claude"
  empty_directory ".claude/rules"

  get "#{base_url}/CLAUDE.md", ".claude/CLAUDE.md"

  response = Net::HTTP.get(URI(api_url))
  files = JSON.parse(response)
  files.each do |file|
    next unless file["type"] == "file"
    next if file["name"].casecmp?("README.md")

    get "#{base_url}/rules/#{file["name"]}", ".claude/rules/#{file["name"]}"
  end
end

def commit_final_application_state
  git add: ".", commit: %(-m 'Changes introduced by Suspenders version #{Suspenders::VERSION}') unless ENV["CI"]
end

def print_message
  say ""
  say "Congratulations! You just pulled our suspenders."
  say ""
  say ralph
end

def ralph
  <<~ASCII
    ##################################################
    ################+                 ################
    ############                          -###########
    #########       =################*.      :########
    #######-    =####=               =####     #######
    ########+ ###+                       +##+ ########
    ###########.     .###############-      ##########
    ###########=  +####=          :+####*  ###########
    ###############=                   *##############
    ##############     +###########-    ##############
    ###############=*#################+###############
    ##################################################
    #########:                               #########
    #########                                 ########
    #########                                 ########
    #########        ##.           +#=        ########
    #########      #=   #        #*   #.      ########
    #########      #.   #        #=   #:      ########
    #########       :##+           ###        ########
    #########                                 ########
    #########                                 ########
    #########                                 ########
    #########                                 ########
    #########+                               #########
    ##################################################
    ##################################################
  ASCII
end
