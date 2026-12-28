# frozen_string_literal: true

require 'rails_helper'

# TEMPORARY: proves that CI's Ruby 4.0 jobs run Ruby 4.0. fiddle is a default
# gem up to Ruby 3.4 and is not in the bundle, so requiring it fails only on
# 4.0. Removed in the next commit.
RSpec.describe 'Ruby matrix probe' do
  it 'loads a library that Ruby 4.0 no longer ships as a default gem' do
    expect { require 'fiddle' }.not_to raise_error
  end
end
