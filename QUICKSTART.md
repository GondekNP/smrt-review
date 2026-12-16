# smrt-review quickstart

smrt-review asks several AI models to review a GitHub pull request, each through a **lens** (a review focus, such as maintainability), and collects what they find. Nothing is posted to GitHub. [PLAN.md](PLAN.md) has the design and the roadmap.

## What it uses, and for what

- **[OpenRouter](https://openrouter.ai)**: one key and one bill for every model. A model is named by its OpenRouter ID, such as `z-ai/glm-5.2` or `anthropic/claude-sonnet-5.5`.
- **[OpenCode](https://opencode.ai)**: runs each review as an agent that can read the code. A lens is an OpenCode agent, and its permissions decide what it may do: read the code, never edit it, and run tests only where allowed.
- **[Claude Code's pr-review-toolkit](https://github.com/anthropics/claude-plugins-official/tree/main/plugins/pr-review-toolkit)**, vendored as a submodule: the review prompts the lenses are built on.
- **A GitHub App** (`DSE OpenCode`): how smrt-review reads GitHub, with short-lived tokens, never your own login.
- **Docker**: every review runs in a container, either the repo's dev container or a standalone, locked-down one.

## One-time setup, on the host

1. **The App key.** Ask an org owner for the App's ID and a private key. Keep the key private (mode 600) and write `~/.config/smrt-review/apps/opencode.env`:
   ```sh
   SMRT_APP_ID=6034197
   SMRT_APP_KEY=$HOME/.config/smrt-review/app.pem    # or SMRT_APP_SIGN_CMD, for a key on a YubiKey
   ```
2. **The OpenRouter key.** Create one with a spend limit, then run `scripts/host/setup.sh`. It stores the key and checks your setup.
3. **For the dev container, on Docker Desktop:** share `~/.config/smrt-review/tokens` and `~/.config/smrt-review/secrets` under Settings > Resources > File sharing. `setup.sh` tells you if they're missing.

## Reviewing a PR

**Standalone (simplest).** It needs only Docker. Build the image once, from this repo:
```sh
docker build -t smrt-review -f image/Dockerfile .
```
Then:
```sh
scripts/host/review.sh SchmidtDSE/fire-recovery-backend 51 z-ai/glm-5.2 maintainability   # one model, one lens
scripts/host/review.sh SchmidtDSE/fire-recovery-backend 51 manifests/spread.csv           # several (a manifest)
```
The container clones the PR fresh, reads the code but never runs it, and has no access to your files. Each run takes a few minutes.

**In the repo's dev container.** Use this when you want lenses to run the repo's tests too. Mint tokens on the host, valid for an hour, then run inside the container:
```sh
scripts/host/mint_token.sh SchmidtDSE/fire-recovery-backend      # on the host
smrt-review --manifest manifests/quick.csv 51                     # in the container
```

Either way, a summary prints at the end: each finding with its file and line, `clean` for a model that found nothing, `error` for a run that failed. Re-running is safe: runs already done at the PR's current commit are skipped, and failed ones are retried. A run costs a few cents to a few tens of cents, depending on the model.

**Manifests** are CSV files of `model,lens` rows, such as `manifests/spread.csv`, which runs four models from cheap to strong.

## The results

For now, each run writes its findings as JSON lines to `smrt-design/reviews/pr-<N>.jsonl`, in the repo's checkout if you ran from one. Each finding has a location, a priority, the reasoning, related code and how to reproduce it, plus which model found it and what the run cost. Later work will make these comfortable to review: merging what several models agree on, and walking through findings next to the code in your editor.

## Going through findings in Neovim

`scripts/install.sh --nvim` adds `smrt-nvim`: a pinned Neovim with its own config and off-the-shelf plugins, a Python language server and a debugger. It installs into your home folder, needs only curl, tar and git, and leaves any Neovim of your own alone. Run it inside the repo's container (or anywhere with a checkout of the repo), then, from the repo's root, at the PR's commit:

```sh
smrt-nvim +'Findings 51'
```

```
┌ Files ──────┬ code ───────────────────────┬ Findings ─────────────────────────────┐
│ the PR's    │▲ 299 @lru_cache   #1 high: … │ ▾ #1 high · request.py:299 · ⏺ 2 · …  │
│ changes     │↳ 293 if options…  ↳ #1 …     │   ├╴request.py:299 The request model… │
│ marked ~ +  │⏺ 302 return …                │   └╴↳ request.py:293 The validation…  │
│             │                             ├ Detail ───────────────────────────────┤
│             │                             │ the finding's write-up                │
├─────────────┴─────────────────────────────┴───────────────────────────────────────┘
```

- **Findings, right:** one group per finding, most severe first. The heading says what it has: `⏺ 2` breakpoints, a `test` or only a `test idea`, and once you've run it, `test ✗` (it fails: the finding is real), `test ✓`, or `test !` (it didn't run, e.g. no pytest: it says nothing about the finding). Under it, the finding's line and the related code it leads to (`↳`). `<Enter>` jumps there; `]f` and `[f` step through the list in order, from anywhere.
- **Detail, under it:** the write-up of the finding you're on (it follows you): what's wrong, related code (`gF` on a `path:line` opens it), how to reproduce it, a draft review comment.
- **In the code:** `▲` marks a finding's line, `↳` a related line, with a short note at the end of the line. `gd` goes to a definition (into the project's dependencies too), `grr` lists references, `K` shows docs, `<C-o>` goes back.
- **Files, left:** the repo, with the PR's changes marked against its base (`<space>e` toggles it). `<space>fD` diffs the finding's file against the base, `<space>fP` the whole PR (`<space>fq` closes the diff).
- **Tests and debugging:** `<space>ft` runs the finding's test, `<space>fT` debugs it: the debugger stops at the finding's breakpoints and the variables and call stack open on the right (`<F5>` continue, `<F10>`/`<F11>` step, `<space>dq` stop). Today's findings only have test ideas, so name a test: `:FindingDebug tests/x.py::test_y`. `<space>tt` runs the test under the cursor. Both need the project's environment, so they work in its dev container, not in a bare checkout.
- **Moving around:** `<C-w>h`/`<C-w>l` between panels, `q` closes one. Press `<space>` and wait for the list of keys. `:SmrtInfo` shows what's loaded, which runs found nothing or failed, and whether your checkout matches the reviewed commit.

## Your own lens

Copy `agents/review-maintainability.md` to `agents/review-<name>.md`, and change the lens description and the prompt: write your own, or `@include` another prompt from the vendored toolkit. Keep the permissions block and the `@include prompts/review-contract.md` line, which tells the model what to output. Then run `scripts/build_agents.sh`, and rebuild the standalone image if you use it. PLAN.md, "Lenses", explains the permissions.

## If something fails

| You see | Do |
| --- | --- |
| a token is missing or expired | Mint again on the host (`scripts/host/mint_token.sh`); `review.sh` mints for you |
| the dev container won't start: `bind source path does not exist` | Docker Desktop file sharing (setup, step 3) |
| `error ... no parseable JSON` | The model answered in prose instead of findings. Re-run; if it keeps happening, try another model |
| `error ... opencode exited 1: ... data policy` | Your OpenRouter privacy settings exclude that model. Pick another |
| `error ... agent not installed` | Run `scripts/build_agents.sh`, or rebuild the container |
