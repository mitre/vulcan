# frozen_string_literal: true

require 'bundler/setup'

module Upgrade
  # Where the database server is, for the scripts that need it before Rails
  # boots: bin/setup and bin/db-rename-legacy. The order is Rails' own, so they
  # reach the server that config/database.yml connects to: the shell, then the
  # .env files as dotenv-rails reads them, then the defaults of database.yml.
  module DatabaseAddress
    ROOT = File.expand_path('../..', __dir__)

    class << self
      def read(root: ROOT)
        settings = from_files(root).merge(ENV.to_h)
        {
          host: settings.fetch('DATABASE_HOST', '127.0.0.1'),
          port: Integer(settings.fetch('DATABASE_PORT', '5432')),
          user: settings.fetch('POSTGRES_USER', 'postgres'),
          password: settings.fetch('POSTGRES_PASSWORD', 'postgres')
        }
      end

      private

      # dotenv-rails is in the bundle, and reads the files, in development and
      # test only.
      def from_files(root)
        environment = ENV.fetch('RAILS_ENV') { ENV.fetch('RACK_ENV', 'development') }
        return {} unless %w[development test].include?(environment)

        require 'dotenv'
        # A later file replaces what an earlier one set, so the most specific is last.
        names = ['.env', ".env.#{environment}", '.env.local', ".env.#{environment}.local"]
        names.delete('.env.local') if environment == 'test'
        Dotenv.parse(*names.map { |name| File.join(root, name) })
      end
    end
  end
end
