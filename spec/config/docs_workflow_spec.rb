# frozen_string_literal: true

require 'rails_helper'
require 'open3'

##
# The documentation site is built in two workflows: docs.yml publishes it, and
# ci.yml builds the copy that the application serves. Each of them has to start,
# and to build again, whenever something changes that the site is made of.
RSpec.describe 'Documentation site in continuous integration' do
  def workflow(name)
    YAML.safe_load_file(Rails.root.join('.github/workflows', name), aliases: true)
  end

  # As on GitHub, the last pattern that matches a file decides, and one that
  # starts with "!" leaves the file out.
  def starts?(paths, file)
    last = paths.reverse.find { |path| File.fnmatch?(path.delete_prefix('!'), file, File::FNM_DOTMATCH) }
    !last.nil? && !last.start_with?('!')
  end

  def tracked(*)
    output, status = Open3.capture2('git', 'ls-files', *, chdir: Rails.root.to_s)
    expect(status).to be_success
    output.lines(chomp: true)
  end

  # A file that is missing from the key leaves the tests with an old site.
  it 'is built again when any of its sources changes' do
    steps = workflow('ci.yml')['jobs'].values.flat_map { |job| job['steps'].to_a }
    key = steps.filter_map { |step| step.dig('with', 'key') }.find { |name| name.start_with?('docs-build-') }
    # GitHub's `folder/**` takes every file below; Ruby's needs `folder/**/*`.
    patterns = key.scan(/'([^']+)'/).flatten.map { |pattern| pattern.sub(%r{/\*\*\z}, '/**/*') }
    sources = tracked('docs/site', 'docs/.vitepress', 'docs/package.json', 'docs/package-lock.json', 'docs/.npmrc',
                      'doc/openapi', 'doc/openapi.yaml', 'redocly.yaml', 'package.json', 'package-lock.json',
                      '.npmrc', 'mise.lock', 'lib/docs_site.rb', 'lib/tasks/docs_site.rake')
    missed = sources.reject do |file|
      patterns.any? { |pattern| File.fnmatch?(pattern, file, File::FNM_PATHNAME | File::FNM_DOTMATCH) }
    end
    expect(missed).to be_empty
  end

  # The site shows some documents of the repository's root through links, so a
  # change to one of those has to publish it again.
  it 'is published when a document outside docs/ that it shows changes' do
    shown = tracked('-s', 'docs/site').select { |line| line.start_with?('120000') }.map do |line|
      Rails.root.join(line.split("\t").last).realpath.relative_path_from(Rails.root).to_s
    end
    expect(shown).to include('ENVIRONMENT_VARIABLES.md')
    %w[push pull_request].each do |event|
      paths = workflow('docs.yml').fetch(true).dig(event, 'paths')
      expect(shown.reject { |file| starts?(paths, file) }).to be_empty, event
    end
  end

  # A script of the root package writes the API reference from the specification.
  it 'is published when what generates its API reference changes' do
    generators = %w[package.json package-lock.json redocly.yaml doc/openapi.yaml doc/openapi/openapi.yaml]
    %w[push pull_request].each do |event|
      paths = workflow('docs.yml').fetch(true).dig(event, 'paths')
      expect(generators.reject { |file| starts?(paths, file) }).to be_empty, event
    end
  end

  # The settings specs read the site's packages and every workflow, and only this
  # workflow builds the copy that the application serves.
  it 'has its packages, its configuration and the workflows checked by the main workflow' do
    started = %w[docs/package.json docs/package-lock.json docs/.npmrc app/models/user.rb Dockerfile] +
              tracked('.github/workflows', 'docs/.vitepress')
    not_started = %w[docs/site/index.md README.md]
    %w[push pull_request].each do |event|
      paths = workflow('ci.yml').fetch(true).dig(event, 'paths').to_a
      expect(started.reject { |file| starts?(paths, file) }).to be_empty, event
      expect(not_started.select { |file| starts?(paths, file) }).to be_empty, event
    end
  end
end
