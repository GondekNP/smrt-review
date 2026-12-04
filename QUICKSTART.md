# smrt-review quickstart

smrt-review runs AI code reviews of a GitHub pull request, one review per model and **lens** (a review focus, such as maintainability). Each run is an [OpenCode](https://opencode.ai) agent calling a model through [OpenRouter](https://openrouter.ai), inside the repo's dev container. Findings land as JSON lines in `smrt-design/reviews/pr-<N>.jsonl`. Nothing is posted to GitHub.

This page covers using it and how it fits together. [PLAN.md](PLAN.md) has the design, the reasons and the roadmap.

## One-time setup, on the host

1. **The GitHub App.** smrt-review reaches GitHub as the `DSE OpenCode` App, never as you. Ask an org owner for the App's ID and a private key for yourself. Put the key somewhere private (mode 600), *not* under `~/.config/smrt-review/secrets/`, and write `~/.config/smrt-review/apps/opencode.env`:
   ```sh
   SMRT_APP_ID=6034197
   SMRT_APP_KEY=$HOME/.config/smrt-review/app.pem
   ```
   A key on a YubiKey works too (`SMRT_APP_SIGN_CMD`; see `scripts/host/mint_token.sh`).
2. **OpenRouter.** Create a key with a spend limit on openrouter.ai, then run `scripts/host/setup.sh`. It stores the key in `~/.config/smrt-review/secrets/openrouter.key`, checks it, and checks your App config.
3. **Docker Desktop.** Under Settings > Resources > File sharing, add `~/.config/smrt-review/tokens` and `~/.config/smrt-review/secrets`, not their parent folder, which holds the App key. `setup.sh` warns if they're missing. The container runs as root by default, which on Docker Desktop is you on the host. On native Docker Engine on Linux, set `DEVCONTAINER_USER=vscode` in your environment instead; the build tells you if you need to.

## Reviewing a PR

1. **Mint tokens** on the host, from the checkout, within the hour before you start. They are read and write tokens for that one repo, valid for an hour:
   ```sh
   scripts/host/mint_token.sh SchmidtDSE/fire-recovery-backend
   ```
2. **Open the repo in its dev container.** Post-create links `smrt-review` onto the `PATH` and builds the lenses.
3. **Run**, from inside the repo the PR belongs to:
   ```sh
   smrt-review z-ai/glm-5.2 maintainability 51          # one model, one lens
   smrt-review --manifest manifests/quick.csv 51        # one run per row of model,lens
   ```
   Your checkout isn't touched. The PR head is fetched to `refs/smrt/pr-51`, and each run works in a scratch worktree that's removed afterwards. A summary prints at the end: one line per finding (`priority path:line message`), `clean` for runs with nothing to report, `error` for failures.
4. **Read the findings:**
   ```sh
   jq -c 'select(.location) | {priority, at: "\(.location.path):\(.location.range.start.line)", message}' smrt-design/reviews/pr-51.jsonl
   jq -s 'map(.usage.cost // 0) | add' smrt-design/reviews/pr-51.jsonl     # what the PR has cost so far
   ```

**Re-running is safe.** A run is `<lens>-<model>-<head sha>`. If it already succeeded at this head, it's skipped. If it failed, it runs again. When the PR gets new commits, everything runs again against the new head. A run costs roughly $0.03–0.10, depending on the model and the PR.

### This repo's own container

This repo has no PRs to review, so clone the target repo as the App into a scratch folder and run from there:

```sh
. /workspaces/smrt-review/lib/bot.sh
bot_git read clone https://x-access-token@github.com/SchmidtDSE/fire-recovery-backend /tmp/frb
cd /tmp/frb && smrt-review --manifest /workspaces/smrt-review/manifests/quick.csv 51
```

### Headless, from the host

There's no need for a VS Code terminal. While the container is running, `docker exec` into it:

```sh
c=$(docker ps -q --filter label=devcontainer.local_folder="$PWD")
docker exec -u root -w /tmp/frb "$c" smrt-review --manifest /workspaces/smrt-review/manifests/quick.csv 51
```

Pass `-u root` (or whichever user the container runs as): `docker exec` otherwise uses the image's default user, `vscode`, which can't write your files on Docker Desktop for Linux. Mint tokens first, as usual. Starting the container without VS Code needs the devcontainer CLI (`devcontainer up --workspace-folder .`). Planned, not built: a standalone mode with no dev container at all, where one host command runs the review in a hardened container on a fresh clone from GitHub (PLAN.md, "Two ways to run").

## How the pieces fit

```
smrt-review ─┬─ fetches the PR as the App (read token)          lib/bot.sh
             ├─ per manifest row: scratch worktree at the PR head
             ├─ opencode run --agent review-<lens> -m openrouter/<model>  "<prompt>" --file <diff> --file <pr.json>
             ├─ fails the run if the lens changed any file
             └─ parses the JSON lines, stamps them (run, model, sha, usage), appends to pr-<N>.jsonl
```

### OpenRouter: the models

The model argument is an OpenRouter model ID, as on openrouter.ai/models (`z-ai/glm-5.2`, `anthropic/claude-sonnet-5.5`, `qwen/qwen3-coder`...). OpenCode is called with `-m openrouter/<id>`, so any model OpenRouter serves works, with one key and one bill. Cost and tokens come from OpenCode's step-finish events and are recorded on each run (`usage`). The key is read from the secrets file at run time and given to the OpenCode process alone: not to your terminal, not to Claude Code. `OPENROUTER_API_KEY`, if set, wins (for CI).

### OpenCode: lenses are agents

A lens is an OpenCode agent named `review-<lens>`. Its source is `agents/review-<lens>.md` in this repo. `scripts/build_agents.sh` (run by post-create) assembles each one into `~/.config/opencode/agent/`, which is where OpenCode looks for global agents. The build replaces each `@include <path>` line with that file, minus its frontmatter, because OpenCode 1.18 doesn't expand includes in agent files itself.

An agent file is YAML frontmatter plus a markdown body:

- **The body is the agent's system prompt.** The model comes from `-m` on the command line, so lenses don't set one.
- **`permission` in the frontmatter** decides which tools the agent may use, and how:
  ```yaml
  permission:
    edit: deny                 # write, edit, patch
    webfetch: deny
    task: deny                 # subagents, which bring their own, wider permissions
    skill: deny
    external_directory: deny   # files outside the worktree
    bash:
      "*": deny                # then the exceptions, after it:
      "pytest *": allow
      "git diff *": allow
  ```

**How the rules combine** (OpenCode 1.18.28): OpenCode starts every agent from a base list that begins with `*: allow`. It appends the agent's rules after the base list, and **the last matching rule wins**. So anything a lens doesn't deny is allowed, which is why the lens denies tools explicitly, and why a broad rule (`"*": deny`) goes before its exceptions. `ask` can't be answered in a headless `opencode run`, so it amounts to deny; say `deny`. Reading files is allowed (`read`), and the lens is expected to read the code. To see what an agent ends up with, run:
```sh
opencode debug agent review-maintainability
```

**The PR can't change these rules.** The worktree is the PR's own code, and OpenCode normally loads project config from the working folder. A PR could ship `.opencode/agent/review-maintainability.md` and replace the lens's prompt and permissions. The runner sets `OPENCODE_DISABLE_PROJECT_CONFIG=1`, so OpenCode ignores the PR's `opencode.json` and `.opencode/`. It also sets `OPENCODE_DISABLE_CLAUDE_CODE=1`, so your Claude Code's `CLAUDE.md` and skills (in the same container) stay out of the lens.

**It isn't a sandbox.** A lens allowed to run `pytest` runs the PR's code, as the container user, with the OpenRouter key in its environment. No GitHub token is there, and the run fails if any file changed. PLAN.md, "What read-only does and doesn't guarantee", covers the rest.

### The vendored Claude Code plugins

`vendor/claude-plugins-official` is a git submodule of [anthropics/claude-plugins-official](https://github.com/anthropics/claude-plugins-official). Its `pr-review-toolkit` plugin has six review prompts, written as Claude Code subagents:

| Prompt | Used by |
| --- | --- |
| `code-reviewer.md` | the `maintainability` lens |
| `silent-failure-hunter.md`, `pr-test-analyzer.md`, `type-design-analyzer.md`, `comment-analyzer.md`, `code-simplifier.md` | nothing yet; candidates for lenses |

They're used as prompt text only. `@include` drops their frontmatter, where Claude Code's `model` and `tools` settings live, because OpenCode's permissions and `-m` take their place. The lens adds what the upstream prompt doesn't know: `prompts/review-contract.md` (the run's rules and the JSON output format) and a closing paragraph that restates the format. Updating the prompts:
```sh
git submodule update --remote vendor/claude-plugins-official
scripts/build_agents.sh          # then review the diff in the lens output before committing the bump
```

## Writing your own lens

1. Create `agents/review-<name>.md`. The file name sets the lens name: `smrt-review <model> <name> <pr>`. The names `verify` and `followup` are reserved; they get extra inputs.
   ```markdown
   ---
   description: Security review lens. Read-only.
   permission:
     edit: deny
     webfetch: deny
     task: deny
     skill: deny
     external_directory: deny
     bash:
       "*": deny
       "git diff *": allow
       "git log *": allow
       "git show *": allow
   ---
   Your lens for this review is security. <What to look for, and the bar for reporting it.>
   (Or reuse an upstream prompt: @include vendor/claude-plugins-official/plugins/pr-review-toolkit/agents/silent-failure-hunter.md)

   @include prompts/review-contract.md

   Use `security/<short-slug>` for code.value.

   Your final message is only JSON lines, one object per line, with nothing before or after. If nothing meets the bar, it is the single no_findings line.
   ```
2. **Keep the contract include and the closing paragraph.** Without them, models answer in prose and the run fails with "no parseable JSON". Put the format last, because the model follows whatever it read last. Keep any example output on one line, because models copy its shape.
3. Run `scripts/build_agents.sh`, then `opencode debug agent review-<name>` to check its permissions.
4. Try it on one PR with one cheap model, then add it to a manifest.

**Personal lenses** you don't want to share: put them on a branch, or write a finished file (no `@include`, contract pasted in) straight into `~/.config/opencode/agent/review-<name>.md` in your container. A file put there by hand is lost when the container is rebuilt.

**Manifests** are CSV files of `model,lens` rows, such as `manifests/quick.csv`. A manifest is how you run a grid of models and lenses against one PR.

## When something fails

| You see | Do |
| --- | --- |
| `no read token` / `the tokens ... expire at` | Mint on the host: `scripts/host/mint_token.sh owner/repo` |
| `the tokens ... are for the claude App` | Mint with `--app opencode`: smrt-* commits as OpenCode |
| Container won't start: `bind source path does not exist` | Docker Desktop file sharing (setup, step 3) |
| post-create: `can't write to .../.git` | The container user doesn't match your Docker; see PLAN.md, "Where it runs" |
| `error ... no parseable JSON` | The model answered in prose. The raw output is `smrt-design/reviews/pr-<N>.<run>.raw`. Re-run to retry; if it keeps happening, tighten the lens's closing paragraph |
| `error ... agent not installed` | `scripts/build_agents.sh`, or rebuild the container |
| `error ... read-only lens changed files` | The lens wrote something. Check its `edit` and `bash` rules |
