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
end
