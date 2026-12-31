# frozen_string_literal: true

require 'rails_helper'
require 'tomlrb'
require 'open3'

##
# One toolchain, pinned once.
#
# Developers and CI install Ruby and Node with mise, which reads the versions
# from .ruby-version and .nvmrc and records the exact release and its checksums
# in mise.lock. npm is the one Node brings. The container image
# cannot use mise for Ruby: it compiles Ruby from source against the base
# image's OpenSSL (see the Dockerfile), so it pins its own versions and
# checksums as build arguments. Heroku reads only package.json's engines.node.
#
# Every one of those pins must name the same release mise.lock records, or the
# image and Heroku build with a different toolchain than the one tested. The
# lock is read here, never hardcoded, so a version bump needs no edit to this
# spec; it fails until every pin moves with the lock.
RSpec.describe 'Toolchain version consistency' do
  def lock
    @lock ||= Tomlrb.load_file(Rails.root.join('mise.lock').to_s)
  end

  # The single locked entry for a tool. Ruby has one entry per install mode
  # (prebuilt, compiled, Windows), all naming the same version.
  def locked_version(tool)
    versions = lock.fetch('tools').fetch(tool).map { |entry| entry.fetch('version') }.uniq
    expect(versions.size).to eq(1), "mise.lock records #{tool} versions #{versions.inspect}; expected one"
    versions.first
  end

  def locked_platform(tool, platform)
    lock.fetch('tools').fetch(tool).filter_map { |entry| entry["platforms.#{platform}"] }.first ||
      raise(KeyError, "mise.lock has no #{platform} entry for #{tool}")
  end

  def sha256(platform_entry)
    platform_entry.fetch('checksum').delete_prefix('sha256:')
  end

  # Default values of the Dockerfile's top-level build arguments.
  def dockerfile_args
    @dockerfile_args ||= Rails.root.join('Dockerfile').read
                              .scan(/^ARG ([A-Z0-9_]+)=(\S+)$/).to_h
  end

  def dockerfile
    @dockerfile ||= Rails.root.join('Dockerfile').read
  end

  def bake_default(variable)
    Rails.root.join('docker-bake.hcl').read[/variable "#{variable}" \{\s*default = "([^"]+)"/, 1]
  end

  def package_json
    @package_json ||= JSON.parse(Rails.root.join('package.json').read)
  end

  describe 'mise' do
    it 'is the release CI installs, which mise.toml requires' do
      min_version = Tomlrb.load_file(Rails.root.join('mise.toml').to_s).fetch('min_version')
      action = YAML.safe_load_file(Rails.root.join('.github/actions/setup-toolchain/action.yml'))
      mise_step = action.dig('runs', 'steps').find { |step| step['uses'].to_s.start_with?('jdx/mise-action@') }
      expect(mise_step.dig('with', 'version').to_s).to eq(min_version)
    end
  end

  describe 'Ruby' do
    let(:version) { locked_version('ruby') }

    it 'matches .ruby-version' do
      expect(Rails.root.join('.ruby-version').read.strip).to eq(version)
    end

    it 'is the Ruby Heroku installs, from Gemfile.lock' do
      expect(Rails.root.join('Gemfile.lock').read[/^RUBY VERSION\n\s+ruby (\d+\.\d+\.\d+)/, 1]).to eq(version)
    end

    it "is the Gemfile's ruby requirement" do
      expect(Rails.root.join('Gemfile').read[/^ruby ['"]([^'"]+)['"]/, 1]).to eq(version)
    end

    it 'is the version the image compiles' do
      expect(dockerfile_args['RUBY_VERSION']).to eq(version)
      expect(bake_default('VULCAN_RUBY_VERSION')).to eq(version)
    end

    it 'verifies the source tarball against the checksum mise.lock records for it' do
      tarball = "https://cache.ruby-lang.org/pub/ruby/#{version[/\A\d+\.\d+/]}/ruby-#{version}.tar.gz"
      source = lock.fetch('tools').fetch('ruby')
                   .flat_map { |entry| entry.select { |key, _| key.start_with?('platforms.') }.values }
                   .find { |platform| platform['url'] == tarball }
      expect(source).not_to be_nil, "mise.lock records no checksum for #{tarball}"
      expect(dockerfile_args['RUBY_SHA256']).to eq(sha256(source))
    end
  end

  describe 'Node' do
    let(:version) { locked_version('node') }
    let(:major) { version.split('.').first }

    it 'is on the release line .nvmrc names' do
      expect(Rails.root.join('.nvmrc').read.strip).to eq(major)
    end

    it 'gives Heroku the same release line through engines.node' do
      expect(package_json.dig('engines', 'node')).to eq("#{major}.x")
    end

    it 'is the release line that the documentation site requires too' do
      docs = JSON.parse(Rails.root.join('docs/package.json').read)
      expect(docs.dig('engines', 'node')).to eq("#{major}.x")
    end

    it 'is the release the image installs' do
      expect(dockerfile_args['NODE_VERSION']).to eq(version)
      expect(bake_default('VULCAN_NODE_VERSION')).to eq(version)
    end

    it 'verifies each image architecture against the checksum mise.lock records' do
      { 'amd64' => 'linux-x64', 'arm64' => 'linux-arm64' }.each do |docker_arch, platform|
        locked = locked_platform('node', platform)
        expect(locked['url']).to eq("https://nodejs.org/dist/v#{version}/node-v#{version}-#{platform}.tar.gz")
        arg = "NODE_SHA256_#{docker_arch.upcase}"
        expect(dockerfile_args[arg]).to eq(sha256(locked)), "#{arg} does not match mise.lock's #{platform} checksum"
      end
    end
  end

  describe 'npm' do
    # The application and the documentation site are separate packages, each
    # with its own lockfile.
    def package_folders
      { 'application' => Rails.root, 'documentation site' => Rails.root.join('docs') }
    end

    def manifest(folder)
      JSON.parse(folder.join('package.json').read)
    end

    # The locked packages, keyed by install path. The '' entry is the package
    # itself.
    def locked_packages(folder)
      JSON.parse(folder.join('package-lock.json').read).fetch('packages').except('')
    end

    def package_name(path)
      path.split('node_modules/').last
    end

    # Each allowed script, as npm writes an approval: name@version.
    def allowed_scripts(folder)
      manifest(folder).fetch('allowScripts').select { |_package, allowed| allowed }.keys
    end

    def hook_commands(hook)
      YAML.safe_load_file(Rails.root.join('lefthook.yml')).dig(hook, 'commands').values.pluck('run')
    end

    # The npm install commands of every place outside the image and CI that
    # installs packages.
    def install_commands
      { 'the npm scripts' => package_folders.values.flat_map { |folder| manifest(folder).fetch('scripts').values },
        'bin/setup' => Rails.root.join('bin/setup').readlines.grep_v(/^\s*#/),
        'the documentation build' => DocsSite::BUILD_COMMANDS,
        'the post-checkout hook' => hook_commands('post-checkout'),
        'the post-merge hook' => hook_commands('post-merge') }.transform_values do |lines|
        lines.flat_map { |line| line.scan(/\bnpm (?:ci|clean-install|install|i|add|update)\b[^&|"')]*/).map(&:strip) }
      end
    end

    # The packages that the asset build's configuration and the documentation
    # site's configuration and theme import.
    def imported_by_builds
      { 'application' => ['esbuild.config.js'],
        'documentation site' => Rails.root.glob('docs/.vitepress/{*.mjs,theme/**/*.{js,mjs,ts,vue}}') }
        .transform_values do |files|
        files.flat_map { |file| Rails.root.join(file).read.scan(/(?:\bfrom|\bimport|\brequire\()\s*["']([^."'][^"']*)["']/) }
             .flatten.map { |import| import[%r{\A(?:@[^/]+/)?[^/]+}] }.uniq.grep_v(/\A(?:node:.*|fs|path)\z/)
      end
    end

    it 'is the only package manager' do
      leftovers = %w[yarn.lock .yarnrc.yml bin/yarn docs/yarn.lock pnpm-lock.yaml docs/pnpm-lock.yaml]
                  .select { |path| Rails.root.join(path).exist? }
      expect(leftovers).to be_empty

      package_folders.each do |name, folder|
        expect(folder.join('package-lock.json')).to exist, "the #{name} has no package-lock.json"
        expect(manifest(folder).keys & %w[packageManager resolutions dependenciesMeta]).to be_empty, name
      end
    end

    # Someone who follows a guide or a script that still says Yarn gets a broken
    # setup. Records of past work keep the word: the changelog, the notes of
    # each release, the board's history, and the working documents that are not
    # published.
    it 'is the only one that current files name' do
      records = %w[CHANGELOG.md BENCHMARK-VIEWER-DESIGN.md .beads/issues.jsonl docs/plans docs/decisions docs/research
                   docs/superpowers docs/site/release-notes/v*.md]
      this_spec = Pathname(__FILE__).relative_path_from(Rails.root).to_s
      output, status = Open3.capture2('git', 'grep', '-n', '-i', 'yarn', '--', '.',
                                      *[*records, this_spec].map { |path| ":(exclude)#{path}" },
                                      chdir: Rails.root.to_s)
      expect(status.exitstatus).to be_between(0, 1), 'git grep failed'

      # jsbundling-rails gives its setting this name whatever the package manager.
      # The two ignore files keep out what an older checkout still holds.
      named = output.lines.grep_v(%r{\A\.(?:git|docker)ignore:\d+:\S*\.yarn/?$})
      expect(named.select { |line| line.gsub('SKIP_YARN_INSTALL', '').match?(/yarn/i) }).to be_empty
    end

    # A checkout from before the change still holds these folders, and npm does
    # not remove them.
    it 'keeps the folders of the old one out of Git and out of the image' do
      folders = %w[.yarn docs/.yarn]
      ignored, = Open3.capture2('git', 'check-ignore', *folders.map { |folder| "#{folder}/install-state.gz" },
                                chdir: Rails.root.to_s)
      expect(ignored.lines.size).to eq(folders.size)
      expect(Rails.root.join('.dockerignore').readlines(chomp: true)).to include('**/.yarn')
    end

    # Node's archive brings npm, so Node's checksum in mise.lock covers it.
    it 'comes with Node, not from a tool of its own' do
      expect(lock.fetch('tools').keys).to contain_exactly('ruby', 'node')
      mise = Tomlrb.load_file(Rails.root.join('mise.toml').to_s)
      expect(mise.dig('settings', 'idiomatic_version_file_enable_tools')).to contain_exactly('ruby', 'node')
      expect(mise).not_to have_key('tool_alias')
    end

    # Without the last setting npm runs an unapproved install script with a
    # notice only, in every install that does not pass the option itself:
    # a developer's `npm ci`, and Heroku's.
    it 'refuses conflicting peer dependencies, an unsupported Node release and unapproved install scripts' do
      package_folders.each do |name, folder|
        settings = folder.join('.npmrc').readlines(chomp: true)
        expect(settings).to include('strict-peer-deps=true', 'engine-strict=true', 'strict-allow-scripts=true'), name
      end
    end

    # An npm before 11.19 does not know allowScripts: it prints a warning and
    # runs every install script. Not in engines.npm, because Heroku answers a
    # range there by installing the newest npm that fits.
    it 'refuses an npm that does not know the install-script settings' do
      package_folders.each do |name, folder|
        expect(manifest(folder).dig('devEngines', 'packageManager'))
          .to eq('name' => 'npm', 'version' => '>=11.19.0', 'onFail' => 'error'), name
        expect(manifest(folder).fetch('engines', {})).not_to have_key('npm'), name
      end
    end

    it 'installs from the lockfile without changing it' do
      install_commands.each do |place, commands|
        expect(commands).not_to be_empty, "#{place} installs nothing"
        expect(commands).to all(eq('npm ci --strict-allow-scripts')), "#{place}: #{commands.inspect}"
      end
    end

    # A hook that skipped one package would leave its lockfile unchecked.
    it 'installs each package again when a checkout or a merge changes it' do
      %w[post-checkout post-merge].each do |hook|
        expect(hook_commands(hook)).to include(
          %r{ -- package\.json package-lock\.json \.npmrc \|\| npm ci },
          %r{ -- docs/package\.json docs/package-lock\.json docs/\.npmrc \|\| \(cd docs && npm ci }
        ), hook
      end
    end

    # Git names no previous commit for a new worktree, and `git diff` fails on
    # that. A new worktree has no packages yet, so the folder is asked first.
    it 'installs a package whose folder is missing before it compares commits' do
      %w[post-checkout post-merge].each do |hook|
        expect(hook_commands(hook)).to include(
          /\A\[ -d node_modules \] && git diff /, %r{\A\[ -d docs/node_modules \] && git diff }
        ), hook
      end
    end

    # npm puts a package's own dependencies next to it, so an import of one that
    # is not declared works until an update moves it.
    it 'declares every package that the application and its tests import' do
      files = Rails.root.glob('{app,spec}/javascript/**/*.{js,vue}')
      # Leaves out relative paths, Node's own modules and the aliases @/ and @test/.
      imports = files.flat_map { |file| file.read.scan(/^(?:import|\}) ?[^"'\n]*["']([^."'][^"']*)["'];?$/) }
                     .flatten.grep_v(%r{\A(?:@/|@test/|node:|fs\z|path\z)})
                     .map { |import| import[%r{\A(?:@[^/]+/)?[^/]+}] }.uniq
      expect(imports).to include('vue', 'portal-vue')
      declared = manifest(Rails.root).values_at('dependencies', 'devDependencies').flat_map(&:keys)
      expect(imports - declared).to be_empty
    end

    # A production-only install leaves devDependencies out, and a deployment
    # builds both the assets and the documentation site.
    it 'keeps what the two builds import in a production-only install' do
      imported_by_builds.each do |name, imports|
        expect(imports).not_to be_empty, name
        missing = imports - manifest(package_folders.fetch(name)).fetch('dependencies').keys
        expect(missing).to be_empty, "the #{name} build imports #{missing.inspect}, which are not in dependencies"
      end
    end

    # Third-party install scripts are off. vue-demi's is the one allowed: it
    # switches vue-demi to its Vue 2 build, without which Pinia and the asset
    # build fail. Allowing another package's script, or a new version of this
    # one, is a reviewed change.
    it 'runs no third-party install script except the allowlisted ones' do
      version = locked_packages(Rails.root).fetch('node_modules/vue-demi').fetch('version')
      expect(allowed_scripts(Rails.root)).to eq(["vue-demi@#{version}"])
      expect(allowed_scripts(Rails.root.join('docs'))).to be_empty
    end

    it 'has a decision for every locked package that carries an install script' do
      package_folders.each do |name, folder|
        decided = manifest(folder).fetch('allowScripts').keys.map { |package| package[/\A@?[^@]+/] }
        scripted = locked_packages(folder).select { |_path, entry| entry['hasInstallScript'] }
                                          .keys.map { |path| package_name(path) }.uniq
        expect(decided).to match_array(scripted), name
      end
    end

    # esbuild-sass-plugin asks for sass-embedded, a compiled program for each
    # platform. The override gives it the sass the build already uses, and must
    # name the same version.
    it 'gives the asset build one Sass, and no compiled one' do
      sass = manifest(Rails.root).dig('dependencies', 'sass')
      expect(sass).to match(/\A\d+\.\d+\.\d+\z/)
      expect(manifest(Rails.root).dig('overrides', 'esbuild-sass-plugin', 'sass-embedded')).to eq("npm:sass@#{sass}")

      package_folders.each do |name, folder|
        compiled = locked_packages(folder).reject { |_path, entry| entry['name'] == 'sass' }
                                          .keys.map { |path| package_name(path) }.grep(/\Asass-embedded/)
        expect(compiled).to be_empty, name
      end
    end
  end

  describe 'npm in the image' do
    # Node's archive, whose checksum the image verifies, brings npm.
    it 'comes with Node, not from a download of its own' do
      expect(dockerfile.scan(%r{https://[^\s"]*(?:yarnpkg|pnpm|npmjs)[^\s"]*})).to be_empty
      expect(dockerfile[/^\s*[^#\n]*\b(?:corepack|npm (?:install|i) -g)\b/]).to be_nil
    end

    it 'installs from the lockfile without changing it, as CI does' do
      compose = Rails.root.join('docker-compose.dev.yml').read
      { 'Dockerfile' => dockerfile, 'docker-compose.dev.yml' => compose }.each do |name, content|
        installs = content.lines.grep_v(/^\s*#/).join.scan(/\bnpm (?:ci|clean-install|install|i|add|update)\b[^;&\n\\]*/).map(&:strip)
        expect(installs).not_to be_empty, name
        expect(installs).to all(eq('npm ci --strict-allow-scripts')), "#{name}: #{installs.inspect}"
      end
    end

    # The development container's own install line, run in a scratch folder with
    # a stand-in for npm. npm writes node_modules/.package-lock.json last, so a
    # newer source file means that the packages are out of date.
    describe 'at the start of the development container' do
      def installs?(newer: nil, installed: true)
        Dir.mktmpdir do |dir|
          root = Pathname(dir)
          root.join('bin').mkpath
          root.join('bin/npm').write("#!/bin/sh\necho \"npm $*\"\n")
          root.join('bin/npm').chmod(0o755)
          sources.each { |file| touch(root.join(file), file == newer ? 60 : -60) }
          touch(root.join('node_modules/.package-lock.json'), 0) if installed
          output, status = Open3.capture2e({ 'PATH' => "#{root.join('bin')}:#{ENV.fetch('PATH')}" },
                                           'bash', '-ec', install_line, chdir: dir)
          expect(status).to be_success, output
          output.include?('npm ci --strict-allow-scripts')
        end
      end

      def touch(path, seconds)
        path.dirname.mkpath
        path.write('')
        time = Time.current.to_i + seconds
        File.utime(time, time, path)
      end

      let(:sources) { %w[package.json package-lock.json .npmrc] }
      let(:install_line) do
        compose = YAML.safe_load_file(Rails.root.join('docker-compose.dev.yml'), aliases: true)
        compose['services'].values.filter_map { |service| service['command'] }.join
                           .split(';').find { |line| line.include?('npm ci') }.strip
      end

      it 'installs nothing when nothing changed' do
        expect(installs?).to be(false)
      end

      it 'installs when there are no packages yet' do
        expect(installs?(installed: false)).to be(true)
      end

      it 'installs when any file that decides about the packages is newer' do
        expect(sources.select { |file| installs?(newer: file) }).to eq(sources)
      end
    end

    # Rails would run `npm install` again before the asset build, and that one
    # may change the lockfile.
    it 'does not let asset precompilation install the packages again' do
      expect(dockerfile[/^.*rails assets:precompile/]).to include('SKIP_YARN_INSTALL=1')
    end
  end

  describe 'npm in continuous integration' do
    def setup_action
      YAML.safe_load_file(Rails.root.join('.github/actions/setup-toolchain/action.yml')).dig('runs', 'steps')
    end

    # Every step of every workflow and local action.
    def steps
      Rails.root.glob('.github/{workflows,actions/*}/*.yml').flat_map do |file|
        content = YAML.safe_load_file(file, aliases: true)
        content.key?('runs') ? content.dig('runs', 'steps') : content['jobs'].values.flat_map { |job| job['steps'].to_a }
      end
    end

    def commands
      steps.filter_map { |step| step['run'] }.join("\n").lines.grep_v(/^\s*#/).join
    end

    it 'installs Node with mise, and no package manager besides' do
      tools = setup_action.find { |step| step['uses'].to_s.start_with?('jdx/mise-action@') }.dig('with', 'install_args')
      expect(tools.scan(/&& '([^']+)'/).flatten).to eq(%w[ruby node])
    end

    it 'installs from the lockfile without changing it' do
      installs = commands.scan(/\bnpm (?:ci|clean-install|install|i|add|update)\b[^;&\n]*/).map(&:strip)
      expect(installs.size).to be >= 2
      expect(installs).to all(eq('npm ci --strict-allow-scripts'))
    end

    # npm keeps an option for itself unless `--` comes first, so the script
    # would run without it.
    it 'runs scripts that exist, and passes their options on' do
      scripts = [Rails.root, Rails.root.join('docs')].flat_map do |folder|
        JSON.parse(folder.join('package.json').read).fetch('scripts').keys
      end
      calls = commands.scan(/\bnpm run (\S+)([^;&\n]*)/)
      expect(calls).not_to be_empty
      expect(calls.map(&:first) - scripts).to be_empty
      expect(calls.map { |_script, options| options.strip }.reject(&:empty?)).to all(start_with('-- '))
    end

    # hashFiles ignores a file that does not exist, so a cache keyed on one
    # is never renewed.
    it 'keys its caches on files that exist' do
      patterns = steps.filter_map { |step| step.dig('with', 'key') }.join.scan(/hashFiles\(([^)]*)\)/)
                      .flat_map { |(files)| files.scan(/'([^']+)'/).flatten }.uniq
      expect(patterns).to include('package-lock.json', 'docs/package-lock.json')
      expect(patterns.reject { |pattern| Rails.root.glob(pattern).any? }).to be_empty
    end

    # A file that is missing from the key leaves the tests with an old site.
    it 'builds the documentation site again when any of its sources changes' do
      key = steps.filter_map { |step| step.dig('with', 'key') }.find { |name| name.start_with?('docs-build-') }
      # GitHub's `folder/**` takes every file below; Ruby's needs `folder/**/*`.
      patterns = key.scan(/'([^']+)'/).flatten.map { |pattern| pattern.sub(%r{/\*\*\z}, '/**/*') }
      sources, = Open3.capture2('git', 'ls-files', 'docs/site', 'docs/.vitepress', 'docs/package.json',
                                'docs/package-lock.json', 'doc/openapi', 'doc/openapi.yaml', 'package.json',
                                'package-lock.json', 'lib/docs_site.rb', 'lib/tasks/docs_site.rake',
                                'redocly.yaml', 'mise.lock', '.npmrc', 'docs/.npmrc',
                                chdir: Rails.root.to_s)
      missed = sources.lines(chomp: true).reject do |file|
        patterns.any? { |pattern| File.fnmatch?(pattern, file, File::FNM_PATHNAME | File::FNM_DOTMATCH) }
      end
      expect(missed).to be_empty
    end

    # The site publishes some documents of the repository's root through links,
    # so a change to one of those has to publish the site again.
    it 'publishes the documentation site when a document outside docs/ that it shows changes' do
      links, = Open3.capture2('git', 'ls-files', '-s', 'docs/site', chdir: Rails.root.to_s)
      shown = links.lines(chomp: true).select { |line| line.start_with?('120000') }.map do |line|
        Rails.root.join(line.split("\t").last).realpath.relative_path_from(Rails.root).to_s
      end
      expect(shown).to include('ENVIRONMENT_VARIABLES.md')
      workflow = YAML.safe_load_file(Rails.root.join('.github/workflows/docs.yml'), aliases: true)
      %w[push pull_request].each do |event|
        paths = workflow.fetch(true).dig(event, 'paths')
        expect(shown.reject { |file| paths.any? { |path| File.fnmatch?(path, file) } }).to be_empty, event
      end
    end

    # The documentation has a workflow of its own, but these checks guard its
    # packages too. As on GitHub, the last pattern that matches decides.
    it 'runs these checks when the packages of the documentation site change' do
      workflow = YAML.safe_load_file(Rails.root.join('.github/workflows/ci.yml'), aliases: true)
      started = %w[docs/package.json docs/package-lock.json docs/.npmrc app/models/user.rb Dockerfile]
      not_started = %w[docs/site/index.md README.md .github/workflows/docs.yml]
      %w[push pull_request].each do |event|
        paths = workflow.fetch(true).dig(event, 'paths').to_a
        runs = lambda do |file|
          last = paths.reverse.find { |path| File.fnmatch?(path.delete_prefix('!'), file, File::FNM_DOTMATCH) }
          !last.nil? && !last.start_with?('!')
        end
        expect(started).to all(satisfy(&runs)), event
        expect(not_started.select(&runs)).to be_empty, event
      end
    end
  end
end
