# SPDX-License-Identifier: Apache-2.0
# frozen_string_literal: true

require_relative "lib/nautra/version"

Gem::Specification.new do |s|
  s.name = "nautra"
  s.version = Nautra::VERSION
  s.summary = "Run Linux programs and WebAssembly from Ruby, with exactly what you grant them"
  s.authors = ["Aid-On"]
  s.homepage = "https://github.com/nautrahq/nautra-ruby"
  s.license = "Apache-2.0"
  s.required_ruby_version = ">= 3.2"
  # scripts/gems.sh puts nautra itself in the gem of each platform.
  s.platform = ENV["NAUTRA_PLATFORM"] if ENV["NAUTRA_PLATFORM"]
  s.files = Dir["lib/**/*.rb", "README.md", "LICENSE", "NOTICE"] + (ENV["NAUTRA_PLATFORM"] ? ["lib/nautra/bin/nautra"] : [])
  s.metadata = { "source_code_uri" => s.homepage, "rubygems_mfa_required" => "true" }
end
