#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

select_env() {
  case "${1:-dev}" in
    dev|shared) TARGET_ENV="${1:-dev}" ;;
    *) echo "ENV must be dev or shared." >&2; exit 2 ;;
  esac
  TARGET_DIR="$ROOT_DIR/$TARGET_ENV"
  VAR_FILE="$ROOT_DIR/env/$TARGET_ENV.tfvars"
}

require_backend() {
  if [[ ! -f "$ROOT_DIR/env/backend.hcl" ]]; then
    echo "Missing env/backend.hcl. Run make bootstrap-state first." >&2
    exit 1
  fi
}
