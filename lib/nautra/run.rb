# SPDX-License-Identifier: Apache-2.0
# frozen_string_literal: true

require "fileutils"
require "json"
require "tmpdir"

module Nautra
  # One run's command line, and the private directory with its variables and its audit record.
  class Run
    attr_reader :env, :line

    def initialize(binary, options, env, secrets, image, arguments)
      @directory = Dir.mktmpdir("nautra-") # for this user alone
      @audit = File.join(@directory, "audit.jsonl")
      # What nautra itself reads of this process's variables. The others stay here: they may be secrets, and nautra has no
      # use for them.
      @env = ENV.to_h.select { |name, _| %w[HOME PATH TMPDIR].include?(name) || name.start_with?("NAUTRA_") }.merge(secrets)
      @line = [binary, "run", "--quiet", "--interactive", "--audit=#{@audit}", *options]
      # Other users of the machine can read a command line, so the variables go by a file. It cannot say a line break, or a space at the end.
      by_file, by_line = env.partition { |_, value| !value.b.match?(/[\r\n]|\A\s|\s\z/n) }
      unless by_file.empty?
        file = File.join(@directory, "env")
        File.binwrite(file, by_file.map { |name, value| "#{name}=#{value}\n".b }.join)
        @line << "--env-file=#{file}"
      end
      @line.concat(by_line.map { |name, value| "--env=#{name}=#{value}" }, [image], arguments)
    rescue StandardError
      close
      raise
    end

    def result(status, out, err, truncated)
      entries = File.exist?(@audit) ? File.readlines(@audit, encoding: "UTF-8").map { |line| JSON.parse(line) } : []
      ended = entries.find { |e| e["kind"] == "run" }
      # The guest may exit with any of nautra's own codes. That it ran is in the record alone.
      raise RunRefused, why(status, err) if ended.nil? || ended["decision"] == "deny"

      refusals = entries.select { |e| e["decision"] == "deny" }.map do |e|
        Refusal.new(kind: e["kind"], target: e.values_at("name", "host", "address", "path").compact.first.to_s, port: e["port"], reason: e["reason"])
      end
      usage = Usage.new(cpu: ended["cpu_us"].to_i / 1e6, wall: ended["wall_us"].to_i / 1e6, memory_peak: ended["memory_peak_bytes"].to_i)
      Result.new(exit_code: status.exitstatus || (128 + status.termsig), stdout: out, stderr: err, timed_out: ended["timeout_hit"] == true, refusals:, truncated:, usage:)
    end

    def close = (FileUtils.remove_entry(@directory) if @directory && File.directory?(@directory))

    private

    def why(status, err)
      text = err.dup.force_encoding(Encoding::UTF_8).scrub
      said = text.lines(chomp: true).select { |line| line.start_with?("nautra: ") }.map { |line| line.delete_prefix("nautra: ") }
      [said.join("\n"), text.strip, "nautra ended with #{status}"].find { |s| !s.empty? }
    end
  end
  private_constant :Run
end
