# CI container checks

## Outcome

The `CI` workflow gets a second job, `container`, that starts the core profile with `docker compose --profile core up -d --wait`, which builds the image and waits for healthy. It then runs the Bruno collection with Bruno CLI 4.4.0 against it, shows the container logs when a step fails, and always stops the profile. The same Bruno command runs locally with no Node install.

## Out of scope

- Registry push: roadmap 01.12. Running the collection against PROD: 01.15
- Image vulnerability scanning (Trivy) and Dockerfile linting (Hadolint): a later security increment
- Any change to the collection files, `compose.yaml`, the Dockerfile, `src/`, or `tests/`

## Reference

- User story: `AI-00009` (`user-stories/AI-00009-pipeline-checks-the-platform-container.md`)
- Roadmap increment 01.08, CI lint/test
- `BANKING_AI_PLATFORM_SPEC_v2.md` section 23, line 437: Bruno CLI in CI where appropriate
- Workflow to extend: `.cursor/specs/00008-ci-checks/spec.md`. Profile: `.cursor/specs/00007-compose-core-profile/spec.md`
- Checked while writing this spec: `@usebruno/cli@4.4.0` in `node:24-slim` reads the OpenCollection YAML collection as it is and passed all 6 requests and 12 tests against the core profile, with the `Local` environment unchanged

## Contract

- Bruno command, from the repository root, with the core profile running:

```bash
docker run --rm --network host -v "$PWD/collections/bruno:/collection" -w /collection node:24-slim npx -y @usebruno/cli@4.4.0 run --env local
```

  `--env` takes the environment's file name, `environments/local.yml`, not its display name `Local`. The CI runner's file system is case-sensitive, so `--env Local` passes on the Mac and fails in CI with "Environment file not found".

  `--network host` puts the Bruno container on the network where the core profile's port is published on `127.0.0.1:8001`: the runner itself in CI, and the Colima virtual machine on the Mac. So `Local` (`http://127.0.0.1:8001`) works in both. It exits non-zero if any test fails.
- Job `container` in `.github/workflows/ci.yml`, on `ubuntu-24.04`, `timeout-minutes: 15`, in parallel with `checks`, under the same `contents: read`:

| Step | Runs | When |
| --- | --- | --- |
| Checkout | the pinned `actions/checkout` from spec 00008, `persist-credentials: false` | always |
| Start core profile | `docker compose --profile core up -d --wait` | always |
| Run Bruno collection | the command above | after a healthy start |
| Show container logs | `docker compose --profile core logs platform-api` | `if: failure()` |
| Stop core profile | `docker compose --profile core down` | `if: always()` |

## Rollout and rollback

Ships with the next push to `main`. To roll back, remove the `container` job; the `checks` job is unaffected.

## Security

- No new permission or secret. The collection holds only synthetic data and no tokens
- Bruno CLI is pinned to an exact version. Its own dependencies are resolved by npm at run time; a lock for them waits until Node is used elsewhere in the repository
- The API port stays on `127.0.0.1` in CI too

## Business rules

- The runner's own Docker Engine and Compose plugin run the profile, so CI uses the same `compose.yaml` and Dockerfile as the Mac
- A start that never turns healthy fails the job at `Start core profile`, and the logs step shows why
- The first local run downloads the Node image and the Bruno CLI, which can take a few minutes; later runs reuse the image

## Acceptance checks

On a throwaway branch `ci-check-00009` with one draft pull request, opened, read, and closed by the agent with `gh` as `Mangamicker`, as in spec 00008:

- Commit 1, the job only: the pull request shows `CI / checks` and `CI / container` passed, and the Bruno step log ends with `6 Passed` and `12/12`
- Commit 2, `uvicorn` removed with `uv remove uvicorn`: `checks` passes, and `container` fails at `Start core profile`, then shows the container logs and stops the profile
- Commit 3, commit 2 reverted and the health route returning `{"status":"up"}`: `container` fails at `Run Bruno collection`, and the log names `get-health` and its failing test
- Every run, passed or failed, shows `Stop core profile` as run
- Locally with the core profile running, the Bruno command passes, and `docker compose --profile core logs platform-api` shows the 6 requests
- `gh pr close --delete-branch` closes the pull request without merging and deletes the branch, and `main` is unchanged; after the real commit, the push run passes both jobs

## Files

- `.github/workflows/ci.yml`: the `container` job
- `AGENTS.md`: the Bruno command in the Bruno section, the `container` job in the CI section, this spec in the tree
- `README.md`: "Run the collection from the command line" with the Bruno command, and the `container` job in "Continuous integration"

## Approach

1. Spec 00008 must be applied first and be `AUDITED`, with `ci.yml` on `main`.
2. Start the core profile, run the Bruno command locally, and stop the profile.
3. Add the `container` job, update `AGENTS.md` and `README.md`.
4. Run the throwaway pull request checks as in spec 00008, then delete the branch and leave the real changes unstaged on `main`.
