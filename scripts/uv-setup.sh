#!/usr/bin/env bash
# The logic of p6m-actions/python-uv-setup, one phase per invocation:
#
#   uv-setup.sh python-version | install | uv-version | configure
#
# action.yml runs each phase as its own step, between the actions/setup-python and actions/cache
# steps it delegates to. Inputs arrive as INPUT_* environment variables, never interpolated into
# the script, so an input containing a quote or `$(...)` is data, not code:
#
#   INPUT_VERSION   the uv version to install when uv is not on PATH (default "latest")
#
# Outputs go to $GITHUB_OUTPUT, PATH additions to $GITHUB_PATH and environment to $GITHUB_ENV.
# The specification is docs/design/setup.md.
set -eo pipefail

version="${INPUT_VERSION-latest}"
phase="${1:-}"

case "$phase" in
  python-version)
    VERSION=$(python --version 2>&1 | cut -d' ' -f2 || echo "not-installed")
    echo "version=$VERSION" >> "$GITHUB_OUTPUT"
    ;;

  install)
    if ! command -v uv &> /dev/null; then
      if [[ "$version" == "latest" ]]; then
        curl -LsSf https://astral.sh/uv/install.sh | sh
      else
        curl -LsSf "https://astral.sh/uv/$version/install.sh" | sh
      fi

      # Add UV to PATH for current session
      export PATH="$HOME/.local/bin:$PATH"
      echo "$HOME/.local/bin" >> "$GITHUB_PATH"
    fi
    ;;

  uv-version)
    export PATH="$HOME/.local/bin:$PATH"
    VERSION=$(uv --version | cut -d' ' -f2)
    echo "version=$VERSION" >> "$GITHUB_OUTPUT"
    ;;

  configure)
    export PATH="$HOME/.local/bin:$PATH"
    echo "UV_IN_PROJECT=true" >> "$GITHUB_ENV"
    ;;

  *)
    echo "usage: uv-setup.sh python-version | install | uv-version | configure" >&2
    exit 2
    ;;
esac
