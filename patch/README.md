# `patch/` — a change this session could not push

`.github/workflows/` is refused to the session that wrote this change, on
both write paths:

- **git push** — `refusing to allow an OAuth App to create or update workflow
  .github/workflows/ci.yml without workflow scope`
- **the GitHub App's file API** — fails on that path while writing any other
  file in the same breath

The change is a workflow change, so it cannot travel as a branch. It travels
as a patch instead, and this folder is transient: delete it once the patch is
applied, and take `patch` back out of `NOT_PORTS` in `tools/check_prose.py`
in the same commit.

## Apply it

From any checkout that carries this folder — this branch, or `main` once the
pull request that carries it is merged:

```sh
git am patch/0001-ci-build-swift-with-the-toolchain-made-for-the-runne.patch
```

Applied on this pull request's own branch, it turns the `swift` check green
on the pull request itself, before anything merges. If you would rather not
check the branch out, name a ref that outlives it:

```sh
git show origin/main:patch/0001-ci-build-swift-with-the-toolchain-made-for-the-runne.patch | git am
```

## What it does

| | before | after |
|---|---|---|
| Swift | 5.10.1, the Ubuntu 22.04 build | 6.4.3, the build for the runner's own Ubuntu release |
| where the release comes from | the URL | `/etc/os-release` on the runner |

It also brings three comments up to date with the 26.04 image, which carries
ghc 9.10.3, ocaml 5.4.0, gcc/g++ 15.2.0 and perl 5.40 where they named 24.04's
versions.

## Why it is worth doing

`ubuntu-latest` became Ubuntu 26.04, and the `swift` lane has failed on it
since, with no change to the port:

```
clang-15: error: invalid linker name in argument '-fuse-ld=gold'
```

swift.org builds each release once per Ubuntu release. The 22.04 build of
5.10.1 links with gold, and the 26.04 image has none. 6.4.3 has builds for
22.04, 24.04 and 26.04, and its 26.04 build links with the system `ld`. The
step reads the runner's release and fetches the build made for it. A release
swift.org has no 6.4.3 build for then fails at the download, naming the URL,
rather than at a link inside the suite.

The `haskell` lane failed on the same move, and needs no workflow change: the
26.04 archive's `ghc` is 9.10.3, and the port's source now builds under it.
That fix is a commit on the same branch.

## Checks

**Reproduced both ways in an `ubuntu:26.04` container**, with no gold
installed, as on the runner:

```
5.10.1, 22.04 build   make build-swift
                      clang-15: error: invalid linker name in argument '-fuse-ld=gold'

6.4.3, 26.04 build    the patched step, run verbatim, then in swift/:
                      swift: 19 files compile
                      swift: 591 corpus entries across 19 sections, all pass
                      Swift version 6.4.3 (swift-6.4.3-RELEASE)
```

- `git apply --check` of this patch onto `main` at `8605cdc`, and onto this
  branch: clean
- `.github/workflows/ci.yml` parses as YAML after applying, four jobs:
  `spec-freshness`, `parity`, `port`, `newer-toolchain`
- the 6.4.3 archive resolves at the URL the step builds for 22.04, 24.04 and
  26.04, and the step derives `ubuntu2404` and `ubuntu2604` from the
  `os-release` of a 24.04 and a 26.04 container

The swift port itself is not touched and needs nothing: it builds under 5.10.1
and 6.4.3 alike.
