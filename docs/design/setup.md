# Setup

This document specifies what `python-uv-setup` does around the steps it delegates: the Python
version it reports, when and how it installs uv, the uv version it reports, and the environment it
leaves for later steps. The logic is `scripts/uv-setup.sh`, one phase per bash step of
`action.yml`.

Each normative statement carries a `<!-- claim: id -->` anchor, proven by the proofs in
`proofs/setup.prova.lua`. The proofs run the script with `HOME` set to a scratch directory and fake
`python`, `uv` and `curl` binaries first on `PATH`. The fake `curl` serves an installer that puts a
fake `uv` in `~/.local/bin`, as the real one does, so nothing is downloaded.

Four steps are delegated and not proven here: `actions/setup-python` installs Python when
`python-version` is set, and three `actions/cache` steps cache the uv installation
(`~/.local/share/uv`, keyed on the runner OS and `version`), the uv cache (`~/.cache/uv`) and the
project's `.venv` (both keyed on the runner OS and `uv.lock`).

## The steps

<!-- claim: steps-wired -->
`action.yml` sets up Python only when `python-version` is set, then reports the Python version,
restores the uv installation cache, installs uv, reports the uv version, restores the uv cache and
the `.venv` cache, and configures the environment, in that order. Each bash step runs one phase of
`scripts/uv-setup.sh`; the install step hands it `version` through `INPUT_VERSION`, and no input
is interpolated into a `run` line.

## The Python version

<!-- claim: python-version-output -->
The `python-version` output is the version `python --version` prints, without the `Python`
prefix, such as `3.12.4`.

## Installing uv

<!-- claim: uv-kept-when-present -->
When `uv` is already on `PATH`, the action installs nothing and adds nothing to `PATH`.

<!-- claim: uv-installed-when-absent -->
When `uv` is not on `PATH`, the action runs the installer from `https://astral.sh/uv/install.sh`
when `version` is `latest` (the default), or from `https://astral.sh/uv/VERSION/install.sh`
otherwise, piping it to `sh`. It then adds `~/.local/bin` to `PATH` for the steps after it.

<!-- claim: version-is-data -->
`version` is used only in the installer's URL. A `version` holding quotes, spaces or `$(...)` is
never run as shell code.

## The uv version

<!-- claim: uv-version-output -->
The `version` output is the version `uv --version` prints, without the `uv` prefix, such as
`0.5.11`. The step looks in `~/.local/bin` first, so it reports the uv the install step put there.

## The environment

<!-- claim: uv-in-project -->
The action sets `UV_IN_PROJECT=true` in the environment of the steps after it.

## Known gaps

These describe the action as it is today; they are not guarantees, and changing them is a change of
behaviour for its own pull request.

- When `python` is not on `PATH`, the `python-version` step does not report `not-installed` as its
  fallback suggests: the shell's `command not found` message reaches the pipeline, so the output
  holds the second word of that message, followed by a stray `not-installed` line.
- `UV_IN_PROJECT` is not a variable uv reads; uv creates the project's `.venv` by default.
