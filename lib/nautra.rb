# SPDX-License-Identifier: Apache-2.0
# frozen_string_literal: true

require_relative "nautra/version"
require_relative "nautra/box"
require_relative "nautra/process"
require_relative "nautra/run"

# Runs Linux programs (arm64) and WebAssembly with exactly what they are given.
#
#   box = Nautra::Box.new("docker.io/library/ruby:3.4-alpine")
#   box.run("ruby", "-e", "puts 6 * 7").text  # => "42\n"
module Nautra
  # Why a run has no exit code of its program's.
  class Error < StandardError; end

  # There is no nautra to run.
  class BinaryNotFound < Error; end

  # Nautra refused the run or could not start it. The message is nautra's.
  class RunRefused < Error; end

  # The run was ended by Process#terminate.
  class Terminated < Error; end

  # A directory of this machine, where the program sees it. Only to be read, unless +writable+.
  Volume = Data.define(:host, :guest, :writable) do
    def initialize(host:, guest:, writable: false) = super
  end

  # A value put on HTTPS requests to +host+ only, which may end with a port. The program finds a placeholder in the
  # variable +name+, never the value.
  Secret = Data.define(:name, :host, :value) do
    def inspect = "#<Nautra::Secret #{name}@#{host}>"
    alias_method :to_s, :inspect
    def pretty_print(q) = q.text(inspect)
  end

  # Something the program tried and was not allowed to do, or an address of a name that was left out.
  # +target+ is a name or an address.
  Refusal = Data.define(:kind, :target, :port, :reason)

  # What a program used, as nautra measured it: +cpu+ is seconds of the thread that ran it, +wall+ seconds with compiling
  # or loading it, which is what the timeout counts, and +memory_peak+ the most bytes it held at once. A Linux program's
  # kernel is in that, so it may be more than the box's memory_mib. Nautra's own work, such as translating a Linux
  # program, is in none of them.
  Usage = Data.define(:cpu, :wall, :memory_peak)

  # +truncated+ says whether it wrote more than the box's max_output, and +timed_out+ says whether the box's timeout ended the run. The exit code is then 124.
  Result = Data.define(:exit_code, :stdout, :stderr, :timed_out, :refusals, :truncated, :usage) do
    alias_method :truncated?, :truncated
    alias_method :timed_out?, :timed_out
    def success? = exit_code.zero?
    def text = stdout.dup.force_encoding(Encoding::UTF_8).scrub
  end

  # The nautra to run: the one given, $NAUTRA_BIN, the one in this gem, or the one on PATH.
  def self.binary(given = nil)
    if (named = given || ENV["NAUTRA_BIN"])
      return File.expand_path(named) if program?(named)

      raise BinaryNotFound, "#{named} is not a program that can be run"
    end
    bundled = File.join(__dir__, "nautra", "bin", "nautra")
    found = [bundled, *ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).reject(&:empty?).map { |dir| File.join(dir, "nautra") }].find { |path| program?(path) }
    found ? File.expand_path(found) : raise(BinaryNotFound, "nautra is not installed: see https://nautrahq.github.io/nautra/get-started/install/, or say where it is with NAUTRA_BIN")
  end

  def self.program?(path) = File.file?(path) && File.executable?(path)
  private_class_method :program?
end
