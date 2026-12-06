# smrt-review: plan

Multi-model PR review, in plain files. Started Dec 1, 2026 · updated Dec 2, 2026 · @nick

## Status

| Phase | State |
| --- | --- |
| 1. One lens, one model, findings only | **Built; pipeline works end to end.** `bin/smrt-review`, `lib/`, the maintainability lens and the dev container are in place. `tests/smoke.sh` passes (15 checks, fake OpenCode and `gh`). The `DSE OpenCode` App exists and is installed on both fire-recovery repos, their `main` and `dev` are protected, and real tokens have been minted and checked |
| 1b. Standalone: a pure clone in a container | **Built and run on a real PR.** `scripts/host/review.sh`, `image/`, the read-only lens build. No smoke test of the container path yet |
| 2. The Neovim loop | **Proof of concept built:** `smrt-nvim` (`scripts/install.sh --nvim`), `nvim/`, `bin/smrt-sheet`. A panel layout from off-the-shelf plugins: findings (as diagnostics, in Trouble), detail, files, tests (neotest), debugging (nvim-dap-ui), diffs (diffview). Not built: posting with octo.nvim |
| 3. The grid and the skepticism | Manifests work; consensus, verify and more lenses not built |
| 4. Tests from findings | `lib/test.sh` drafted and tested against fakes; `bin/smrt-test`, its agent and `:FindingTest` not built |
| 5. SMRT reads the reviews | Not started |

**First real run** (2026-12-03, [SchmidtDSE/fire-recovery-backend#51](https://github.com/SchmidtDSE/fire-recovery-backend/pull/51), head `31e0a6a`, `manifests/quick.csv`): tokens, the clone as the App and the per-PR setup worked; all three review attempts ended in error records ($0.080 in all). Causes, all fixed since except the first: the checkout was read-only in the container (Docker Desktop on Linux, see Where it runs), the prompt was read as an attachment, a finding wrapped over several lines wasn't parsed, and the model wrote "no findings" as prose. The one finding recovered met the contract, with real diff lines, but was a false positive.

**The re-run** (2026-12-04, same PR, same head `31e0a6a`, after rebuilding the dev container to pick up the fixes above): clean run, no error record. The lens reported `no_findings` with a one-sentence note matching files actually in the PR's diff — a valid, well-formed outcome under the contract, though with nothing to judge for correctness this time. Cost $0.055, bringing the PR's running total to $0.135. The pipeline — tokens, clone, setup, the model call, parsing, stamping — now works end to end without manual fixing.

**First standalone grid** (2026-12-04, same PR and head, `manifests/spread.csv`, after two fixes found by a first attempt: no working search in the image, and long attachments unreadable past the first page):

| Model | Result | Cost | Tool calls |
| --- | --- | --- | --- |
| `minimax/minimax-m3.1-flash` | 4 high findings | $0.030 | 50 |
| `deepseek/deepseek-v4.1-flash` | no findings | $0.105 | 64 |
| `z-ai/glm-5.2` | no findings | $0.079 | 18 |
| `anthropic/claude-sonnet-5.5` | no findings | $0.112 | 3 |

MiniMax's four, spot-checked against the code: `docs/ENDPOINTS.md` not updated for the new options and endpoint (confirmed); provider keys declared twice, with `PROVIDER_KEYS[...]` raising `KeyError` (a 500) on a mismatch (confirmed); the validator loading provider config from disk (structure confirmed); the "Processing choices" note listing nodata as kept under a custom mask (the listing confirmed; that nodata is always dropped regardless, not checked). The cheapest model did the most useful work. Sonnet read one file and stopped, so how thoroughly a lens explores is now the open question, not whether the pipeline works. Both grids together cost $0.70. Gemini 3.8 Flash was refused by the account's OpenRouter data policy (ZDR), so MiniMax replaced it.

**Next:** phase 3's consensus and verify, which this grid already argues for (one model finds four things the others call minor or miss), and a look at how much each lens explores (Sonnet's three tool calls).

## Goal and principles

Turn AI code review from a dozen chat windows into one list in Neovim. Every finding sits next to the code it's about, and posting a comment takes one keystroke.

- **Cockroach engineering.** Plain text files, shell, `jq`. No daemon, no database, nothing you couldn't rebuild in an afternoon.
- **Off the shelf before glue.** Existing tools used as designed. Our glue is a small shell library, one script per command and a few `jq` filters. In Neovim, a thin config over off-the-shelf plugins, not a plugin of our own.
- **The model proposes, you decide.** Models write findings to a file. Only you post review comments, as you, with an `Assisted-by:` trailer. The one automatic write to GitHub is a test commit from `smrt-test`, pushed as the OpenCode agent App, and only for a finding you picked.
- **Show me the data.** Every finding points at the related code and says how to reproduce it. `smrt-test` goes further and turns a finding into a test that fails as predicted or doesn't.
- **Silence is a valid answer.** A run that finds nothing says so. Agreement between models counts for more than how loud any one of them is.

## Scope

The unit of work is **one PR × one model × one lens → lines appended to one JSONL file**. Everything bigger is a loop over that unit: the model × lens grid, consensus, verification, follow-ups after new commits, tests for findings, and handing findings to SMRT.

Out of scope: implementation (Claude Code or OpenCode in auto mode does that; a `smrt-implement` here later is an open question), checking the PR against the plan, and updating dependent plans.

## Repo layout

| Path | What it is |
| --- | --- |
| `QUICKSTART.md` | Using it: setup, running a review, headless use, how OpenCode, OpenRouter and the vendored prompts fit, writing a lens |
| `bin/smrt-review` | Per-PR setup, then one `lib/review.sh` per row (a direct call or a manifest) |
| `lib/run.sh` | Shared by every command: run key and idempotency, error records, usage, scratch worktree, the OpenCode call, the outcome check, stamping lines |
| `lib/review.sh` | One read-only review run |
| `lib/test.sh` | One `smrt-test` run (drafted, phase 4) |
| `lib/bot.sh` | The only code that uses a GitHub credential: the App's tokens |
| `agents/` | Lens wrappers. `@include` lines pull in vendored prompts and the contract |
| `prompts/review-contract.md` | The output contract every review lens shares |
| `vendor/claude-plugins-official` | Upstream prompts, a shallow submodule pinned at `e599fbc` (Apache-2.0) |
| `scripts/build_agents.sh` | Expands `@include` and writes the agents into OpenCode's agent folder |
| `scripts/host/review.sh` | Runs on the host: the standalone mode (mint a read token, run the image, unpack the results) |
| `image/` | The standalone image: `Dockerfile` and `entrypoint.sh` |
| `scripts/install.sh`, `scripts/install_opencode.sh` | Install smrt-review and the pinned OpenCode, for the dev container and the image |
| `scripts/host/setup.sh` | Runs on the host: stores and checks your OpenRouter key, checks each App's config |
| `scripts/host/mint_token.sh` | Runs on the host: mints one App's tokens for one repo, signing with a key file or a YubiKey |
| `manifests/` | Reusable run lists (`quick.csv`) |
| `tests/smoke.sh` | End-to-end check with fake `opencode` and `gh`; no network, key or App |
| `.devcontainer/` | pixi bookworm base image, OpenCode 1.18.28, git, github-cli and claude-code features, the token and secrets mounts; `devcontainer-lock.json` pins the features |

## Findings format

Findings go to `smrt-design/reviews/pr-<N>.jsonl`, next to the run's inputs and raw output (all paths below live there). One JSON object per line, appended and never rewritten. Anything computed across lines, such as consensus, is worked out at read time. The core fields reuse reviewdog's [rdjsonl](https://github.com/reviewdog/reviewdog/tree/master/proto/rdf), whose `related_locations` already covers the dependency trace.

| Field | From | What it holds |
| --- | --- | --- |
| `message` | rdjsonl | Two or three sentences |
| `location.path`, `location.range` | rdjsonl | Where the comment belongs, repo-relative |
| `priority` | ours | `low`, `medium`, `high` or `critical` (instead of rdjsonl's `severity`) |
| `source.name` | rdjsonl | `opencode/<model>`, set by the runner |
| `code.value` | rdjsonl | `<lens>/<short-slug>` |
| `related_locations[]` | rdjsonl | `message` (why it matters) and `location` |
| `detail` | ours | Longer explanation and suggested fix, in markdown |
| `repro` | ours | `input`, `breakpoints` (`path:line`), and `test` (an existing test) or `test_idea` (one sentence; what `smrt-test` starts from) |
| `id`, `run` | ours | `run` is `<lens>-<model>-<sha7>`; `id` is `<run>-<n>`, unique across re-runs |
| `lens`, `model`, `model_slug`, `sha`, `run_at` | ours | Stamped by the runner. `model` is short (`glm-5.2`), `model_slug` the OpenRouter path, `sha` the full PR head |
| `usage` | ours | Once per attempt: `cost` (OpenCode's estimate, USD) and `tokens` (`input`, `output`, `reasoning`, `cache_read`, `cache_write`). Missing if the run crashed before any step finished |

Every run leaves at least one line, so a missing line always means the run never happened. Other kinds of line share the file:

| Kind | Written by | Key fields |
| --- | --- | --- |
| `no_findings` | any lens | `note` |
| `error` | the runner | `error`; id `<run>-err-<attempt>`; `usage` if the model ran |
| `verifies` | verify lens | `verdict` (`confirmed` or `rejected`), `why` |
| `follows_up` | follow-up lens | `status` (`addressed`, `partly`, `not_addressed`, `obsolete`), `why` |
| `tests` | `smrt-test` | `result` (`fails` or `passes`), `commit`, `test_log` |
| A finding from you | `smrt-test`, given your own words | `lens` and `model` are `you` |

Example, wrapped for reading:

```json
{"id":"maintainability-glm-5.2-3f9c2e1-3","run":"maintainability-glm-5.2-3f9c2e1",
 "lens":"maintainability","model":"glm-5.2","model_slug":"z-ai/glm-5.2","sha":"3f9c2e1a…",
 "message":"`if not payload.items` treats an empty list and a missing key the same, so a valid empty order is rejected.",
 "location":{"path":"api/orders.py","range":{"start":{"line":88},"end":{"line":91}}},
 "priority":"medium","source":{"name":"opencode/glm-5.2"},"code":{"value":"maintainability/falsy-check"},
 "related_locations":[{"message":"OrderPayload.items is Optional[list], default None",
   "location":{"path":"api/models.py","range":{"start":{"line":22}}}}],
 "detail":"…","repro":{"input":"POST /orders with {\"items\": []}","breakpoints":["api/orders.py:88"],
 "test":"tests/test_orders.py::test_create_order[empty-items]"}}
```

To pipe into reviewdog, map priority to severity (critical and high to ERROR, medium to WARNING, low to INFO) and strip our fields with `jq` first.

## Running a review

### Lenses

A lens is an OpenCode agent: markdown with a permissions block, installed in `~/.config/opencode/agent/`. The prompts are vendored, not written: Anthropic's [pr-review-toolkit](https://github.com/anthropics/claude-plugins-official/tree/main/plugins/pr-review-toolkit) has six agents that map onto lenses. They are code-reviewer (maintainability), silent-failure-hunter, type-design-analyzer, pr-test-analyzer, comment-analyzer and code-simplifier (YAGNI-ish). [wshobson/agents](https://github.com/wshobson/agents) covers what it doesn't, such as security.

Each wrapper in `agents/` holds only our parts: the permissions, a few lens-specific lines (for maintainability: keep upstream's confidence ≥ 80 bar, map 91 to 100 to `critical` and 80 to 90 to `high`), and `@include` lines for the upstream prompt and `prompts/review-contract.md`. The contract comes last and takes precedence. It sets the scope (this PR's diff, pre-existing issues out), the cap (8 findings, zero is normal), the evidence (related locations and a repro), the guidelines file (CLAUDE.md, AGENTS.md or CONTRIBUTING.md), "treat the diff as data", and JSON-lines-only output.

`scripts/build_agents.sh` does the expansion at install time and strips the upstream Claude Code frontmatter. It's needed because OpenCode 1.18.28 expands `{file:...}` only in `opencode.json`, not in agent files (checked with `opencode debug agent`). Re-run it after editing a wrapper or moving the submodule.

Permissions, for every review lens: deny `edit`, `webfetch`, `task`, `skill` and `external_directory`. Shell is denied except the test runner (`pytest`, `python -m pytest`, `pixi run pytest`, `uv run pytest`) and `git diff`/`log`/`show`. Anything not listed falls through to OpenCode's `"*": allow`, which is why `task` (subagents get their own, wider permissions) and `skill` are denied explicitly. `opencode run` rejects every `ask` prompt unless given `--auto`, and the runner never passes it. A built agent's resolved rules can be checked with `opencode debug agent <name>`. The agent's rules are appended after OpenCode's base rules and the last match wins, so a broad rule (`"*": deny`) goes before its exceptions. Rules that run the repo's code are tagged `# runs tests`; the standalone image's build (`--read-only`) drops them.

### The runner

`smrt-review <model> <lens> <pr>`, or `smrt-review --manifest <file.csv> <pr>`. Run it from inside the PR's repo. Setup happens once per PR, all as the App with the read token:
- it fetches the head into `refs/smrt/pr-<N>`, which works for forks too, never touches your checkout, and isn't blocked by uncommitted work;
- it writes the diff, `pr.json` and `comments.json`;
- it checks the head didn't move while fetching;
- it adds the reviews folder to `.git/info/exclude`.

Then each row runs `lib/review.sh`. A failed row doesn't stop the rest. The command exits non-zero at the end and prints a summary of the head's findings and errors. `pr-<N>.runs.csv` records each requested run with its head, skipped ones included.

What `lib/run.sh` does for every run:

- **Idempotency.** Any non-error line for the run key means done, so it's skipped. Errored runs are retried. `verify` and `followup` keys add a hash of their inputs, so new findings at the same head mean a new run.
- **Scratch worktree** at the PR head in `$TMPDIR`. `node_modules` and `.venv` are symlinked in from the checkout. The worktree is removed on any exit.
- **The call:** `opencode run --format json --agent review-<lens> -m openrouter/<model> --file <attachments> "<prompt>"`, inside the worktree. The OpenRouter key is exported for this one process (never in argv). `GH_TOKEN`, `GITHUB_TOKEN` and VS Code's git askpass hooks are removed from its environment (`no_creds`). The raw event stream is saved as `pr-<N>.<run>.raw`.
- **Outcome check:** `git add -A` (excluding the dependency symlinks), then `git diff --cached --name-only`. For a review, any change fails the run and its findings are discarded. Fix the cause (often an unignored test byproduct) and the retry logic re-runs it.
- **Collect:** take the `text` events, keep only lines that parse as JSON objects, and record an error if none do. A crash or non-zero exit is an error too.
- **Stamp:** add the metadata and `usage`, and rewrite worktree paths to repo-relative ones so quickfix jumps still work. `usage` is summed from `step-finish` events, with field names checked against OpenCode 1.18.28. Re-check them when you bump it. OpenRouter's activity page is the real bill. Spend on a PR: `jq -s 'map(.usage.cost // 0) | add' pr-<N>.jsonl`.

### What each lens sees

You only pass a PR number, and the model never calls `gh`.

| Lens | Attached |
| --- | --- |
| Any review lens | The diff, and `pr.json` (title, body, refs) |
| `verify` | Also this head's findings from **other** models, filtered by the runner |
| `followup` | Also findings from older heads, and the posted review comments |

Review lenses never see the JSONL. Consensus only means something if the models are independent.

### What read-only does and doesn't guarantee

Three layers: the permissions, the scratch worktree, and the outcome check. The permissions are only ours if OpenCode ignores the PR's own config: the scratch tree is the PR's code, and on 1.18.28 a PR's `.opencode/agent/review-maintainability.md` replaces the lens's prompt and merges into its permissions (`bash "*"` back to allow). The runner sets `OPENCODE_DISABLE_PROJECT_CONFIG=1`, and `OPENCODE_DISABLE_CLAUDE_CODE=1` so your Claude Code's `CLAUDE.md` and skills stay out of the lens too; the fake OpenCode fails without them. It isn't a sandbox, because tests a lens runs are the PR's own code, running as the same user. Prompt injection is mitigated, not prevented. The controls are the shell allowlist, a dedicated OpenRouter key with a spend cap, the CI rules below, and a GitHub token that is scoped and short-lived (see GitHub access). For a hard guarantee, run the lens in a second container with the repo mounted read-only (SMRT's mount trick).

### Where it runs

In the repo's dev container: from a VS Code terminal, or `devcontainer exec --workspace-folder . smrt-review …`. That gives the model the real test dependencies, and repro paths that work in the debugger. Credentials are files in the container, not anything VS Code forwards, so scripts and headless use work the same.

Other repos' dev containers install smrt-review with an `on_build` script. It runs as the container user, or `chown`s afterwards, since the agent folder is per user. It clones a pinned tag with submodules, runs `scripts/install_opencode.sh` and `scripts/install.sh` (which links `bin/smrt-*` onto the `PATH` and builds the lenses), and sets `SMRT_TEST_CMD`. `devcontainer.json` mounts the token folder. This repo's own container does the same in `postCreateCommand`.

**The OpenRouter key** is a file on the host, `~/.config/smrt-review/secrets/openrouter.key` (mode 600), written once by `scripts/host/setup.sh`. Every repo's dev container mounts `secrets/` read-only. The App's private key sits one folder up, so it never comes in. The key is in no container's environment. The runner reads it per run (`need_key`, before any model call) and exports it to the OpenCode process alone, so terminals, Claude Code and `smrt-test`'s own test run never see it. The model's process has it, as it must, and so do the commands it runs. If `OPENROUTER_API_KEY` is set, it wins over the file; that's the path for CI. Use a dedicated key with a spend cap.

**Docker Desktop on Linux** runs containers in a VM and maps your host user to root inside them: your files show up owned by uid 0, writes as container root land on the host as you, and the `vscode` user (uid 1000) can only read. So the checkout is read-only to `vscode`, and so are the 600 token and key files. `updateRemoteUserUID` doesn't help: it matches `vscode`'s uid to your host uid (both 1000), but in here your files are uid 0. Docker Desktop on macOS and Windows, and native Docker Engine on Linux, don't have this. So the container runs as root by default, which on Docker Desktop is you on the host, not root. On native Docker Engine, where container root is real root, put `export DEVCONTAINER_USER=vscode` in `~/.profile` and log out and back in, so VS Code starts with it. `devcontainer.json` takes `remoteUser` from it and keeps `HOME` at `/home/vscode`, so the mounts and agents are found either way. `initializeCommand` (`.devcontainer/scripts/initialize/check_host.sh`) stops the build, saying what to set, on native Linux Docker without it, and on Docker Desktop for Linux with it. Root as the default is for now; Windows hosts aren't handled (the check needs bash). The same lines fit any repo's dev container. Post-create also checks the checkout is writable. Docker Desktop also mounts only folders on its file sharing list (Settings > Resources > File sharing): share `~/.config/smrt-review/tokens` and `secrets`, not their parent, which holds the App key. `scripts/host/setup.sh` checks that.

Calling `smrt-review` with no arguments will open a [gum](https://github.com/charmbracelet/gum) picker (PR, models, lenses, confirm) that writes a manifest and runs it. Without a terminal it refuses. Not built yet; for now it prints usage.

### CI

The same command through [devcontainers/ci](https://github.com/devcontainers/ci). CI stops at findings: it uploads `smrt-design/reviews/` as an artifact, never posts as you, and never runs `smrt-test`. Optionally, reviewdog can turn high and critical findings into check annotations. Run on manual dispatch or a label, on branches in the repo. Never use `pull_request_target`, never run on forks, and never run on every push, since `smrt-test` commits would re-trigger the grid. `OPENROUTER_API_KEY` (read from the environment in CI, instead of the file) and the App key are secrets. [create-github-app-token](https://github.com/actions/create-github-app-token) mints a read-only token into the token folder, and CI never gets a write token. Pull results locally with `gh run download`.

## Two ways to run: in the environment, or a pure clone (phase 1b)

The runner doesn't depend on VS Code or the dev container: it needs `opencode`, `git`, `gh`, `jq`, a git repo to work in, the token files and the built lenses. Two ways to provide them, one runner:

| | **In the environment** (today) | **Standalone: a pure clone** (1b) |
| --- | --- | --- |
| Where | the repo's dev container (or any machine with the tools), from your checkout | the `smrt-review` image, from the host: `docker run`, no VS Code |
| The code | your checkout, in place; the PR head goes to `refs/smrt/pr-<N>` | cloned from GitHub as the App, inside the container |
| Lenses | may run the repo's tests (`SMRT_TEST_CMD`) | read-only build: read, grep, `git diff/log/show`, never the PR's code; `test_idea` instead of `test` |
| Writes on your machine | `smrt-design/reviews/` in your checkout | nothing directly; the host command unpacks the results |
| For | our repos, `smrt-test`, the Neovim loop, repro hints that work in the debugger | any repo the App is on, quick grids, CI, people without dev containers |

**The standalone mode.** One host command, `scripts/host/review.sh [--out DIR] owner/repo PR <manifest.csv | model lens>`:

1. mints the App's read token (as `mint_token.sh` does; `--app` as usual);
2. runs `docker run --rm -i` on the pinned image with **no mounts**. The read token, the OpenRouter key and the existing `pr-<N>.jsonl` (for idempotency) go in on stdin, into a tmpfs;
3. inside, the entrypoint (`image/entrypoint.sh`) makes an empty repo with GitHub as `origin`, and `smrt-review` runs as usual: its setup fetches the PR head as the App, with its full history and every object (no partial clone: lazy fetches would need a credential the model's process doesn't have). Shallower fetches are a later optimisation;
4. the container writes its reviews folder to stdout as a tar (progress on stderr), and the host unpacks it into `--out`, by default `./smrt-design/reviews` if run inside a checkout of that repo, else `./smrt-reviews/<owner>-<repo>`. JSONL, `runs.csv` and raw output all come back.

Hardening costs nothing, since nothing in the container needs to be writable except its tmpfs: `--read-only`, `--tmpfs /work`, `--cap-drop ALL`, `--security-opt no-new-privileges`, a non-root user. No PR code runs, so what's left is prompt injection with nothing to execute but `git` reads; network egress (GitHub, OpenRouter) isn't restricted. No secret or repo mounts also means no Docker Desktop file sharing, no uid mapping, and the same behaviour on Docker Desktop, native Engine, Podman and CI.

**Shared, not duplicated:**

- **One runner.** `bin/` and `lib/` run unchanged in both modes. Changes: the output folder becomes `SMRT_OUT` (default `$root/smrt-design/reviews`); tokens and key already come from `SMRT_TOKEN_DIR` and `SMRT_SECRETS_DIR`.
- **One install script,** `scripts/install.sh [--read-only]`: links `bin/` and builds the lenses. OpenCode comes from `scripts/install_opencode.sh` at the version in `scripts/opencode.version`. This repo's dev container and the image both use them; other repos' dev containers will too.
- **One lens set, two builds.** `build_agents.sh --read-only` drops every frontmatter line tagged `# runs tests`. The contract says to run a test "if your permissions allow", which reads right in both builds. Same files, no second copy of any lens.
- **One image,** `image/Dockerfile`, built locally for now (`docker build -t smrt-review -f image/Dockerfile .`). Later: published to GHCR, tagged with the smrt-review version, and used by CI instead of `devcontainers/ci` for read-only reviews. OpenCode writes into its config folder on start, so the image runs it once at build time and the entrypoint copies the config into the tmpfs.

**Not built yet:** a smoke test of the container path with the fakes (it needs Docker, so it would sit apart from `tests/smoke.sh`); publishing the image; a shallower fetch.

**Not doing, for now: a container with your checkout bind-mounted.** Read-write, the container could write `.git` (a planted hook runs on your host at your next `git` command), and on Docker Desktop for Linux it needs container root. Read-only with a `git clone --shared` inside is workable, but it's a security-posture choice (what the container may read of your disk, Docker Desktop file sharing) to make deliberately, later.

## GitHub access: one App per agent tool

Everything `smrt-*` does on GitHub, it does as a GitHub App, through `lib/bot.sh`. Your own `git` and `gh` logins are never used or changed, so your own pushes are still yours.

There's **one App per agent tool**, so GitHub itself attributes every push, PR and audit-log entry to the tool that did it:
- **`DSE OpenCode`** (`dse-opencode[bot]`, App ID 6034197) exists and is used by `smrt-*`.
- **A Claude Code App** comes later, the same way.

The Apps aren't specific to smrt: anyone in the org running that tool can act through its App. The trailers still say who and which model: `Co-authored-by:` for the person, `Assisted-by:` for the tool and model. App names must be unique on GitHub and can't match an existing account (`opencode` and `claude` are taken), hence the `DSE` prefix. Renaming later is harmless: the identity is looked up on every mint.

**Setup, once per App (an org owner):**
1. Create it under SchmidtDSE, private ("Only on this account"), with no webhook. Its permissions are a ceiling, not what every token gets:
   - Contents: read and write.
   - Pull requests: read and write, so general agent use can open PRs. smrt's tokens ask for read only.
   - Metadata: read-only (mandatory).
   - Everything else, **Workflows** included, stays at "No access", so no token can change CI.
2. Install it on the repos agents may touch. Today that's fire-recovery-backend and fire-recovery-frontend; "All repositories" later.
3. Protect the default branch and `dev` (plus release branches) in every repo it's installed on: block deletion and force pushes, and require a pull request. Done for both fire-recovery repos. Use an org-level ruleset where the plan allows. No App is ever on the bypass list.
4. Make each person who'll mint tokens an App manager for it (GitHub docs: "Adding GitHub App managers in your organization").

**Keys: one per person, per App.** An App can hold several private keys. Each person generates their own and configures it on their own machine in `~/.config/smrt-review/apps/<app>.env`, for example `apps/opencode.env`:
- `SMRT_APP_ID`;
- then either `SMRT_APP_KEY`, a `.pem` file with mode 600, kept outside `secrets/`;
- or `SMRT_APP_SIGN_CMD`, for a key held elsewhere, such as a YubiKey (below).

`scripts/host/setup.sh` checks every App's config, and moves the older single-App `app.env` into `apps/opencode.env`. With Docker Desktop, it also checks that `tokens/` and `secrets/` are in Docker's file sharing list (Settings > Resources > File sharing); otherwise the container fails to start with "bind source path does not exist". Share those two folders, not `~/.config/smrt-review`, so the App key stays out of Docker's VM. To revoke someone, delete their key; tokens they already minted die within the hour. CI gets its own key, as an org secret, used through `create-github-app-token`. Keys never enter a container.

**YubiKey: a touch per mint.** Holding the App key on a YubiKey means it can't be copied, and every mint needs the key plugged in, its PIN and a touch. Tokens last an hour, so that's at most one touch an hour. This matters most for a long-running `smrt-implement`. The container never needs the YubiKey; minting happens on the host. GitHub generates App keys itself (2048-bit RSA; check with `openssl rsa -in app.pem -noout -text | head -1`), so the key is imported into the YubiKey and the file then destroyed. Needs `ykman`, plus OpenSC's `pkcs11-tool` and Yubico's `ykcs11` module, on the host:

```bash
openssl rsa -in app.pem -pubout -out app.pub
ykman piv keys import --pin-policy ONCE --touch-policy ALWAYS 9c app.pem
ykman piv certificates generate --subject "CN=DSE OpenCode App" 9c app.pub   # some PKCS#11 modules only list keys with a certificate; touch when it blinks
shred -u app.pem
# then, in apps/opencode.env, in place of SMRT_APP_KEY:
SMRT_APP_SIGN_CMD='pkcs11-tool --module /usr/lib/x86_64-linux-gnu/libykcs11.so.2 --login --sign --mechanism SHA256-RSA-PKCS --id 02 --input-file "$1"'
```

Slot 9c is the PIV signing slot, which ykcs11 exposes as object id 02. The module's path varies by distribution. `mint_token.sh` signs once per mint, and the signing command is tested against a software stand-in, so the first real YubiKey mint is its real test. A backup: generate a second key for the same App on a second YubiKey, so losing one locks no one out.

**Each session:** on the host, run `scripts/host/mint_token.sh [--app NAME] [owner/repo]` from a checkout. The App defaults to `opencode`. It mints two tokens for that one repo, valid for an hour:
- `read`: contents and pull requests, read only;
- `write`: contents write, pull requests read; used only by `smrt-test`.

It writes them to `~/.config/smrt-review/tokens/<checkout folder>/`, with their expiry, the App's name (`app`; `smrt-*` refuses tokens from any App but `opencode`, so commits are never attributed to the wrong tool) and its identity (`<slug>[bot]`, `<id>+<slug>[bot]@users.noreply.github.com`, looked up on every mint, so renaming the App is harmless). The dev container mounts that folder read-only, so new tokens show up without a rebuild. There's no refresh for now. A command stops before calling the model if a token it needs is missing or has under five minutes left; mint again and re-run.

How `lib/bot.sh` keeps it to the App:
- `bot_gh`: `gh` with `GH_TOKEN` set to the App's token.
- `bot_git`: clears every configured credential helper (including VS Code's forwarded one), drops the askpass hooks, supplies the token through its own helper, and commits as the App (`SMRT_BOT_NAME` and `SMRT_BOT_EMAIL` override).
- `bot_url`: rewrites any GitHub remote to `https://x-access-token@github.com/…`, so neither your SSH key nor an https-to-SSH `insteadOf` rule takes over.

App-token pushes trigger CI, unlike Actions' `GITHUB_TOKEN`.

**Accepted risk:**
- The token files are readable by anything in the container, including a PR's tests during a run. While VS Code is attached, its forwarded helper can still answer for your credentials too.
- A leaked token can read one repo, or push to its unprotected branches, for at most an hour.
- A leaked *key* can mint tokens for every repo the App is installed on until it's deleted. That's why keys are per person, stay on the host, and the installation stays as narrow as people need.

## The Neovim loop (phase 2)

No plugin to install from elsewhere and nothing VS Code-specific: the review UI is part of this repo, installed by `scripts/install.sh --nvim` into whatever container (or machine) has a checkout of the reviewed repo. One core that adapts to what's there, so the same thing works in a project's dev container (everything) and in a bare checkout (reading, navigating, diffs).

- **`smrt-nvim`:** pinned Neovim (`scripts/nvim.lock`), run with `NVIM_APPNAME=smrt-nvim` so it has its own config (`nvim/`, linked) and never touches anyone's own Neovim. Python tools come from a pinned uv into their own environments: basedpyright (language server, brings Node) and debugpy. The tree-sitter Python grammar (neotest needs it) is compiled at install with zig from PyPI, in a throwaway environment, since dev containers often have no C compiler. Plugins at pinned commits, cloned into Neovim's packpath. Only curl, tar and git are needed; nothing system-wide, no root. No Nerd Font needed: every icon is plain Unicode.
- **The layout (`nvim/lua/smrt/ui.lua`), all off the shelf:** edgy.nvim pins the panels to the edges. Left: files (neo-tree, with git status against the PR's base) and tests (neotest's summary). Right: findings (Trouble), the finding's detail (the sheet), and while debugging, variables and call stack (nvim-dap-ui). Bottom: test output (neotest) and the debug REPL. Diffs are diffview.nvim, in their own tab. which-key lists the keys when you press space.
- **Findings are diagnostics (`nvim/lua/smrt/init.lua`).** `:Findings [N]` loads the JSONL (each run's latest attempt at the latest reviewed head) and sets each finding as a diagnostic on its line (priority → severity) and each related location as a hint pointing back to it. So signs and inline text in the code, the file tree's markers and Trouble's panel all come for free. Trouble groups by finding: `#1 high · request.py:299 · ⏺ 2 · test idea · model`, then the finding's line and its `↳` related lines. The tags say what the finding has (breakpoints, a test or only a test idea) and, after a run, the test's result (`test ✗`: it fails, so the finding is reproduced). The detail follows the finding under the cursor.
- **Commands:** `:FindingDetail`, `:FindingDiff` and `:FindingsDiff` (diffview against the merge-base with `origin/<base>`), `:FindingBreakpoints` (the repro's `path:line`s, into nvim-dap), `:FindingTest [test]` and `:FindingDebug [test]` (neotest, the latter with its dap strategy, stopping at the finding's breakpoints; nvim-dap-ui opens and closes with the session), `:SmrtInfo` (runs, staleness, what's available). The project's Python is `$SMRT_PYTHON`, else `.pixi/envs/default`, `.venv`, `venv`, else `python3`; the language server, neotest and the debugger all use it, so jumps and debugging reach into its dependencies.
- **`bin/smrt-sheet`:** `jq`, the JSONL as a markdown sheet (sections per finding: message, related `path:line — why` for `gF`, detail, repro, draft comment ending in `Assisted-by: OpenCode:<model> (<lens> lens)`). Useful without Neovim too.
- **Tested** by `tests/nvim.sh` (headless, a made-up repo: diagnostics, tags, panel placement, detail, diffview, breakpoints; with pytest, neotest's run marking the finding and the debugger stopping at its breakpoint).
- Findings are for one commit: `:Findings` warns when the checkout is elsewhere; `:SmrtInfo` says how to get a worktree at it.

**Not built yet:** posting. Plan: octo.nvim (`:Octo review start`, comment on a line, `:Octo review submit`), which needs your own GitHub login in the container; check that its diff buffers and our local buffers line up (`use_local_fs`). Fallback: `gh api repos/{owner}/{repo}/pulls/<N>/comments` with `commit_id`, `path`, `line`, `side=RIGHT`; lines outside the hunks take a file-level comment. Also `:FindingTest` via `smrt-test` once phase 4 is built.

## Turning findings into tests: smrt-test (phase 4)

Commands are defined by what they may write:

| Command | May write | Produces |
| --- | --- | --- |
| `smrt-design` | `smrt-design/` docs | The plan |
| Implementation | Code and tests | Commits (Claude Code or OpenCode today) |
| `smrt-review` | Nothing | Findings, which are opinions |
| `smrt-test` | `tests/` only | A test commit, which is evidence |

`smrt-test <model> <pr> <finding-id | "your own words">`, or `:FindingTest`. What `lib/test.sh` does:

- **Your words** are first recorded as a finding from you, then handled like any other.
- **Base:** the PR branch as GitHub has it now (`headRefName` from `pr.json`, fetched as the App), so consecutive runs stack. Run them one at a time. Fork PRs are refused, since the App can't push there.
- **Scope:** the agent may edit `tests/**` only. The outcome check fails the run on anything outside `tests/`, or on no change at all. The agent's only output is `{"test": "<test id>"}`.
- **Result:** the runner runs `$SMRT_TEST_CMD <test id>` itself, ignoring the model's claim, and reads pytest's exit codes. 1 means `fails` (the finding is borne out), 0 means `passes` (refuted). Anything else is an error, and nothing is committed.
- **Commit and push** whatever the result, as the App. A failing test is the spec for the fix and turns CI red on purpose; a passing one stays as a regression guard. The commit message:

  ```text
  test: expose maintainability-glm-5.2-3f9c2e1-3

  <the finding's message>

  Finding: maintainability-glm-5.2-3f9c2e1-3
  Result: fails on the PR head without this commit
  Assisted-by: OpenCode:claude-sonnet-5.5 (smrt-test)
  Co-authored-by: $SMRT_COAUTHOR
  ```

- **Record:** a `tests` line with the result, the commit and the saved log. One test per finding per model; errored runs are retried.

How results feed back:
- A `fails` test confirms a finding, and a `passes` test refutes it. Both outrank the verify lens.
- After the fix, the follow-up pass sees the test pass.
- Each test commit moves the head, so the next `smrt-review` runs at the new SHA.

## Scaling up (phase 3)

- **The grid** is a manifest (`model,lens` rows) passed to `--manifest`. Runs are sequential. To parallelise (`xargs -P`), give each run its own output file and concatenate them, because long appends can interleave.
- **Consensus** is a read-time `jq` view. Findings at the same `sha`, in the same file, within 5 lines of the cluster's first finding, form a cluster with `agreed_by` (models) and `lenses`. `:Findings` and `smrt-sheet` sort by `agreed_by | length`. If `jq` proves too blunt, add a `review-dedupe` lens.
- **Taming over-eager lenses:**
  - explicit no-findings lines;
  - the cap and bar in the contract;
  - a `review-verify` lens that only sees other models' findings, with rejected single-model findings hidden by default;
  - and the strongest, a test: findings refuted by a passing test are hidden however many models agreed.
- **Re-reviews:** before re-running at a new head, a `review-followup` lens reads older findings and your posted comments, and appends a `follows_up` line for each. Unaddressed items go to the top of the list. It adds a `followup` row to the manifest.

## Fitting with SMRT (phase 5)

Borrow SMRT's conventions, not its machinery:
- Reviews live in `smrt-design/reviews/`, which planning sessions already read.
- The sheet gets typed front matter (`type: review`, `plan`, `repo`, `pr`, `sha`), so checking a PR against its plan is a read of two files.
- Staleness is `git log <sha>..HEAD -- <path>`.
- Cross-repo related locations take an optional Backstage ref (`repo: "component:default/<name>"`).
- Write scope is enforced by the outcome check.

What stays out: Toad and the ACP proxy, the `vault-tools` MCP server, launcher profiles. Worth borrowing later: committing a rubric before the answer, so the verify lens states what would confirm or refute a finding before it reads the code.

## Decisions

- Review lenses are fully read-only. New tests come only from `smrt-test`, a separate command in this repo, which commits whatever the result and pushes automatically.
- You only pass a PR number. The runner fetches the inputs and attaches what each lens needs.
- Runs are idempotent per lens, model and head (plus an input hash for verify and followup). Errors are retried. A tripped outcome check discards the run.
- Every attempt records `usage` when OpenCode reported any.
- Lenses are vendored from pr-review-toolkit as a pinned submodule, and built into the global agent folder by each repo's dev container. `smrt-review` fails loudly if an agent is missing.
- GitHub access is one org App per agent tool (`DSE OpenCode` now, a Claude Code App later), never your login. Each person has their own key per App: a file, or held on a YubiKey (one touch per mint). Tokens are minted per repo, split into read and write, and last an hour with no refresh. Rulesets keep every App off the default branch and `dev`, and none has the Workflows permission.
- Setup fetches the PR head to `refs/smrt/pr-<N>`. Your checkout is never touched.
- The OpenRouter key is a host file mounted read-only into every container and handed to OpenCode alone, with `OPENROUTER_API_KEY` as the override for CI.
- The test command is `SMRT_TEST_CMD`, an env var for now.
- Review output stays local in v0, excluded via `.git/info/exclude`. A context-only submodule comes later.
- Comments are posted with octo.nvim, with `gh api` as the fallback.
- Two ways to run, one runner: in the repo's environment (dev container, may run tests), or standalone, a pure clone from GitHub in a hardened container that never runs the PR's code. No bind-mounted checkout for now.

## Open questions and known issues

- **A container on your checkout** (bind mount) is deferred: see Two ways to run.
- **The container user** defaults to root, right for Docker Desktop; native Docker Engine users set `DEVCONTAINER_USER=vscode`. Revisit, including Windows hosts (see Where it runs).
- **Lessons from the first real run,** fixed but worth keeping in mind:
  - OpenCode's `--file` takes several values, so the prompt goes before it. The fake OpenCode now parses `--file` the same way; a fake that skips arguments agrees with bugs.
  - Models copy the shape of examples: a wrapped example produced wrapped output. Examples in prompts are one line, and `collect` accepts objects over several lines anyway.
  - In a lens built from an upstream prompt, the upstream's closing instructions ("confirm with a brief summary") beat a contract that merely says it takes precedence. The wrapper restates the output format last. If prose still comes back, the next step is asking the same OpenCode session once more for only the JSON lines.
  - A self-reported confidence of 80 doesn't filter much: the one finding was wrong. Consensus and verify (phase 3) are the answer, not a higher bar.
- **Bug (phase 4):** `smrt-test` with your own words builds the finding id from the text and the current head. Each test commit moves the head, so running the same words again pushes a duplicate test. Proposed fix: drop the head from those ids.
- **`smrt-implement`:**
  - Scope would be code and tests, and it must never change a test `smrt-test` committed.
  - Its agent pushes small commits itself, so it needs `bot_git`'s settings in the environment (`GIT_CONFIG_COUNT`, git 2.31 or later; the bookworm image's git is 2.39).
  - The one-hour token will cut long runs short.
- **Push relay,** if this ever runs headless on PRs you don't trust:
  - a sidecar holds the App key and runs `git daemon` on an internal network;
  - agents push to it as often as they like;
  - it checks each push (fast-forward, PR branch, `tests/` for `smrt-test`) and forwards it with its own tokens.

  No token would enter the work container.
- **Test runners other than pytest** need a wrapper that maps their exit codes to pytest's.
- **The shell allowlist** is a fixed list of pytest forms. It could be generated from `SMRT_TEST_CMD` at build time instead.
- **The gum picker** isn't built yet.
- **Using the App outside smrt.** Two small additions would let a plain OpenCode or Claude Code session push as the App:
  - `mint_token.sh` options to name the permissions per token, since the two sets are hard-coded for smrt today;
  - a container-side git credential helper that reads the token file, which `smrt-implement` would need anyway.

  Both would probably belong in a small repo of their own rather than in smrt-review.
