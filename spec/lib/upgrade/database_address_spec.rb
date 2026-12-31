# frozen_string_literal: true

require 'rails_helper'
require_relative '../../../lib/upgrade/database_address'
require_relative '../../../lib/upgrade/legacy_db_renamer'

##
# bin/setup and bin/db-rename-legacy talk to the database server before Rails
# boots. They have to reach the server that Rails reaches: on another one they
# would report a missing database, or rename databases that belong to someone
# else. Rails takes a setting from the shell first, then from the .env files
# (.env.example lists their order), then from the defaults in database.yml.
RSpec.describe Upgrade::DatabaseAddress do
  let(:unset) { %w[DATABASE_HOST DATABASE_PORT POSTGRES_USER POSTGRES_PASSWORD].index_with(nil).symbolize_keys }

  def read(files: {}, **shell)
    Dir.mktmpdir do |root|
      files.each { |name, content| File.write(File.join(root, name), content) }
      ClimateControl.modify(unset.merge(RAILS_ENV: 'development').merge(shell)) { described_class.read(root: root) }
    end
  end

  it 'has the defaults of database.yml when nothing is set' do
    expect(read).to eq(host: '127.0.0.1', port: 5432, user: 'postgres', password: 'postgres')
  end

  it 'reads what is set only in .env' do
    content = "DATABASE_HOST=db.example.test\nDATABASE_PORT=5999\nPOSTGRES_USER=u\nPOSTGRES_PASSWORD=p\n"
    expect(read(files: { '.env' => content })).to eq(host: 'db.example.test', port: 5999, user: 'u', password: 'p')
  end

  it 'takes the more specific file first' do
    files = { '.env' => 'DATABASE_PORT=5001', '.env.development' => 'DATABASE_PORT=5002',
              '.env.local' => 'DATABASE_PORT=5003', '.env.development.local' => 'DATABASE_PORT=5004' }
    found = Array.new(files.size) { |count| read(files: files.first(count + 1).to_h)[:port] }
    expect(found).to eq([5001, 5002, 5003, 5004])
  end

  it 'takes the shell before every file' do
    expect(read(files: { '.env' => 'DATABASE_PORT=5999' }, DATABASE_PORT: '5432')[:port]).to eq(5432)
  end

  # Rails loads the files in development and test only.
  it 'leaves the files alone in production' do
    expect(read(files: { '.env' => 'DATABASE_PORT=5999' }, RAILS_ENV: 'production')[:port]).to eq(5432)
  end

  it 'is where the databases are renamed' do
    address = { host: 'db.example.test', port: 5999, user: 'u', password: 'p' }
    allow(described_class).to receive(:read).and_return(address)
    allow(Upgrade::LegacyDbRenamer).to receive(:new)
    Upgrade::LegacyDbRenamer.from_env
    expect(Upgrade::LegacyDbRenamer).to have_received(:new).with(anything, **address)
  end
end
