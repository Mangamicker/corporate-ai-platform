# CI checks

## Outcome

A GitHub Actions workflow runs `uv sync --locked`, then Ruff lint, Ruff format check, Pyright, and Pytest on every pull request into `main` and every push to `main`. Each check is its own step, so a failure marks the pull request or commit as failed and names the step and, for tests, the failing test.

## Out of scope

- Image build, core profile, and Bruno CLI in the pipeline: `.cursor/specs/00009-ci-container-checks/spec.md` (AI-00009)
- A branch rule that blocks merging into `main` until the checks pass: decided before roadmap 01.13
- Security scanning, evals, deployment, other repositories
- Any change to `src/`, `tests/`, or the local commands

## Reference

- User story: `AI-00008` (`user-stories/AI-00008-platform-checks-run-on-every-pull-request.md`)
- Roadmap increment 01.08, CI lint/test
- `BANKING_AI_PLATFORM_SPEC_v2.md` section 5: push and pull request validate; section 23: `.github/workflows/`
- Commands to mirror: the Commands table in `AGENTS.md`
- [setup-uv](https://github.com/astral-sh/setup-uv) inputs `version`, `enable-cache`; [checkout](https://github.com/actions/checkout) input `persist-credentials`

## Contract

- File `.github/workflows/ci.yml`, workflow `name: CI`
- Triggers: `pull_request` into `main`, `push` to `main`
- `permissions: contents: read` for the whole workflow. No `secrets.*` or `env` with private values
- Job `checks` on `ubuntu-24.04`, `timeout-minutes: 10`. Steps:

| Step | Uses or runs |
| --- | --- |
| Checkout | `actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1`, `persist-credentials: false` |
| Set up uv | `astral-sh/setup-uv@36300bab3f61b84e19f32b6bd26b7897f3c7e951 # v10.4.2`, `version: "0.13.1"`, `enable-cache: true` |
| Install | `uv sync --locked` (Python 3.12 from `.python-version`) |
| Lint | `uv run ruff check .` |
| Format | `uv run ruff format --check .` |
| Type check | `uv run pyright` |
| Test | `uv run pytest` |

- Results: the Checks tab of each pull request, the commit status on `main`, and the Actions tab; a status badge for `ci.yml` at the top of `README.md`

## Rollout and rollback

The workflow starts running when `ci.yml` reaches `main`. To roll back, delete the file; nothing else depends on it yet.

## Security

- Read-only `GITHUB_TOKEN`, and checkout does not keep it in the Git config
- Third-party actions pinned to a full commit SHA with the version as a comment, so a moved tag cannot change what runs
- `pull_request` (not `pull_request_target`), so a pull request from a fork runs without secrets or write access

## Business rules

- Steps run the exact commands from `AGENTS.md`. When a command changes there, it changes here in the same commit
- `uv` stays `0.13.1`, matching the local version and the Dockerfile; update all three together
- `--locked` fails the run if `uv.lock` does not match `pyproject.toml`
- The first failing step stops the job; later steps show as skipped

## Acceptance checks

GitHub runs need pushed commits, and `main` must never get a broken one, so the checks run on a throwaway branch `ci-check-00008` with one pull request. The agent pushes over SSH, and opens, reads, and closes the pull request with `gh` as `Mangamicker` (`gh pr create`, `gh run list`, `gh run view`, `gh pr close --delete-branch`). Before any `gh` write, `gh api user --jq .login` must print `Mangamicker`; otherwise stop and ask the user to run `gh auth switch -u Mangamicker`.

- Commit 1, the workflow only: the pull request shows `CI / checks` passed, with all seven steps green
- Commit 2, the health test expects `{"status":"up"}`: the run fails at `Test`, and its log names `test_health`
- Commit 3, commit 2 reverted and an unused import added to `src/api/main.py`: the run fails at `Lint`, and `Format`, `Type check`, `Test` show as skipped
- The workflow file has `contents: read`, no secrets, and every `uses:` pinned to a 40-character SHA
- Locally, `uv run pytest`, `uv run ruff check .`, `uv run ruff format --check .`, `uv run pyright` exit `0`
- `gh pr close --delete-branch` closes the pull request without merging and deletes the branch, and `main` is unchanged
- After the commit to `main` through the `create-commit` skill, the push run passes and the README badge shows passing

## Files

- `.github/workflows/ci.yml`: the workflow above
- `AGENTS.md`: `.github/workflows/ci.yml` in the current folders, a CI section with triggers, steps, and where results show, the rules above (same commands, pinned SHAs, read-only token, `uv` version in three places), this spec in the tree
- `README.md`: the CI badge and a short "Continuous integration" section

## Approach

1. Spec 00007 must be applied first; it is `AUDITED` and committed.
2. Write `ci.yml`, run the local checks, and update `AGENTS.md` and `README.md`.
3. Confirm `gh` is `Mangamicker`. Create `ci-check-00008` from `main` with those changes, push it, and open a draft pull request titled "CI check, do not merge" with `gh pr create --draft`. Push commits 2 and 3 in turn and read each run.
4. Close the pull request with `gh pr close --delete-branch`, delete the local branch, and leave the real changes unstaged on `main` for the commit.
