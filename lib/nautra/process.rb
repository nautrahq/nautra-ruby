# SPDX-License-Identifier: Apache-2.0
# frozen_string_literal: true

require "open3"

module Nautra
  # A running program. Read +stdout+ and +stderr+ as it writes them; what is not read may hold it up until #wait.
  class Process
    attr_reader :stdin, :stdout, :stderr

    def initialize(run, max_output = nil)
      @run = run
      @max_output = max_output
      @terminated = false
      @stdin, @stdout, @stderr, @thread = Open3.popen3(run.env, *run.line, unsetenv_others: true)
      [@stdin, @stdout, @stderr].each(&:binmode)
      @stdin.sync = true
    rescue StandardError
      run.close
      raise
    end

    def running? = @thread.alive?

    # Closes the input and waits for the end. The result holds what was not read yet.
    def wait
      @stdin.close
      collect
    end

    # @api private
    def collect
      @collect ||= begin
        readers = [@stdout, @stderr].map { |io| Thread.new { head(io) }.tap { |t| t.report_on_exception = false } }
        (out, more_out), (err, more_err) = readers.map(&:value)
        status = @thread.value
        raise Terminated, "terminated" if @terminated

        @run.result(status, out, err, more_out || more_err)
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

    private

    # The first of what comes, and whether there was more. All of it is read.
    def head(io)
      return [io.read, false] unless @max_output

      kept = "".b
      more = false
      while (piece = io.read(1 << 16))
        room = @max_output - kept.bytesize
        more ||= piece.bytesize > room
        kept << piece.byteslice(0, room)
      end
      [kept, more]
    end
  end
end
