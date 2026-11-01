#!/bin/sh
# Builds, tests and deploys ledger-api, asking before production.
echo "Building ledger-api"
sleep 1
echo "Running 128 tests"
sleep 2
echo "All 128 tests passed"
# The recording's cue: the question comes when the take is rolling.
while [ ! -e "$HOME/.cue" ]; do sleep 0.2; done
rm -f "$HOME/.cue"
printf '\033]7501;state=blocked:app=deploy:kind=question:msg=%s\007' "$(printf 'Deploy ledger-api to production?' | base64)"
printf 'Deploy ledger-api to production? [y/N] '
read -r answer
