#!/bin/bash -e

# Resolve script home
SOURCE="${BASH_SOURCE[0]}"
# resolve $SOURCE until the file is no longer a symlink
while [ -h "$SOURCE" ]; do
  SCRIPT_HOME="$( cd -P "$( dirname "$SOURCE" )" >/dev/null && pwd )"
  SOURCE="$(readlink "$SOURCE")"
  # if $SOURCE was a relative symlink, we need to resolve it relative to the path where the symlink file was located
  [[ $SOURCE != /* ]] && SOURCE="$SCRIPT_HOME/$SOURCE"
done
SCRIPT_HOME="$( cd -P "$( dirname "$SOURCE" )" >/dev/null && pwd )"

# Executed, not sourced: setup-all.sh sources this file, and codex/setup.sh's
# strict mode would otherwise leak into every setup that runs after it.
echo "-- Applying to claude env.."
"${SCRIPT_HOME}/claude/setup.sh"
echo "-- Applying to codex env.."
"${SCRIPT_HOME}/codex/setup.sh"
