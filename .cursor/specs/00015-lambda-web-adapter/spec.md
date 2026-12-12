# Lambda Web Adapter in the image

## Outcome

The platform image contains Lambda Web Adapter (LWA) 1.1.0 as a Lambda extension, copied from its official image pinned by digest, with the three settings ADR 0001 chose: streamed responses, port 8001, and readiness on `/health`. Outside Lambda the adapter never starts, so the same image runs unchanged with `docker run`, in Compose, and in the CI `container` job, and the Bruno collection passes. The image still runs as UID `10001`, and the adapter binary is the only new file. The API code does not change.

## Out of scope

- Publishing the image to ECR, `linux/amd64` builds for PROD, and the image's size in the registry: `AI-00016`, the next spec
- Creating the Lambda function and proving the adapter inside Lambda: roadmap 01.13
- Streaming endpoints: phases 06 to 08. Arm64 on Lambda: out of scope in ADR 0001
- LWA settings ADR 0001 did not choose, such as the healthy status range, the readiness timeout, error status codes, compression, and async init
- Any change to `src/`, `tests/`, `compose.yaml`, the collection, Terraform, or `ci.yml`

## Reference

- User story: `AI-00015` (`user-stories/AI-00015-platform-image-can-run-on-lambda.md`)
- Roadmap increment 01.12, ECR or artifact packaging. `BANKING_AI_PLATFORM_SPEC_v2.md` section 5: image by digest, build once
- [ADR 0001](../../../docs/adr/0001-platform-compute-and-networking.md): LWA 1.1.0 and its settings; its Consequences assign this step to 01.12. Image to change: `.cursor/specs/00006-dockerfile/spec.md`
- [LWA 1.1.0 README](https://github.com/awslabs/aws-lambda-web-adapter/blob/v1.1.0/README.md): `COPY --from=public.ecr.aws/awsguru/aws-lambda-adapter:<version> /lambda-adapter /opt/extensions/lambda-adapter`, and the `AWS_LWA_*` settings
- Checked while writing this spec, on 2026-12-11:
  - `docker buildx imagetools inspect public.ecr.aws/awsguru/aws-lambda-adapter:1.1.0`: a manifest list, digest `sha256:17cfd08eff1dfea3f6a9a1e9c65fdac80aa4919b6085e746615530f43f57d2f1`, with `linux/amd64` and `linux/arm64`. Each holds one layer of about 1.7 MB compressed. Release `v1.1.0` was published on 2026-09-18
  - Current image, built on the Mac (`arm64`): 227 MB on disk, 49.0 MB compressed. `/opt` is empty

## Contract

- `infrastructure/docker/Dockerfile`, runtime stage only. The builder stage does not change:
  - After the `.venv` copy: `COPY --from=public.ecr.aws/awsguru/aws-lambda-adapter:1.1.0@sha256:17cfd08eff1dfea3f6a9a1e9c65fdac80aa4919b6085e746615530f43f57d2f1 /lambda-adapter /opt/extensions/lambda-adapter`
  - The existing `ENV` gains `AWS_LWA_INVOKE_MODE=response_stream`, `AWS_LWA_PORT=8001`, and `AWS_LWA_READINESS_CHECK_PATH=/health`
  - `USER`, `EXPOSE`, and `CMD` stay as they are. Uvicorn stays process 1
- The tag and the digest are both written: the digest decides the content, and the tag tells a reader which version it is. The digest is the manifest list's, so BuildKit picks the `arm64` binary on the Mac and the `amd64` binary in CI
- Build and run commands do not change

## Cost

$0. Nothing is created in AWS. Anonymous pulls from ECR Public are free.

## Security

- LWA is open source from AWS Labs (Apache-2.0). The digest pin means a re-pushed tag cannot change what goes into the image
- The binary is owned by root, executable by every user, and not writable by UID `10001`
- Outside Lambda nothing starts the adapter: Docker runs only `CMD`. The adapter opens no port of its own
- No secret, account ID, or AWS setting goes into the image. The three settings are the same everywhere, so they belong to the image, not to an environment

## Rollout and rollback

Local, then the CI `container` job builds and runs the new image on the pull request. Nothing is deployed. To roll back, remove the `COPY` line and the three settings.

## Business rules

- Update the adapter only on purpose: read the release notes for changed settings, take the new manifest list digest with `docker buildx imagetools inspect`, change the tag and the digest together, and run the acceptance checks
- Write only the three settings ADR 0001 lists. LWA counts any status from 100 to 499 as ready by default; `/health` returns `200`, so the default is enough. A stricter range is a later change
- No pytest change: no API behavior changes. The image checks below are commands, and the CI `container` job keeps running Compose and Bruno against the new image
- Docker treats an image with no running extension as an ordinary image, so if the container checks pass but the adapter misbehaves in Lambda, 01.13 is where it shows

## Acceptance checks

- `docker build -f infrastructure/docker/Dockerfile -t corporate-ai-platform:local .` succeeds
- `docker run --rm corporate-ai-platform:local ls -lA /opt/extensions` lists only `lambda-adapter`, owned by `root`, mode `-rwxr-xr-x`. `ls -A /opt` prints only `extensions`, and `ls -A /app` prints only `.venv`
- The binary's SHA-256 inside the image equals the `arm64` binary copied out of the pinned adapter image with `docker create` and `docker cp`, and stays the same after a `--no-cache` rebuild
- `docker image inspect corporate-ai-platform:local --format '{{json .Config.Env}}'` shows the three settings, and `{{.Config.User}}` prints `10001`
- `docker compose --profile core up -d --wait` turns healthy. The health and retrieve `curl` checks print the same responses as before. The Bruno command ends with `6 (6 Passed)` and `12/12`. The logs show only Uvicorn lines, nothing from the adapter
- The spec records the image size before and after, on disk and compressed. The expected increase is about 2 MB
- `uv run pytest`, `uv run ruff check .`, `uv run ruff format --check .`, and `uv run pyright` exit `0`. `git diff src/ tests/` is empty
- After the commit, the push run on `main` passes all four jobs
- The update steps in `README.md` work as written
- Results on 2026-12-11, on the Mac (`arm64`):
  - The build succeeds. `/opt/extensions` holds only `lambda-adapter`, `root`, `-rwxr-xr-x`, 3,032,920 bytes, and UID `10001` cannot write it. `/opt` holds only `extensions`, and `/app` only `.venv`. The image `ENV` has the three settings, and the user is `10001`
  - SHA-256 `317590a03cf57b695c2075c6f42c01cc22ce50d5eb21d6b7ca844cba0403dedc` in the image, in the binary copied from the pinned image, and after a `--no-cache` rebuild
  - Compose turned healthy. `curl` printed `200` with `{"status":"ok"}`, `501`, and `422` as before. Bruno ended with `6 (6 Passed)` and `12/12`. The logs hold only Uvicorn lines, none from the adapter
  - Size: compressed 49,039,967 to 50,738,698 bytes (+1.7 MB). The adapter layer is 3.05 MB on disk. `docker image ls` shows 227 MB to 232 MB, because the containerd image store counts both the unpacked layer and its compressed blob
  - Pytest (17 passed), Ruff, the format check, and Pyright exit `0`. `git diff src/ tests/` is empty
  - Found for `AI-00016`: a local `docker build` exports a manifest list with a provenance attestation manifest next to the image. Lambda needs a single image manifest, so the publishing spec must turn the attestation off or push a single manifest

## Files

- `infrastructure/docker/Dockerfile`: the `COPY` line and the three settings
- `AGENTS.md`: the adapter on the Dockerfile line in the folders, in the Container section, and in the image rule; this spec in the tree
- `README.md`: in "Run in a container", what the adapter does, its settings, why it is inert locally, and the update steps
- Workspace: `PROGRESS.md`, 01.12 to `IN PROGRESS` while this spec is implemented. It stays there until `AI-00016` is done

## Approach

1. Spec 00014 must be `AUDITED` (done).
2. Change the Dockerfile, build, and run the image checks.
3. Start the core profile, run the `curl` and Bruno checks, and record the sizes.
4. Update the docs, run the update steps as written, and leave the changes unstaged on `main`. After your audit, commit, push, and check the push run.
