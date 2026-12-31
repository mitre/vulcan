# frozen_string_literal: true

require './spec/simplecov_env'
SimpleCovEnv.start!
require 'spec_helper'
ENV['RAILS_ENV'] ||= 'test'
# Suppress net-protocol warnings before loading Rails environment
# This is due to openid_connect -> net-smtp -> net-protocol dependency
# conflicting with Ruby 2.7's built-in libraries
original_verbose = $VERBOSE
$VERBOSE = nil
require File.expand_path('../config/environment', __dir__)
$VERBOSE = original_verbose
# Prevent database truncation if the environment is production
abort('The Rails environment is running in production mode!') if Rails.env.production?
require 'rspec/rails'
require 'test_prof/recipes/rspec/let_it_be'
require 'test_prof/recipes/rspec/before_all'

# Global refind: true — every let_it_be record gets a fresh AR instance
# (Model.unscoped.find(id)) per example. Without this, the in-memory Ruby
# object is shared across examples and retains mutated attributes + cached
# associations even though the DB row is rolled back by the SAVEPOINT.
# See: https://test-prof.evilmartians.io/recipes/let_it_be#refind
TestProf::LetItBe.configure do |config|
  config.default_modifiers[:refind] = true
end

# test-prof profiling — all zero-overhead when ENV vars are not set.
# Usage:
#   TAG_PROF=type bundle exec rspec                    # profile by test type
#   TAG_PROF=type TAG_PROF_EVENT=factory.create ...    # + factory event tracking
#   EVENT_PROF=sql.active_record bundle exec rspec     # SQL query profiling
#   EVENT_PROF=factory.create bundle exec rspec        # factory usage profiling
#   FPROF=1 bundle exec rspec                          # factory cascade detection
#   FPROF=flamegraph bundle exec rspec                 # factory cascade flamegraph
#   TEST_PROF_SAMPLE=10 bundle exec rspec              # sample 10 slowest groups

# Add additional requires below this line. Rails is not loaded until this point!

# Check that JavaScript assets are built before running tests
# This prevents confusing failures where views can't find JS files
assets_dir = Rails.root.join('app/assets/builds')
unless assets_dir.exist? && assets_dir.glob('*.js').any?
  abort <<~ERROR
    \e[31m━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    ERROR: JavaScript assets not built!

    Tests require compiled JavaScript assets. Please run:

        npm ci --strict-allow-scripts && npm run build

    Or run the full setup:

        bin/setup --skip-server

    ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\e[0m
  ERROR
end

# Rails 8 lazy loading fix - ensure Devise routes are loaded for tests
Rails.application.reload_routes!

# Additional fix for Rails 8 + Devise compatibility
ActiveSupport.on_load(:action_controller) do
  Rails.application.reload_routes_unless_loaded
end

# Configure WebMock for all tests - allow localhost for Capybara, block external requests
require 'webmock/rspec'
WebMock.disable_net_connect!(allow_localhost: true)

# Requires supporting ruby files with custom matchers and macros, etc, in
# spec/support/ and its subdirectories. Files matching `spec/**/*_spec.rb` are
# run as spec files by default. This means that files in spec/support that end
# in _spec.rb will both be required and run as specs, causing the specs to be
# run twice. It is recommended that you do not name files matching this glob to
# end with _spec.rb. You can configure this pattern with the --pattern
# option on the command line or in ~/.rspec, .rspec or `.rspec-local`.
#
# The following line is provided for convenience purposes. It has the downside
# of increasing the boot-up time by auto-requiring all files in the support
# directory. Alternatively, in the individual `*_spec.rb` files, manually
# require only the support files necessary.
#
Rails.root.glob('spec/support/**/*.rb').each { |f| require f }

# Checks for pending migrations and applies them before tests are run.
# If you are not using ActiveRecord, you can remove these lines.
begin
  ActiveRecord::Migration.maintain_test_schema!
rescue ActiveRecord::PendingMigrationError => e
  warn e.to_s.strip
  exit 1
end
RSpec.configure do |config|
  # Remove this line if you're not using ActiveRecord or ActiveRecord fixtures
  config.fixture_paths = [Rails.root.join('spec/fixtures').to_s]

  # Use Rails transactional fixtures (wraps each example in a SAVEPOINT).
  # Required for test-prof's let_it_be/before_all to work correctly.
  # DatabaseCleaner is only used for JS/system specs that need a separate DB connection.
  config.use_transactional_fixtures = true

  # You can uncomment this line to turn off ActiveRecord support entirely.
  # config.use_active_record = false

  # Clean DB once at suite start. Use :deletion (not :truncation) to avoid
  # PostgreSQL AccessExclusiveLock deadlocks in parallel_rspec.
  # See: https://github.com/grosser/parallel_tests/issues/301
  config.before(:suite) do
    DatabaseCleaner.clean_with(:deletion)

    # Disable auditing globally to eliminate PostgreSQL deadlocks in parallel
    # tests. The audited gem's after_create callback inserts into the audits
    # table on every factory create(), and FK triggers on base_rules cause
    # lock ordering conflicts between parallel workers.
    # Specs that test audit behavior re-enable via include_context 'with auditing'.
    # See: audited gem issue #410, parallel_tests issue #301
    Audited.auditing_enabled = false
  end

  config.before do
    ActionMailer::Base.deliveries.clear
    # Reset rack-attack cache to prevent 429s from bleeding between tests
    Rack::Attack.reset! if defined?(Rack::Attack)
  end

  # System specs and JS-tagged specs use a separate browser thread that can't
  # see the test transaction. Switch to deletion strategy for these.
  %i[js truncation].each do |tag|
    config.before(:each, tag) do
      self.use_transactional_tests = false
      DatabaseCleaner.strategy = :deletion
      DatabaseCleaner.start
    end

    config.after(:each, tag) do
      DatabaseCleaner.clean
      self.use_transactional_tests = true
    end
  end

  # System specs (type: :system) also need DatabaseCleaner — browser process
  # runs in a separate thread and can't see the test transaction.
  config.before(:each, type: :system) do
    self.use_transactional_tests = false
    DatabaseCleaner.strategy = :deletion
    DatabaseCleaner.start
  end

  config.after(:each, type: :system) do
    DatabaseCleaner.clean
    self.use_transactional_tests = true
  end

  # RSpec Rails can automatically mix in different behaviours to your tests
  # based on their file location, for example enabling you to call `get` and
  # `post` in specs under `spec/controllers`.
  #
  # You can disable this behaviour by removing the line below, and instead
  # explicitly tag your specs with their type, e.g.:
  #
  #     RSpec.describe UsersController, type: :controller do
  #       # ...
  #     end
  #
  # The different available types are documented in the features, such as in
  # https://relishapp.com/rspec/rspec-rails/docs
  config.infer_spec_type_from_file_location!

  # Filter lines from Rails gems in backtraces.
  config.filter_rails_from_backtrace!
  # arbitrary gems may also be filtered via:
  # config.filter_gems_from_backtrace("gem name")

  # Exclude seed_pipeline specs from normal and parallel_rspec runs.
  # The seed pipeline spec uses DatabaseCleaner.strategy = :truncation in
  # before(:all), which corrupts parallel test databases. Run it standalone:
  #   bundle exec rspec spec/seeds/seed_pipeline_spec.rb --tag seed_pipeline
  config.filter_run_excluding seed_pipeline: true
  config.include FactoryBot::Syntax::Methods

  config.include Devise::Test::ControllerHelpers, type: :controller
  config.include Devise::Test::IntegrationHelpers, type: :request
  config.include Devise::Test::IntegrationHelpers, type: :system

  # Configure system specs to use our Chrome driver setup
  config.before(:each, type: :system) do
    driven_by :chrome
  end

  config.include StubConfiguration
end

Shoulda::Matchers.configure do |config|
  config.integrate do |with|
    with.test_framework :rspec
    with.library :rails
  end
end
