---
name: golang-guidelines
description: Project-level Go guidelines — idiomatic layout (start flat, grow into cmd/internal, not golang-standards/project-layout), justfile, golangci-lint/govulncheck, prek, cobra+viper CLIs, charmbracelet TUIs, pgx, modernc.org/sqlite, table-driven/fuzz/property/benchmark tests, pprof profiling, testing LLM-generated code, multi-stage Dockerfile. Trigger on "new go project", "go project layout", "set up a go repo", "go.mod", "go best practices", starting/restructuring a Go codebase, or adding tests/lint/pre-commit config to one (not a one-off script).
---

# Go Project Guidelines

Project-level conventions for Go repos: layout and tooling, not language syntax. Use [clig.dev](https://clig.dev/) for CLI shape and [12-factor](https://12factor.net/) for service shape.

## Project layout

There is no official mega-layout. The 50k-star `golang-standards/project-layout` repo is **not** endorsed by the Go team; most real Go repos are simpler and do not need top-level `pkg/`. Official guidance is to grow into structure:

1. **One package at the module root** is enough for a real program. Start here.
2. Add **`internal/`** once you have implementation detail to hide from other modules that might import this one.
3. Add **`cmd/<binary>/`** only once you have more than one binary, or you're shipping both a library and a binary.

```text
myproject/
├── cmd/
│   └── myproject/
│       └── main.go
├── internal/            # implementation not meant to be imported elsewhere
├── docs/                # markdown docs — see "Docs folder"
├── go.mod
├── go.sum
├── justfile
├── .pre-commit-config.yaml
├── Dockerfile
└── README.md
```

For a **monorepo of related CLIs/services**, a production-friendly pattern:

- **One `go.mod` at the repo root, one root justfile** — don't split into multiple modules just because there are multiple binaries; that multiplies version-pinning and CI surface for no benefit until the binaries genuinely need independent release cadences. No per-subdirectory justfiles duplicating the same build logic.
- Each binary gets its own top-level dir with `<name>/cmd/<name>/main.go` plus whatever feature packages it needs.
- A shared **`libs/`** (or `shared/`) dir for packages used by more than one binary — the monorepo's answer to "does this go in `internal/` or `pkg/`": genuinely shared code lives there, importable by everything else in the module, not exported outside it.
- A dedicated `tools/` or `smoke/` dir for harnesses that exercise the *compiled* binaries end-to-end, not just `go test` — see "Testing".

To develop against a local copy of another module, use a workspace: `go work init .`, then `go work use ../mydep`. Never commit `go.work`, and add it to `.gitignore`. Do not add `replace` directives to `go.mod` for local development, because they leak into the committed module.

Repo-wide harness — `AGENTS.md`, spec dirs, module size, `just check` done-gate, auxiliary prek hooks, changelog, guardrails for LLM-written code: see `repo-harness`.

## Toolchain versioning

- Pin a minimum `go` version in `go.mod` and let `GOTOOLCHAIN` (automatic since Go 1.21) fetch the matching toolchain for contributors — don't make people manually install the right compiler version.
- Track dev tools as **tool directives in `go.mod`** (Go 1.24+): `go get -tool golang.org/x/vuln/cmd/govulncheck`. Replaces the old blank-imports-in-`tools.go` workaround — migrate if a codebase still has one.
- Pin to the team's actual minimum supported version; treat newer language features as available once you raise that floor, not before.

## Build / lint / format — justfile

`just` is the automation surface (same as the Python and shell repos): one command, same local/CI behavior. Baseline:

```just
default:
    @just --list --unsorted

# go build stamps the version from the git tag; see "Version stamping"
build:
    go build ./...

install:
    go install ./...

test *ARGS:
    go test -race ./... {{ARGS}}

# Each -diff flag exits 1 on drift, so lint gates format, modernization, and go.mod
lint:
    golangci-lint run
    golangci-lint fmt --diff
    go fix -diff ./...
    go mod tidy -diff

fmt:
    golangci-lint fmt
    go fix ./...

tidy:
    go mod tidy

# Fails if downloaded modules differ from go.sum hashes
verify:
    go mod verify

vuln:
    govulncheck ./...

# Done-gate for humans, agents, and CI
check: verify lint test vuln
```

- `go fix` (Go 1.26+) applies modernizers: `interface{}` → `any`, redundant loop-variable copies, `min`/`max`, range-over-int. LLMs often write the old idioms, so the `-diff` gate catches them. Run `go tool fix help` to list the analyzers. Do not also enable golangci-lint's `modernize` linter, because it duplicates `go fix`.
- `go mod tidy -diff` checks every build tag, OS, and arch. Plain `go mod tidy` in CI rewrites files and hides drift.

- Once you're actually shipping cross-platform release artifacts, add `package`/`package-all` recipes that cross-compile per `GOOS`/`GOARCH` and bundle any vendored third-party binaries the tool needs — not needed for an internal-only build.
- A `smoke` recipe (wired into `check`) that runs the *compiled* binary against a small integration harness (see "Testing") catches classes of bug unit tests structurally can't.
- **Version stamping** (Go 1.24+): `go build` in a git checkout sets the main module version from the VCS tag. Examples: `v1.2.3`, `v1.2.3+dirty`, or a pseudo-version after the tag. Read it with `debug.ReadBuildInfo()` and `bi.Main.Version`.
  - `go run` and builds without `.git` report `(devel)`. A Docker build that excludes `.git` is one such case. For those builds only, pass `-ldflags "-X main.version=..."`.
  - Let the ldflag override the build info, so one function covers both cases:

    ```go
    // version is set by -ldflags "-X main.version=..." only when the build has no .git.
    var version string

    func buildVersion() string {
        if version != "" {
            return version
        }
        if bi, ok := debug.ReadBuildInfo(); ok {
            return bi.Main.Version
        }
        return "(devel)"
    }
    ```

  - Run `go version -m <binary>` to inspect what got stamped: module version, deps, `vcs.revision`, `vcs.modified`, `CGO_ENABLED`, `GOOS`/`GOARCH`.

## The lint/vuln tool landscape

Go linting is one aggregator plus a few specialists:

- **`golangci-lint`** — standard aggregator. It runs `go vet`, `staticcheck` (v2 folds in `gosimple`/`unused`), `ineffassign`, `errcheck`, `revive`, `gosec`, and more in parallel with caching. Baseline `.golangci.yml`:

  ```yaml
  version: "2"
  linters:
    enable:
      - errcheck
      - govet
      - ineffassign
      - revive
      - staticcheck   # includes the old gosimple/unused checks in golangci-lint v2
      - gosec
  formatters:
    enable:
      - gofumpt
      - goimports
  ```

- **`staticcheck`** — the gold standard of Go static analysis on its own; `golangci-lint` bundles it, so you rarely run it standalone.
- **`gosec`** — security-focused: SQL/command injection, weak crypto, path traversal. Bundled by `golangci-lint`; run standalone only if you want it gating something `golangci-lint` isn't covering yet.
- **`errcheck`** / **`errorlint`** / **`nilerr`** — verify every returned error is actually checked, and checked correctly (no swallowed errors, no `errors.Is`/`errors.As` misuse). All bundleable via `golangci-lint`.
- **`revive`** — a faster, more configurable replacement for the deprecated `golint`.
- **`gofumpt`** — a stricter superset of `gofmt` (same output style, more opinionated on things plain `gofmt` leaves alone). Run it via `golangci-lint fmt` (the `formatters:` block above) so lint and format share one config.
- **Stricter opt-ins** for code an agent wrote or a library others import:
  - `staticcheck` all checks: set `linters.settings.staticcheck.checks: ["all", "-ST1000"]` in `.golangci.yml`.
  - `wrapcheck` (golangci-lint): every error from another package gets wrapped with context.
  - `deadcode -test ./...` (`golang.org/x/tools/cmd/deadcode`, not in golangci-lint): whole-program reachability from `main`. It finds code that `unused` misses, such as orphaned exported funcs. Use `-whylive=pkg.Func` to explain why a function is still reachable.
  - `nilaway ./...` (`go.uber.org/nilaway/cmd/nilaway`, not built into golangci-lint): finds possible nil dereferences across functions. Add `-exclude-test-files`. It reports false positives, so run it periodically, not in `check`.
  - Track `deadcode` and `nilaway` as `go get -tool` dependencies and run them with `go tool <name>`.
- **`govulncheck`** — the official Go team's vulnerability scanner (`go install golang.org/x/vuln/cmd/govulncheck@latest`, or track it as a Go 1.24+ tool dependency in `go.mod`). Unlike the linters above, this checks your actual call graph against the Go vulnerability database — it flags a vulnerable function only if your code path can actually reach it, which cuts a lot of the noise generic dependency-CVE scanners produce. Run it in CI at minimum; `just vuln` locally before a release.

## API lookup — never guess

Before you call a package API you are unsure of, read the real signature:

- `go doc pkg.Symbol` prints the signature and doc. `go doc -src pkg.Func` prints the source. `go doc -all pkg` prints the whole package.
- For third-party packages, `go doc` reads the version that `go.mod` pins. Run it inside the module after `go get`.
- `gopls mcp -instructions` prints usage guidance for the gopls MCP server, which is experimental. Use it to give an agent workspace symbol search, references, and diagnostics.

## prek (pre-commit) automation

Point pre-commit at the justfile; do not redeclare `lint`/`fmt` twice.

```yaml
repos:
  - repo: https://github.com/pre-commit/pre-commit-hooks
    rev: v6.0.0
    hooks:
      - id: check-added-large-files
      - id: check-yaml
      - id: check-merge-conflict
      - id: end-of-file-fixer
      - id: trailing-whitespace

  - repo: local
    hooks:
      - id: go-fmt
        name: go fmt
        entry: just fmt
        language: system
        pass_filenames: false
        types: [go]
      - id: go-lint
        name: go lint
        entry: just lint
        language: system
        pass_filenames: false
        types: [go]
      - id: go-mod-tidy
        name: go mod tidy
        entry: just tidy
        language: system
        pass_filenames: false
        files: 'go\.(mod|sum)$'

  # + auxiliary hooks (rumdl, prettier, hadolint, gitleaks, actionlint, zizmor): copy the block from `repo-harness`
```

Pinned `rev`s rot — run `prek autoupdate` periodically (or after copying this template) rather than hand-tracking versions. Keep `go test ./...` and `govulncheck` out of the commit hook if they're slow (fuzz/integration tests, a network call to the vuln database) — run them in CI or a pre-push hook instead, so commits stay fast.

## CLI + config — cobra, viper, pflag

- **stdlib `flag` first** for a single-command tool. Reach for cobra/viper only once there are subcommands *and* layered config (flag > env > file).
- **`cobra`** for the command tree (`rootCmd`, subcommands via `AddCommand`), **`pflag`** for POSIX/GNU-style flags (cobra uses it under the hood), **`viper`** to resolve config from flags/env vars/config files with one precedence order instead of hand-rolling it.
- Standard viper wiring — env vars override config file, flags override both:

  ```go
  viper.SetEnvPrefix("MYTOOL")
  viper.AutomaticEnv()
  viper.BindPFlag("env", rootCmd.PersistentFlags().Lookup("env"))
  ```

- The CLI-UX rules in `shell-guidelines` (env-vars-vs-flags, TTY-aware output, JSON error envelope, exit-code contract, confirmation only on a TTY — all from clig.dev) apply the same way here — cobra/viper give you the flag/env plumbing, you still own the contract. For TTY detection use **`github.com/mattn/go-isatty`** (`isatty.IsTerminal(os.Stdout.Fd())`) — a small, direct, purpose-built dependency, rather than pulling in `golang.org/x/term` just for the terminal check.

## TUI — charmbracelet

Only when the tool genuinely needs interactive UI (pickers, live status, full-screen views) — plain stdout plus `fzf` covers most CLIs. Then use Charm instead of hand-rolled ANSI:

- **`bubbletea`** — Elm-architecture TUI framework (`Model`/`Update`/`View`), the base for anything interactive.
- **`bubbles`** — ready-made components (list, table, spinner, text input) so you're not rebuilding a list widget from scratch.
- **`lipgloss`** — styling/layout (borders, padding, color) for terminal output, TUI or not.
- **`muesli/reflow`** — text wrapping/word-wrap for terminal-width-aware output.
- **`huh`** — charm's form/prompt library, for multi-field interactive prompts without hand-rolling a `bubbles.textinput` flow.
- **`glamour`** — markdown rendering to a terminal (this is what the `glow` CLI mentioned in `shell-guidelines` is built on — reach for `glamour` directly when a Go program itself needs to render markdown, not just shell out to `glow`).
- **`gum`** — charm's shell-callable TUI helper, for adding a picker/spinner/confirm to a *shell script* without writing Go (the `fzf` recommendation in `shell-guidelines` covers the same job for the interactive-picker case specifically).

## Database — pgx

- **`jackc/pgx/v5`** for Postgres, used directly (not wrapped in `database/sql`) to get pgx's native type mapping and better performance — only drop to the `database/sql` compatibility shim if something in the stack specifically needs a `sql.DB`. Use `pgxpool` for connection pooling in anything long-running.

## Embedded storage — sqlite

- **`modernc.org/sqlite`**, not `mattn/go-sqlite3`, when static/cross-compiled builds matter. `mattn/go-sqlite3` requires cgo and breaks `CGO_ENABLED=0`; `modernc.org/sqlite` is pure Go with the same `database/sql` driver shape.
- Good use case: local cache/state for a CLI tool or single-instance service, not a shared multi-writer store — that's still Postgres's job.

## Testing — more than unit tests

- stdlib `testing` plus `github.com/google/go-cmp/cmp` for diffs is enough; add **`testify`** (`assert`/`require`) only if the codebase already uses it. Hand-written fakes over mock frameworks.
- **Table-driven tests** are the idiomatic default for anything with more than one input case — a `[]struct{ name string; in ...; want ... }` slice looped with `t.Run(tt.name, ...)`, not N copy-pasted test functions.
- **Fuzz, property, and benchmark tests**: see "Fuzzing and property tests" and "Benchmarks and profiling" below.
- **Smoke/integration harnesses beyond `go test`** for end-to-end checks against the actual built binary — a small program (or `go test` in a separate build-tagged package) that runs the compiled binary and asserts on its real output/exit codes. Wire this into the justfile's `smoke`/`check` recipes so it's part of the routine, not a manual step someone forgets.
- Don't rely on unit tests alone for anything that parses external input, has a performance budget, or is distributed as a binary someone else runs — pick the test type that actually exercises the risk.

Test flags that agents often misuse:

- `go test -run='^TestFoo$/^case_name$' ./pkg` runs one subtest. `-run` takes a regex per `/`-separated level, and spaces in subtest names become `_`.
- `-count=1` bypasses the test cache. Use it when a test reads files, env vars, or network state that the cache does not track.
- `-failfast` stops after the first failure, but only inside each package.
- `-race -count=50 -run='^TestFlaky$'` hunts a flaky or racy test. Never mark a flaky test as skipped without a reproduction.
- Coverage: `-coverprofile=cover.out`, then `go tool cover -func=cover.out` for a per-function table or `-html=cover.out` for a browser view. Use coverage to find untested branches, not as a target number.

## Fuzzing and property tests

Use both for code that parses untrusted or structured input, such as parsers, config loaders, and encoders. Fuzzing finds crashes. Property tests check invariants.

- **Native fuzz** (Go 1.18+): `func FuzzXxx(f *testing.F)`, seeds via `f.Add(...)`, body via `f.Fuzz(func(t *testing.T, in string) {...})`.
  - `go test ./...` runs only the seeds, so fuzz targets act as regression tests in `check`.
  - `go test -fuzz=^FuzzXxx$ -fuzztime=30s ./pkg/parser` fuzzes one target in one package. It rejects `./...` and more than one matching target.
  - A failing input goes to `testdata/fuzz/FuzzXxx/<hash>`. Commit it so it becomes a permanent seed. Re-run it with `go test -run=FuzzXxx/<hash>`.
  - Keep long fuzz runs out of `check`. Run them in a `fuzz` recipe or nightly CI.
- **Property tests** with `pgregory.net/rapid`: generate typed inputs and assert an invariant. Rapid shrinks a failure to a minimal case.

  ```go
  func TestRoundTrip(t *testing.T) {
      rapid.Check(t, func(t *rapid.T) {
          in := rapid.String().Draw(t, "in")
          if got := Decode(Encode(in)); got != in {
              t.Fatalf("round trip: got %q, want %q", got, in)
          }
      })
  }
  ```

- Good properties: round trip (`Decode(Encode(x)) == x`), idempotence (`f(f(x)) == f(x)`), equivalence to a slow reference implementation, and "never panics".
- `rapid.MakeFuzz` turns a property into a native fuzz target: `f.Fuzz(rapid.MakeFuzz(func(t *rapid.T) {...}))`. Use it to get typed generators and coverage-guided fuzzing from one test.

## Benchmarks and profiling

Benchmark only code with a real performance budget. Measure before you optimize, and compare with statistics, not one run.

- Write the loop with `for b.Loop() { ... }` (Go 1.24+). It replaces `for i := 0; i < b.N; i++`, keeps setup out of the timing, and stops the compiler from removing the measured call.
- Run only benchmarks: `go test -run=^$ -bench=^BenchmarkFoo$ -benchmem ./pkg`. `-benchmem` reports allocations per operation.
- Compare with `benchstat` (`golang.org/x/perf/cmd/benchstat`, track it as a tool dependency):

  ```sh
  go test -run=^$ -bench=. -benchmem -count=10 ./pkg > before.txt
  # change code
  go test -run=^$ -bench=. -benchmem -count=10 ./pkg > after.txt
  go tool benchstat before.txt after.txt
  ```

  Use `-count=10` or more, because benchstat needs samples to report significance. Treat a `~` (no significant change) result as no change.
- Profile from a benchmark: add `-cpuprofile=cpu.out` or `-memprofile=mem.out`, plus `-blockprofile` or `-mutexprofile` for contention. Add `-o=/tmp/pkg.test`, or the test binary stays in the working directory.
- Read a profile with `go tool pprof -http=:5000 cpu.out`, which opens a flame graph, top, and source views.
- Profile a running service: import `net/http/pprof` on an internal-only listener, then run `go tool pprof -http=:5000 http://localhost:6060/debug/pprof/profile?seconds=30`. Never expose `/debug/pprof` publicly.
- Trace scheduler, GC, and goroutine latency with `-trace=trace.out` and `go tool trace trace.out`. Use a trace when a CPU profile looks idle but latency is high.
- **PGO**: put a representative production CPU profile at `default.pgo` in the main package directory. `go build` then uses it automatically, which typically gives a few percent of CPU.
- Use `hyperfine` for whole-binary timing. Use Go benchmarks for function-level timing.

## Testing LLM-generated code

Why and when: `repo-harness`. Go tools:

- golden files: `testdata/*.golden` compared with `go-cmp` (or `goldie`)
- property-based: `pgregory.net/rapid`
- fuzzing: native `go test -fuzz`
- mutation: `gremlins` (periodic, slow)
- e2e: run the compiled binary via `os/exec`, not internal functions

## Docs folder

- `docs/*.md` for architecture and design docs, next to the code they document. Update these when the design changes; don't let them fossilize as the code moves on.

## Sample Dockerfile (multi-stage, static binary)

```dockerfile
FROM golang:1.26 AS builder
WORKDIR /app
COPY go.mod go.sum ./
RUN go mod download
COPY . .
ARG VERSION=dev
RUN CGO_ENABLED=0 GOOS=linux go build -ldflags="-s -w -X main.version=${VERSION}" -o /out/myproject ./cmd/myproject

FROM gcr.io/distroless/static-debian12
COPY --from=builder /out/myproject /myproject
USER nonroot:nonroot
ENTRYPOINT ["/myproject"]
```

- Keep `.git` out of the build context with `.dockerignore`, and pass the version in: `docker build --build-arg VERSION="$(git describe --tags --always --dirty)" .`.
- `CGO_ENABLED=0` gives a fully static binary — this is exactly why `modernc.org/sqlite` (cgo-free) matters if the program touches sqlite; `mattn/go-sqlite3` would break this build.
- `distroless/static` over `scratch` when the binary makes outbound HTTPS calls — it ships CA certs and `/etc/passwd` (for the `nonroot` user); `scratch` has neither. Use `scratch` only for binaries that need nothing else.
- Copying dependency files (`go.mod`/`go.sum`) before the rest of the source is the same caching trick as the Python Dockerfile in `python-guidelines` — `go mod download` only reruns when dependencies actually change.
- Same 12-factor disposability/parity principles apply: static Go binaries in minimal images start fast and carry no leftover state.
