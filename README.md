# nautra-ruby

Run Linux programs (arm64) and WebAssembly from Ruby with [Nautra](https://github.com/nautrahq/nautra), with exactly what you grant them. No container daemon, no root.

**Pre-release.** It is not on RubyGems yet: `gem "nautra", github: "nautrahq/nautra-ruby"` in a Gemfile.

```ruby
require "nautra"

box = Nautra::Box.new(
  "docker.io/library/ruby:3.4-alpine",
  volumes: [Nautra::Volume.new("./work", "/work")],                  # only to be read
  network: ["api.example.com:443"],                                  # nothing else can be reached
  secrets: [Nautra::Secret.new("API_KEY", "api.example.com", key)],  # the program never holds it
  memory_mib: 512,
  timeout: 30
)

result = box.run("ruby", "/work/job.rb", input: "...")               # to the end
puts result.exit_code, result.text, result.refusals

box.start("sh") do |process|                                         # or talk to it
  process.stdin.puts("echo $((6 * 7))")
  puts process.stdout.gets
end
```

## What it needs

It runs the `nautra` program, tested with 0.9.1: install it [as its documentation says](https://nautrahq.github.io/nautra/get-started/install/), or name it with `NAUTRA_BIN` or `Box.new(nautra: ...)`. The gems that `scripts/gems.sh` makes hold it. Ruby 3.2 or newer.

- macOS on Apple silicon, or Linux on x86-64 or arm64.
- Linux images are the `linux/arm64` ones on every machine. A WebAssembly program is run with `Nautra::Box.new("app.wasm", wasm: true)`.

## What a grant opens

- **Volumes**: a directory, only to be read unless you say it is writable. A Linux program sees it as it was when the run began.
- **Network**: `host:port`. A name that leads to this machine, a private network or cloud metadata is refused. To reach such a host, give its address too: `network: ["wiki.internal:80", "10.0.0.7:80"]`. From a Linux image only HTTP and HTTPS leave, and only to names. In the box, `localhost` is the box.
- **Secrets**: a value put on HTTPS requests to one host. The program holds a placeholder.
- **Variables**: only what is given. They go to nautra by a private file, apart from values with a line break or with a space at either end, which are on its command line, where other users of the machine can see them.

`result.refusals` tells what the program tried and was not allowed to do, and `result.usage` what it used: processor time, and memory at its most.

`max_output` is how much of its output is held. Set it for a program you do not trust: one that never stops writing would fill your memory.

Nautra itself is given `HOME`, `PATH`, `TMPDIR` and `NAUTRA_*` of your process's variables, and no others.

An exit code other than 0 is not an error. `Nautra::RunRefused` says that nautra did not start the program, and why.

## Development

`ruby -Ilib test/box_test.rb` runs the tests, with the `nautra` on `PATH` or in `NAUTRA_BIN`. `scripts/gems.sh` makes a gem for each platform, with nautra in it.

To release, set the version in `lib/nautra/version.rb` and push the tag `vX.Y.Z`. `.github/workflows/release.yml` tests, packs and, once a person has approved it, publishes to RubyGems.

The same box for other places: [nautra-ts](https://github.com/nautrahq/nautra-ts), [nautra-swift](https://github.com/nautrahq/nautra-swift) and [nautra-kotlin](https://github.com/nautrahq/nautra-kotlin) run inside an application, without the program; [nautra-python](https://github.com/nautrahq/nautra-python) and [nautra-go](https://github.com/nautrahq/nautra-go) run the program, as this does.

Licensed under Apache-2.0, see `LICENSE` and `NOTICE`.
