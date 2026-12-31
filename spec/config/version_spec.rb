# frozen_string_literal: true

require 'rails_helper'
require 'rake'
require 'tmpdir'

RSpec.describe 'application version' do
  # REQUIREMENT: Version must have a single source of truth in Ruby,
  # accessible from controllers/views, and consistent with VERSION file,
  # package.json and package-lock.json.

  describe 'Vulcan::VERSION constant' do
    it 'is defined' do
      expect(defined?(Vulcan::VERSION)).to eq('constant')
    end

    it 'follows semver format' do
      expect(Vulcan::VERSION).to match(/\A\d+\.\d+\.\d+\z/)
    end

    it 'matches VERSION file (without v prefix)' do
      version_file = Rails.root.join('VERSION').read.strip.delete_prefix('v')
      expect(Vulcan::VERSION).to eq(version_file)
    end

    it 'matches package.json version' do
      package = JSON.parse(Rails.root.join('package.json').read)
      expect(Vulcan::VERSION).to eq(package['version'])
    end

    # npm repeats the application's version in the lockfile, in two places.
    it 'matches package-lock.json version' do
      lockfile = JSON.parse(Rails.root.join('package-lock.json').read)
      expect(lockfile['version']).to eq(Vulcan::VERSION)
      expect(lockfile.dig('packages', '', 'version')).to eq(Vulcan::VERSION)
    end
  end

  # A release changes VERSION and runs this task. It runs here on copies, so a
  # failure cannot leave the real files changed.
  describe 'version:sync' do
    before(:all) { load_rake_tasks }

    after { Rake::Task['version:sync'].reenable }

    def in_copy_at(version)
      Dir.mktmpdir do |dir|
        root = Pathname(dir)
        %w[package.json package-lock.json].each do |file|
          content = JSON.parse(Rails.root.join(file).read)
          content['version'] = version
          content['packages']['']['version'] = version if content.key?('packages')
          root.join(file).write("#{JSON.pretty_generate(content)}\n")
        end
        allow(Rails).to receive(:root).and_return(root)
        yield root
      end
    end

    def versions(root)
      lockfile = JSON.parse(root.join('package-lock.json').read)
      [JSON.parse(root.join('package.json').read)['version'],
       lockfile['version'], lockfile.dig('packages', '', 'version')]
    end

    def package_contents(root)
      root.glob('package*.json').index_with(&:binread)
    end

    it 'writes the version to package.json and to both places in package-lock.json' do
      in_copy_at('0.0.1') do |root|
        expect { Rake::Task['version:sync'].invoke }.to output.to_stdout_from_any_process
        expect(versions(root)).to eq([Vulcan::VERSION] * 3)
      end
    end

    it 'changes nothing else in either file' do
      originals = %w[package.json package-lock.json].index_with { |file| Rails.root.join(file).read }
      in_copy_at('0.0.1') do |root|
        expect { Rake::Task['version:sync'].invoke }.to output.to_stdout_from_any_process
        originals.each { |file, content| expect(root.join(file).read).to eq(content), file }
      end
    end

    it 'succeeds when the files already have the version' do
      in_copy_at(Vulcan::VERSION) do |root|
        expect { Rake::Task['version:sync'].invoke }.to output.to_stdout_from_any_process
        expect(versions(root)).to eq([Vulcan::VERSION] * 3)
      end
    end

    # npm exits successfully even when there is no root package to update.
    {
      'is missing' => :delete.to_proc,
      'is invalid' => ->(lockfile) { lockfile.write('not json') },
      'has no root package' => ->(lockfile) { lockfile.write('{}') }
    }.each do |state, damage|
      it "leaves both files unchanged when the lockfile #{state}" do
        in_copy_at('0.0.1') do |root|
          damage.call(root.join('package-lock.json'))
          originals = package_contents(root)
          expect { Rake::Task['version:sync'].invoke }.to raise_error(RuntimeError, /package-lock\.json/)
          expect(package_contents(root)).to eq(originals)
        end
      end
    end

    it 'restores both files when npm fails after writing them' do
      in_copy_at('0.0.1') do |root|
        manifest = root.join('package.json')
        package = JSON.parse(manifest.read)
        package['scripts']['version'] = 'exit 1'
        manifest.write(JSON.generate(package))
        originals = package_contents(root)
        expect { expect { Rake::Task['version:sync'].invoke }.to raise_error(RuntimeError, /npm version/) }
          .to output.to_stderr_from_any_process
        expect(package_contents(root)).to eq(originals)
      end
    end

    it 'stops when npm cannot update the files' do
      in_copy_at('0.0.1') do |root|
        root.join('package.json').write('not json')
        expect { expect { Rake::Task['version:sync'].invoke }.to raise_error(RuntimeError, /npm version/) }
          .to output.to_stderr_from_any_process
      end
    end
  end

  describe 'Rails config' do
    it 'exposes version via Rails.application.config.vulcan_version' do
      expect(Rails.application.config.vulcan_version).to eq(Vulcan::VERSION)
    end
  end

  describe 'health check config' do
    it 'success message includes version' do
      expect(HealthCheck.success).to include(Vulcan::VERSION)
    end
  end
end
