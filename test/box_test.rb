# SPDX-License-Identifier: Apache-2.0
# frozen_string_literal: true

require "minitest/autorun"
require "socket"
require "stringio"
require "timeout"
require "tmpdir"
require "nautra"

class BoxTest < Minitest::Test
  include Nautra

  IMAGE = "mirror.gcr.io/library/busybox:1.37"
  Box.new(IMAGE, timeout: 60).run("true") # fetches the image, and compiles the kernel as a run with a deadline has it
  Box.new(IMAGE).run("true")

  def sh(script, **grants) = Box.new(IMAGE, **grants).run("sh", "-c", script)

  def test_gives_variables_as_they_are
    env = { "PLAIN" => "nautra", "ODD" => " a \"b\" $HOME #c ", "EMPTY" => "", "LINES" => "one\ntwo\r\n", "KANJI" => "潮" }
    r = sh(env.keys.map { |k| "printf \"%s|\" \"$#{k}\";" }.join, env:)
    assert_equal env.values.map { |v| "#{v}|" }.join, r.text
  end

  def test_gives_the_exit_code_and_standard_error
    r = sh("echo leaving >&2; exit 7")
    assert_equal [7, "", "leaving\n"], [r.exit_code, r.stdout, r.stderr]
    refute r.success?
    assert_equal [124, 125], [124, 125].map { |n| sh("exit #{n}").exit_code } # nautra's own codes, but the program's here
    assert_equal 127, Box.new(IMAGE).run("/bin/none").exit_code
  end

  def test_takes_a_large_input_whole
    data = (0..255).to_a.pack("C*") * 12_000
    assert_equal data, Box.new(IMAGE).run("cat", input: data).stdout
    assert_equal data, Box.new(IMAGE).run("cat", input: StringIO.new(data)).stdout
    File.open(__FILE__) { |f| assert_equal File.binread(__FILE__), Box.new(IMAGE).run("cat", input: f).stdout }
    assert_equal 0, Box.new(IMAGE).run("true", input: data).exit_code # and one nobody reads
  end

  def test_holds_no_more_output_than_it_is_told
    write = "head -c 5000000 /dev/zero; head -c 10 /dev/zero >&2; exit 3"
    box = Box.new(IMAGE, max_output: 1000)
    [box.run("sh", "-c", write), box.start("sh", "-c", write, &:wait)].each do |r|
      assert_equal [1000, 10, true, 3], [r.stdout.bytesize, r.stderr.bytesize, r.truncated?, r.exit_code] # it went on to its end
    end
    r = box.run("sh", "-c", "head -c 1000 /dev/zero")
    assert_equal [1000, false], [r.stdout.bytesize, r.truncated?]
  end

  def test_says_what_was_used
    u = sh("i=0; while [ $i -lt 100000 ]; do i=$((i+1)); done").usage
    assert_operator u.cpu, :>, 0.01
    assert_operator u.wall, :>=, u.cpu
    assert_operator u.memory_peak, :>, 1 << 20
  end

  def test_gives_nautra_only_the_variables_it_reads
    Dir.mktmpdir do |d|
      said = File.join(d, "said")
      File.write(binary = File.join(d, "nautra"), "#!/bin/sh\nenv > #{said}\n", perm: 0o700)
      ENV["DATABASE_PASSWORD"] = "kept here"
      ENV["NAUTRA_NO_CACHE"] = "1"
      assert_raises(RunRefused) { Box.new(IMAGE, nautra: binary, secrets: [Secret.new(name: "TOKEN", host: "a.example", value: "given")]).run("true") }
      text = File.read(said)
      refute_includes text, "kept here"
      ["NAUTRA_NO_CACHE=1", "TOKEN=given", "HOME="].each { |given| assert_includes text, given }
    ensure
      %w[DATABASE_PASSWORD NAUTRA_NO_CACHE].each { |name| ENV.delete(name) }
    end
  end

  def test_talks_while_it_runs
    Box.new(IMAGE).start("sh", "-c", 'while read l; do echo "<$l>"; done') do |p|
      %w[one two].each do |word|
        p.stdin.puts(word)
        assert_equal "<#{word}>\n", p.stdout.gets
      end
      assert p.running?
      p.stdin.close
      assert_equal 0, p.wait.exit_code
      refute p.running?
    end
  end

  def test_wait_takes_what_was_not_read
    Box.new(IMAGE).start("sh", "-c", "cat; head -c 1000000 /dev/zero; head -c 1000000 /dev/zero >&2") do |p| # and closes the input
      r = p.wait
      assert_equal [1_000_000, 1_000_000], [r.stdout.bytesize, r.stderr.bytesize]
      assert_same r, p.wait
    end
    Box.new(IMAGE).start("sh", "-c", "exit 5") do |p|
      p.stdout.read
      sleep 0.2
      p.terminate # too late
      assert_equal 5, p.wait.exit_code
    end
  end

  def test_mounts_to_read_unless_said
    Dir.mktmpdir do |d|
      File.write("#{d}/f", "here")
      assert_equal "here", sh("cat f; echo x > new", volumes: [Volume.new(d, "/data")], workdir: "/data").text
      refute_path_exists "#{d}/new"
      sh("echo x > /data/new", volumes: [Volume.new(d, "/data", true)])
      assert_equal "x\n", File.read("#{d}/new")
    end
  end

  def test_ends_at_its_deadline
    r = sh("echo a; sleep 20", timeout: 0.5)
    assert_equal [124, true, "a\n"], [r.exit_code, r.timed_out?, r.stdout]
  end

  def test_says_why_a_run_is_refused
    assert_match(/nowhere/, assert_raises(RunRefused) { sh("true", volumes: [Volume.new("/nowhere", "/data")]) }.message)
    assert_raises(RunRefused) { Box.new("/nowhere.wasm", wasm: true).run }
  end

  def test_reaches_only_what_it_is_granted
    r = sh("wget -qO- http://example.com/")
    assert_equal 1, r.exit_code
    assert_includes r.refusals.map { |x| [x.kind, x.target] }, %w[lookup example.com]
    serving do |port, seen|
      name = "inside.test:#{port}"
      network = [name, "127.0.0.1:#{port}"]
      fetch = "wget -qO- --header \"Authorization: $TOKEN\" http://#{name}/"
      assert_equal "pong\n", sh(fetch, network:, env: { "TOKEN" => "a" }).text
      assert_equal ["a"], seen
      refute_equal 0, sh(fetch, network: [name]).exit_code # a name alone does not lead to this machine
      # the program does not hold a secret, and it does not go out unencrypted
      secret = Secret.new("TOKEN", name, "the value")
      r = sh("echo $TOKEN; #{fetch}", network:, secrets: [secret])
      assert_match(/\Anautra-secret-\w+\n\z/, r.text)
      assert_includes r.refusals.last.reason, "unencrypted"
      assert_equal ["a"], seen
      refute_includes "#{secret} #{secret.inspect}", "the value"
    end
  end

  def test_can_be_ended_and_runs_several_at_once
    Box.new(IMAGE).start("sleep", "60") do |held|
      assert_equal (0...16).to_a, (0...16).map { |n| Thread.new { sh("exit #{n}").exit_code } }.map(&:value)
      assert held.running?
      held.terminate
      assert_raises(Terminated) { held.wait }
    end
  end

  def test_ends_the_program_when_it_is_interrupted
    began = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
    assert_raises(Timeout::Error) { Timeout.timeout(0.5) { Box.new(IMAGE).run("sleep", "60") } }
    assert_operator ::Process.clock_gettime(::Process::CLOCK_MONOTONIC) - began, :<, 5
  end

  def test_leaves_nothing_behind
    before = ENV["TMPDIR"]
    Dir.mktmpdir do |d|
      ENV["TMPDIR"] = d
      Box.new(IMAGE).start("sleep", "60") { assert_equal 1, Dir.children(d).size }
      sh("exit 1", env: { "A" => "b" })
      assert_empty Dir.children(d)
    ensure
      ENV["TMPDIR"] = before
    end
  end

  def test_says_what_is_wrong
    [["--privileged", {}], ["", {}], [IMAGE, { env: { "A B" => "c" } }], [IMAGE, { env: { "A" => "\0" } }], [IMAGE, { volumes: [Volume.new("/a", "/b:rw")] }],
     [IMAGE, { volumes: [Volume.new("/a", "b")] }], [IMAGE, { network: [""] }], [IMAGE, { secrets: [Secret.new("NAUTRA_HOME", "a.example", "x")] }],
     [IMAGE, { memory_mib: 0 }], [IMAGE, { timeout: 0 }]].each do |image, wrong|
      assert_raises(ArgumentError, "#{image} #{wrong}") { Box.new(image, **wrong) }
    end
    assert_raises(BinaryNotFound) { Box.new(IMAGE, nautra: "/nowhere/nautra").run("true") }
  end

  private

  # A server on this machine, which nautra finds by the name inside.test.
  def serving
    server = TCPServer.new("127.0.0.1", 0)
    seen = []
    thread = Thread.new do
      loop do
        c = server.accept
        head = []
        while (line = c.gets&.chomp) && !line.empty? do head << line end
        seen << head.find { |l| l.downcase.start_with?("authorization:") }&.split(": ", 2)&.last
        c.write("HTTP/1.1 200 OK\r\nContent-Length: 5\r\nConnection: close\r\n\r\npong\n")
        c.close
      end
    end
    ENV["NAUTRA_TEST_RESOLVE"] = "inside.test=127.0.0.1" # nautra's own hook for tests
    yield server.addr[1], seen
  ensure
    ENV.delete("NAUTRA_TEST_RESOLVE")
    thread&.kill
    server&.close
  end
end
