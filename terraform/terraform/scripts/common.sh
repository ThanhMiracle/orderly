#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

select_env() {
  case "${1:-dev}" in
    dev|shared|staging|production) TARGET_ENV="${1:-dev}" ;;
    *) echo "ENV must be dev, shared, staging, or production." >&2; exit 2 ;;
  esac
  case "$TARGET_ENV" in
    staging|production)
      TARGET_DIR="$ROOT_DIR/dev"
      PLAN_FILE="$TARGET_DIR/$TARGET_ENV.tfplan"
      export TF_WORKSPACE="$TARGET_ENV"
      ;;
    *)
      TARGET_DIR="$ROOT_DIR/$TARGET_ENV"
      PLAN_FILE="$TARGET_DIR/tfplan"
      export TF_WORKSPACE=default
      ;;
  esac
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
  if [[ "$TARGET_ENV" != shared ]]; then
    if [[ ! -r "$VAR_FILE" ]]; then
      echo "Missing $VAR_FILE. Copy the corresponding .tfvars.example and set the environment values." >&2
      exit 1
    fi
    local secret_var_file="$ROOT_DIR/env/$TARGET_ENV.tfvars.secret"
    if [[ ! -r "$secret_var_file" ]]; then
      echo "Missing env/$TARGET_ENV.tfvars.secret. Define db_password there." >&2
      exit 1
    fi
    SECRET_VAR_ARGS=("-var-file=$secret_var_file")
  fi
}
