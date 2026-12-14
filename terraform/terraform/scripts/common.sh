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

load_secret_var_args() {
  SECRET_VAR_ARGS=()
  if [[ "$TARGET_ENV" == dev ]]; then
    local secret_var_file="$ROOT_DIR/env/dev.tfvars.secret"
    if [[ ! -r "$secret_var_file" ]]; then
      echo "Missing env/dev.tfvars.secret. Copy env/dev.tfvars.secret.example and set db_password." >&2
      exit 1
    fi
    SECRET_VAR_ARGS=("-var-file=$secret_var_file")
  fi
}
