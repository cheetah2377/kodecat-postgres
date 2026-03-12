#!/usr/bin/env bats

SCRIPTS_DIR="${BATS_TEST_DIRNAME}/../scripts"

@test "all scripts have valid shell syntax" {
  for script in "${SCRIPTS_DIR}"/*.sh; do
    run sh -n "$script"
    [ "$status" -eq 0 ]
  done
}

@test "all initdb scripts have valid syntax" {
  for script in "${BATS_TEST_DIRNAME}"/../initdb/*.sh; do
    if [ -f "$script" ]; then
      run sh -n "$script"
      [ "$status" -eq 0 ]
    fi
  done
}

@test "docker scripts have valid syntax" {
  for script in "${BATS_TEST_DIRNAME}"/../docker/*.sh; do
    if [ -f "$script" ]; then
      run sh -n "$script"
      [ "$status" -eq 0 ]
    fi
  done
}

@test "scripts start with proper shebang" {
  for script in "${SCRIPTS_DIR}"/*.sh; do
    run bash -c "head -1 '$script' | grep -qE '^#!/bin/(sh|bash|env)' || head -1 '$script' | grep -qE '^#!/usr/bin/env (sh|bash)'"
    [ "$status" -eq 0 ]
  done
}

@test "scripts use set -e or set -eu" {
  for script in "${SCRIPTS_DIR}"/*.sh; do
    # Skip library files (sourced, not executed) and archive/restore wrappers
    # (_pitr_archive.sh and _pitr_restore.sh use exec which propagates exit codes)
    case "$(basename "$script")" in
      _lib.sh|_pitr_archive.sh|_pitr_restore.sh) continue ;;
    esac
    grep -q 'set -e' "$script"
  done
}
