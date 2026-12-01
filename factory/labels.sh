#!/usr/bin/env bash
# Creates or updates the factory's labels in each repo given, so its factory
# (or a factory that opens issues there) can label issues. Safe to run again:
# --force updates a label that already exists.
#
#   bash factory/labels.sh <owner/repo> [<owner/upstream-repo>...]
set -euo pipefail

if [ "$#" -eq 0 ]; then
  echo "usage: bash factory/labels.sh <owner/repo>..." >&2
  exit 1
fi

for repo in "$@"; do
  echo "== $repo"
  gh label create "factory"                --repo "$repo" --force --color 5319e7 --description "Bygges av programvarefabrikken"
  gh label create "factory:needs-info"     --repo "$repo" --force --color fbca04 --description "Fabrikken venter på svar fra den som skrev saken"
  gh label create "factory:needs-human"    --repo "$repo" --force --color d93f0b --description "Fabrikken trenger en beslutning fra et menneske"
  gh label create "factory:needs-upstream" --repo "$repo" --force --color 0e8a16 --description "Venter på saker i et repo vi er avhengige av"
  gh label create "factory:split"          --repo "$repo" --force --color 1d76db --description "Delt i undersaker som bygges hver for seg"
  gh label create "needs-improvement"      --repo "$repo" --force --color c5def5 --description "En metode over en terskel for kompleksitet, målt av fabrikken"
done
