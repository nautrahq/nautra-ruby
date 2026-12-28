# SPDX-License-Identifier: Apache-2.0
# frozen_string_literal: true

module Nautra
  # What a program runs in: an image and the grants. Without a grant there is no directory, no network and no variable.
  class Box
    NAME = /\A[A-Za-z_][A-Za-z0-9_]*\z/
    # A secret's value goes to nautra in its own environment, so it may not take the place of what nautra or the system reads there.
    TAKEN = /\A(HOME|PATH|TMPDIR|NAUTRA_.*|LD_.*|DYLD_.*)\z/
    private_constant :NAME, :TAKEN

    # @param image a Linux image such as docker.io/library/ruby:3.4-alpine, fetched when it is not stored yet;
    #   with +wasm+, a .wasm file or an image of one
    # @param env [Hash] the program's variables
    # @param volumes [Array<Volume>]
    # @param network [Array<String>] the destinations that can be reached, as "host:port". A name does not lead to this
    #   machine or a private network unless its address is given too: ["wiki.internal:80", "10.0.0.7:80"]. From a Linux
    #   image only HTTP and HTTPS leave, and only to names. In the box, localhost is the box.
    # @param secrets [Array<Secret>]
    # @param memory_mib the most memory the program may use
    # @param timeout the most seconds a run may take, not counting the time to fetch the image. The first run with one on
    #   a machine may spend a few of them compiling nautra's kernel.
    # @param max_output how many bytes of stdout, and as many of stderr, a Result holds. The program goes on, and what it
    #   writes beyond that is let go. Without it a program that never stops writing fills this process's memory.
    # @param nautra the nautra to run, if not the one found by itself
    def initialize(image, wasm: false, env: {}, volumes: [], network: [], secrets: [], memory_mib: nil, timeout: nil, workdir: nil, max_output: nil, nautra: nil)
      @image = image.to_s
      raise ArgumentError, "not an image: #{@image.inspect}" if @image.empty? || @image.start_with?("-")

      @env = env.to_h { |name, value| [name.to_s, value.to_s] }
      @secrets = secrets.to_h { |s| [s.name.to_s, s.value.to_s] }
      @nautra = nautra
      (@env.to_a + @secrets.to_a).each do |name, value|
        raise ArgumentError, "not the name of a variable: #{name.inspect}" unless NAME.match?(name)
        raise ArgumentError, "the value of #{name} has a NUL in it" if value.b.include?("\0")
      end
      @options = wasm ? [] : ["--linux"]
      volumes.each { |v| @options << volume(v) }
      network.each do |to|
        raise ArgumentError, "an empty destination" if to.empty?

        @options << "--allow-net=#{to}"
      end
      secrets.each do |s|
        raise ArgumentError, "a secret cannot be named #{s.name}" if TAKEN.match?(s.name.to_s)

        @options << "--secret=#{s.name}@#{s.host}"
      end
      @options << "--memory=#{more_than_zero("memory_mib", Integer(memory_mib))}m" if memory_mib
      @options << "--timeout=#{(more_than_zero("timeout", timeout) * 1000).ceil}ms" if timeout
      raise ArgumentError, "max_output is not less than 0" if max_output&.negative?

      @max_output = max_output
      @options << "--workdir=#{workdir}" if workdir
    end

    # Runs a program to its end and collects what it wrote. An exit code other than 0 is no error.
    # +input+ is a String, or an IO to read.
    # An exception from outside, such as Timeout::Error, ends the program.
    def run(*arguments, input: "")
      start(*arguments) do |process|
        writer = Thread.new do
          input.respond_to?(:read) ? IO.copy_stream(input, process.stdin) : process.stdin.write(input)
          process.stdin.close
        rescue Errno::EPIPE, IOError
          nil # the program ended before it had read everything
        end
        process.collect
      ensure
        writer&.kill
      end
    end

    # Starts a program and returns at once. Its input stays open until stdin is closed. With a block, gives the process
    # to it and ends the program at the end of the block, if it still runs.
    def start(*arguments)
      process = Process.new(Run.new(Nautra.binary(@nautra), @options, @env, @secrets, @image, arguments.map(&:to_s)), @max_output)
      return process unless block_given?

      begin
        yield process
      ensure
        process.close
      end
    end

    private

    def volume(v)
      host = File.expand_path(v.host)
      if host.include?(":") || v.guest.include?(":") || !v.guest.start_with?("/")
        raise ArgumentError, "cannot mount #{host.inspect} at #{v.guest.inspect}: the place in the box is absolute, and neither path has a colon"
      end

      "--volume=#{host}:#{v.guest}#{":ro" unless v.writable}"
    end

    def more_than_zero(what, n) = n.positive? && n.finite? ? n : raise(ArgumentError, "#{what} is more than 0")
  end
end
