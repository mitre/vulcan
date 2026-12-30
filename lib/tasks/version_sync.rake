# frozen_string_literal: true

# Sync the VERSION file to package.json and package-lock.json.
# Run after bumping the VERSION file (or let release-please handle it).
namespace :version do
  desc 'Sync VERSION file to package.json and package-lock.json'
  task sync: :environment do
    require_relative '../vulcan/version'
    version = Vulcan::VERSION

    # npm writes the version to package.json and to both places in its lockfile.
    command = ['npm', 'version', version, '--no-git-tag-version', '--allow-same-version']
    raise "npm version failed: #{command.join(' ')}" unless system(*command, chdir: Rails.root.to_s)

    puts "package.json and package-lock.json are at #{version}"
  end
end
