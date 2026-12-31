# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'app.json' do
  let(:manifest) { JSON.parse(Rails.root.join('app.json').read) }

  # Heroku does not merge the two lists: for a review app, the settings under
  # environments.review completely replace the general ones.
  # https://devcenter.heroku.com/articles/app-json-schema#environments
  it 'repeats every general setting for review apps' do
    general = manifest.fetch('env')
    review = manifest.dig('environments', 'review', 'env')
    expect(general).not_to be_empty
    expect(review.slice(*general.keys)).to eq(general)
  end

  # Two workers needed about 820 MB under load, and a basic dyno has 512 MB.
  it 'runs one process on the small server it asks for' do
    expect(manifest.dig('formation', 'web', 'size')).to eq('basic')
    expect(manifest.dig('env', 'WEB_CONCURRENCY', 'value')).to eq('0')
  end

  # Heroku adds no database by itself, and the release step migrates one.
  it 'brings a database, with the Heroku Button as well as for a review app' do
    [manifest['addons'], manifest.dig('environments', 'review', 'addons')].each do |addons|
      expect(addons.to_a).to include(start_with('heroku-postgresql:'))
    end
  end
end
