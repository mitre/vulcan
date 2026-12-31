# frozen_string_literal: true

# Sync the VERSION file to package.json and package-lock.json.
# Run after bumping the VERSION file.
namespace :version do
  desc 'Sync VERSION file to package.json and package-lock.json'
  task sync: :environment do
    require_relative '../vulcan/version'
    version = Vulcan::VERSION

    # npm writes the manifest first and silently ignores lockfile errors.
    lock_path = Rails.root.join('package-lock.json')
    begin
      originals = [Rails.root.join('package.json'), lock_path].index_with(&:binread)
      JSON.parse(originals.fetch(lock_path))
    rescue SystemCallError, JSON::ParserError => e
      raise "Cannot sync package.json and package-lock.json: #{e.message}"
    end

    begin
      command = ['npm', 'version', version, '--no-git-tag-version', '--allow-same-version']
      raise "npm version failed: #{command.join(' ')}" unless system(*command, chdir: Rails.root.to_s)

      lockfile = JSON.parse(lock_path.read)
      locked = [lockfile['version'], lockfile.dig('packages', '', 'version')]
      raise "package-lock.json is at #{locked.inspect}, not at #{version}" unless locked.all?(version)
    rescue StandardError
      # An unchanged file may be read-only.
      originals.each { |path, content| path.binwrite(content) unless path.file? && path.binread == content }
      raise
    end

    puts "package.json and package-lock.json are at #{version}"
  end
end
