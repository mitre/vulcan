# frozen_string_literal: true

Capybara.register_driver :chrome do |app|
  options = Selenium::WebDriver::Chrome::Options.new
  options.add_argument('--headless') if ENV['CI']

  client = Selenium::WebDriver::Remote::Http::Default.new
  client.read_timeout = 120

  Capybara::Selenium::Driver.new(app, browser: :chrome, http_client: client, options: options)
end

Capybara.default_driver = :chrome

# Chrome 158 rejects `origin: '*'` in the CDP Storage.clearDataForOrigin call
# that ChromeDriver#reset! ends with, so every system spec errors in teardown.
# Use the driver's generic reset! instead: it clears cookies and storage through
# the standard WebDriver API and never touches CDP.
# Delete once capybara releases a fix — teamcapybara/capybara#2865.
module ChromeResetWithoutCdpStorageClear
  def reset!
    return unless @browser
    return super if chromedriver_version < 158

    switch_to_window(window_handles.first)
    window_handles.drop(1).each { |handle| close_window(handle) }
    Capybara::Selenium::Driver.instance_method(:reset!).bind_call(self)
  end
end

Capybara::Selenium::Driver::ChromeDriver.prepend(ChromeResetWithoutCdpStorageClear)
