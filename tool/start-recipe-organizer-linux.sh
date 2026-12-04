#!/bin/sh
set -eu
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
export XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}/recipe-organizer-linux-preview"
export XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}/recipe-organizer-linux-preview"
mkdir -p "$XDG_DATA_HOME" "$XDG_CONFIG_HOME"
exec "$here/recipe_organizer" "$@"
