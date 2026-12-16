# Playground

Small PRs with known, planted issues: something to try models, lenses and the review UI on, with an answer key, no GitHub and no tokens.

```sh
scripts/playground.sh                      # builds playground/build/calc (gitignored)
cd playground/build/calc
smrt-nvim +'Findings 1'                    # the answer key, in the review UI
smrt-review --manifest ../../../manifests/spread.csv 1   # real models (needs the OpenRouter key)
```

The build commits `base/` on `main` and `pr/` on the PR's branch, with fixed dates, so the head SHA is the same every time. It does smrt-review's per-PR setup locally and sets `smrt.offline` in the repo's git config, so `smrt-review` never goes to GitHub. Rebuilding keeps earlier runs' findings. `--no-answers` leaves the answer key out of the findings, and should be used before running a verify lens, which would otherwise see it as another model's findings.

## calc: "Add summary statistics"

A PR that adds `mean`, `median`, `percent_change`, `running_totals` and `parse_numbers`, and rewrites `total`. `AGENTS.md` holds the guidelines it should follow. `pytest` fails on `test_total` only; the weaker new tests pass despite the bugs.

| Priority | Where | Issue |
| --- | --- | --- |
| high | `calc.py:8` | `total()` loops over `xs[1:]`, dropping the first element (`test_total` fails) |
| high | `calc.py:29` | `median()` never sorts; the tests only use sorted lists |
| medium | `calc.py:40` | `running_totals()` has a mutable default argument |
| medium | `calc.py:50` | `parse_numbers()` swallows every error with a bare `except` and returns `[]` |
| medium | `calc.py:37` | `percent_change(0, x)` raises `ZeroDivisionError`, not the `ValueError` the guidelines ask for |
| low | `calc.py:2` | `import math`, unused |
| low | `calc.py:40` | `running_totals()` has no type hints or docstring, against the guidelines |
| low | `tests/test_calc.py:15` | `test_mean()` only checks the result is truthy, so it misses the `total()` bug |

Correct code a lens should leave alone: the empty-list guards in `mean` and `median`, the even-length average in `median`, `clamp`, and `parse_numbers` on good input.

The maintainability lens only reports what it scores 80 or more, as high or critical, so expect it to skip the low items; they are there for the UI and for future lenses.

## Adding a case

Make `playground/<case>/` with `base/`, `pr/`, `pr.json` (`number`, `title`, `body`, `baseRefName`, `headRefName`) and `answers.jsonl`: one finding per line, in the shape of `prompts/review-contract.md`. Put a `.gitignore` for test byproducts in both trees, or a lens running the tests trips the read-only check. Then `scripts/playground.sh <case>`, and `tests/playground.sh` to check it (it checks `calc` today).
