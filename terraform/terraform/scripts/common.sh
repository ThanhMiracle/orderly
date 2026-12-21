#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

select_env() {
  case "${1:-dev}" in
    dev|shared|oidc|staging|production) TARGET_ENV="${1:-dev}" ;;
    *) echo "ENV must be dev, shared, oidc, staging, or production." >&2; exit 2 ;;
  esac
  export TF_WORKSPACE=default
  export STATE_KEY="$TARGET_ENV/terraform.tfstate"
  ENVIRONMENT_VAR_ARGS=()
  case "$TARGET_ENV" in
    dev|staging|production) ENVIRONMENT_VAR_ARGS=("-var=state_environment=$TARGET_ENV") ;;
  esac
  if [[ "$TARGET_ENV" == staging || "$TARGET_ENV" == production ]]; then
    TARGET_DIR="$ROOT_DIR/dev"
    # Keep each backend and its saved plan separate when reusing the dev root.
    export TF_DATA_DIR="$TARGET_DIR/.terraform/$TARGET_ENV"
    PLAN_FILE="$TF_DATA_DIR/tfplan"
  else
    TARGET_DIR="$ROOT_DIR/$TARGET_ENV"
    export TF_DATA_DIR="$TARGET_DIR/.terraform"
    PLAN_FILE="$TARGET_DIR/tfplan"
  fi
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
  case "$TARGET_ENV" in
    shared|oidc) return 0 ;;
  esac
  if [[ ! -r "$VAR_FILE" ]]; then
    echo "Missing $VAR_FILE. Copy the corresponding .tfvars.example and set the environment values." >&2
    exit 1
  fi
  local secret_var_file="$ROOT_DIR/env/$TARGET_ENV.tfvars.secret"
  if [[ ! -r "$secret_var_file" ]]; then
    echo "Missing env/$TARGET_ENV.tfvars.secret. Define db_password and admin_password there." >&2
    exit 1
  fi
  SECRET_VAR_ARGS=("-var-file=$secret_var_file")
}
