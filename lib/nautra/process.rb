# SPDX-License-Identifier: Apache-2.0
# frozen_string_literal: true

require "open3"

module Nautra
  # A running program. Read +stdout+ and +stderr+ as it writes them; what is not read may hold it up.
  class Process
    attr_reader :stdin, :stdout, :stderr

    def initialize(run)
      @run = run
      @terminated = false
      @stdin, @stdout, @stderr, @thread = Open3.popen3(run.env, *run.line)
      [@stdin, @stdout, @stderr].each(&:binmode)
      @stdin.sync = true
    rescue StandardError
      run.close
      raise
    end

    def running? = @thread.alive?

    # Waits for the end. The result holds what was not read yet. Close +stdin+ first if the program reads to its end.
    def wait
      @wait ||= begin
        readers = [@stdout, @stderr].map { |io| Thread.new { io.read }.tap { |t| t.report_on_exception = false } }
        out, err = readers.map(&:value)
        status = @thread.value
        raise Terminated, "terminated" if @terminated

        @run.result(status, out, err)
      ensure
        readers&.each(&:kill)
        @run.close unless running?
      end
    end

    # Ends the program now.
    def terminate
      return unless running?

      @terminated = true
      ::Process.kill(:KILL, @thread.pid)
    rescue Errno::ESRCH
      nil # it ended by itself in between
    end

    # Ends the program, if it still runs, and lets go of everything.
    def close
      terminate
      @thread.join
      [@stdin, @stdout, @stderr].each(&:close)
      @run.close
    end
  end
end
