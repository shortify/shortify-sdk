# frozen_string_literal: true

Gem::Specification.new do |spec|
  spec.name = "shortify-sdk"
  spec.version = "0.1.0"
  spec.summary = "Shortify v1 server client for Ruby"
  spec.authors = ["Shortify"]
  spec.homepage = "https://shortify.com"
  spec.license = "Apache-2.0"
  spec.metadata = {
    "source_code_uri" => "https://github.com/shortify/shortify-sdk",
    "bug_tracker_uri" => "https://github.com/shortify/shortify-sdk/issues",
    "allowed_push_host" => "https://rubygems.org"
  }
  spec.files = Dir["lib/**/*.rb", "README.md", "LICENSE"]
  spec.require_paths = ["lib"]
  spec.required_ruby_version = ">= 2.6"
end
