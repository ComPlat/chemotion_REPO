# frozen_string_literal: true

WebMock.disable_net_connect!(
  allow_localhost: true,
  allow: [
    # Chrome for Testing endpoints the webdrivers gem (5.3+) uses to resolve and
    # download chromedriver. Chrome 115 retired chromedriver.storage.googleapis.com;
    # version metadata now comes from googlechromelabs.github.io and the binary from
    # storage.googleapis.com/chrome-for-testing-public. Without these, feature specs
    # fail on browser boot with WebMock::NetConnectNotAllowedError.
    'googlechromelabs.github.io',
    'storage.googleapis.com',
    'chromedriver.storage.googleapis.com', # legacy fallback for Chrome < 115
    'github.com', # /mozilla/geckodriver/releases'
    's3.amazonaws.com'
  ]
)
