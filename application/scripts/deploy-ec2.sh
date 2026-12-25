#!/usr/bin/env bash
# Run as root via SSM. The runner supplies the pinned images and Compose files.
set -euo pipefail
set +x
umask 077
export AWS_REGION=${1:?} AWS_DEFAULT_REGION=${1:?} APP_ENV=${2:?}
mode=${3:?}
export LOG_GROUP=${4:?} COMPOSE_DISABLE_ENV_FILE=1
payload=${5:?}
unset COMPOSE_ENV_FILES
[[ "$APP_ENV" =~ ^(dev|staging|production)$ ]]
[[ "$mode" =~ ^(current|previous|apply|migrate|check|seed)$ ]]
if [[ "$mode" == seed && "$APP_ENV" == production ]]; then
  echo 'Seed-only is available on dev and staging.' >&2
  exit 2
fi
install -d -m 700 /opt/orderly/releases
cd /opt/orderly
exec 9>deploy.lock
flock -w 60 9
if [[ "$mode" == current || "$mode" == previous ]]; then
  python3 - "$mode" <<'PYTHON'
import json, pathlib, re, sys

def deployment_id(value):
    # Pre-existing EC2 installations refer to the previous local directory by a run path.
    name = pathlib.Path(value).name.removesuffix(".json")
    if not re.fullmatch(r"[0-9]+-[0-9]+", name):
        sys.exit("Invalid local deployment ID")
    return name

current = pathlib.Path("current")
if not current.is_symlink():
    print("null")
    sys.exit(0)
doc = json.loads((current / "manifest.json").read_text())
if current.readlink() != pathlib.Path("releases") / deployment_id(doc["deployment"]):
    sys.exit("Current deployment mismatch")
if sys.argv[1] == "previous":
    if not doc.get("previous"):
        print("null")
        sys.exit(0)
    previous = deployment_id(doc["previous"])
    path = pathlib.Path("releases") / previous / "manifest.json"
    if not path.exists():
        print("null")
        sys.exit(0)
    doc = json.loads(path.read_text())
    if doc["deployment"] != previous:
        sys.exit("Previous deployment mismatch")
fields = ("environment", "release", "deployment", "backend_image", "web_image",
          "compose_revision", "config_secret_id", "config_secret_version")
print(json.dumps({**{k: doc[k] for k in fields},
                  "tracked": doc.get("tracked", False),
                  "previous": deployment_id(doc["previous"]) if doc.get("previous") else None}))
PYTHON
  exit 0
fi
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
token=$(curl -fsS -X PUT http://169.254.169.254/latest/api/token -H 'X-aws-ec2-metadata-token-ttl-seconds: 60')
INSTANCE_ID=$(curl -fsS -H "X-aws-ec2-metadata-token: $token" http://169.254.169.254/latest/meta-data/instance-id)
export INSTANCE_ID

base64 --decode <<<"$payload" >"$scratch/manifest.json"
settings=$(python3 - "$scratch" "$APP_ENV" <<'PY'
import hashlib, json, pathlib, re, sys
root = pathlib.Path(sys.argv[1])
doc = json.loads((root / "manifest.json").read_text())
if doc["environment"] != sys.argv[2]:
    sys.exit("Wrong environment")
for name, field, pattern in (
    ("APP_VERSION", "release", r"[0-9a-f]{40}-[0-9]+-[0-9]+"),
    ("BACKEND_IMAGE", "backend_image", r"[0-9]{12}\.dkr\.ecr\.[a-z0-9-]+\.amazonaws\.com/[a-z0-9/_-]+-backend@sha256:[a-f0-9]{64}"),
    ("WEB_IMAGE", "web_image", r"[0-9]{12}\.dkr\.ecr\.[a-z0-9-]+\.amazonaws\.com/[a-z0-9/_-]+-web@sha256:[a-f0-9]{64}"),
    ("APP_CONFIG_SECRET_ID", "config_secret_id", r"arn:aws:secretsmanager:[a-z0-9-]+:[0-9]{12}:secret:[\w/+=.@-]+"),
    ("APP_CONFIG_SECRET_VERSION", "config_secret_version", r"[a-zA-Z0-9-]{32,64}"),
    ("SEED_DEMO_DATA", "seed", r"true|false|"),
    ("DEPLOY_ID", "deployment", r"[0-9]+-[0-9]+"),
):
    if not re.fullmatch(pattern, doc[field]):
        sys.exit("Invalid " + field)
    print(name + "=" + doc[field])
digest = hashlib.sha256()
for name in ("docker-compose.ec2.yml", "docker-compose.release.yml"):
    content = doc["compose"][name].encode()
    digest.update(content)
    (root / name).write_bytes(content)
if digest.hexdigest() != doc["compose_revision"]:
    sys.exit("Invalid Compose revision")
PY
)
while IFS= read -r assignment; do export "${assignment?}"; done <<< "$settings"
: "${DEPLOY_ID:?}" "${APP_VERSION:?}" "${APP_CONFIG_SECRET_VERSION:?}"
echo "Host $INSTANCE_ID mode=$mode release=$APP_VERSION deployment=$DEPLOY_ID"
if [[ "$mode" != migrate ]]; then export SEED_DEMO_DATA=false; fi
if [[ "$APP_ENV" == production && "$SEED_DEMO_DATA" != false ]]; then exit 78; fi
if ! APP_PORT=$(aws secretsmanager get-secret-value --secret-id "$APP_CONFIG_SECRET_ID" \
    --version-id "$APP_CONFIG_SECRET_VERSION" --query SecretString --output text |
    python3 -c '
import json, os, sys
c = json.load(sys.stdin)
if c["AWS_DEFAULT_REGION"] != os.environ["AWS_REGION"]:
    sys.exit("Invalid region")
if os.environ["APP_ENV"] == "production":
    if c["SEED_DEMO_DATA"] != "false":
        sys.exit("Production cannot seed demo data")
    allow_http = c.get("ALLOW_HTTP", "false")
    expected_cookie_secure = {"true": "false", "false": "true"}.get(allow_http)
    if expected_cookie_secure is None or c["COOKIE_SECURE"] != expected_cookie_secure:
        sys.exit("COOKIE_SECURE must match the configured ALB protocol")
port = int(c["APP_PORT"])
if not 1 <= port <= 65535:
    sys.exit("Invalid port")
print(port)'); then exit 78; fi
export APP_PORT
dir="releases/$DEPLOY_ID"
if [[ "$mode" == seed || "$mode" == migrate ]]; then dir="$scratch"; fi
compose() {
  docker compose -p orderly-aws -f "$dir/docker-compose.ec2.yml" -f "$dir/docker-compose.release.yml" "$@"
}
ready() {
  local host
  for host in api-a:8000 api-b:8000 127.0.0.1; do
    compose exec -T web wget -q -T 5 -O - "http://$host/api/ready" |
      python3 -c 'import json,sys; x=json.load(sys.stdin); sys.exit(x.get("status")!="ok" or x.get("version")!=sys.argv[1])' "$APP_VERSION" || return 1
  done
  # Check schema compatibility through the deployed code without using Redis's menu cache.
  compose exec -T worker python /app/load_secrets.py python -c '
from orderly import db
from orderly.routers.menu import _load_menu
db.pool.open(wait=True, timeout=10)
try:
    _load_menu()
finally:
    db.pool.close()' || return 1
  # docker exec bypasses ENTRYPOINT. Load the same pinned configuration explicitly.
  compose exec -T worker python /app/load_secrets.py python -m orderly.worker probe
}
if [[ "$mode" == check ]]; then
  [[ "$(readlink current)" == "$dir" ]]
  ready
  exit 0
fi
if [[ "$mode" == apply ]]; then
  mkdir -p "$dir"
  cp "$scratch/"*.yml "$scratch/manifest.json" "$dir/"
fi
compose --profile migration config --quiet
registry=${BACKEND_IMAGE%%/*}
aws ecr get-login-password | docker --config "$scratch" login --username AWS --password-stdin "$registry"
docker --config "$scratch" pull "$BACKEND_IMAGE"
if [[ "$mode" == seed ]]; then
  seed_args=()
  if [[ "$APP_ENV" == staging ]]; then
    seed_args=(--staging-menu)
  fi
  compose run --rm --no-deps migrate python -m orderly.seed "${seed_args[@]}"
  exit 0
fi
docker --config "$scratch" pull "$WEB_IMAGE"
if [[ "$mode" == migrate ]]; then
  compose run --rm --no-deps migrate
  exit 0
fi
[[ "$mode" == apply ]]
compose stop -t 60 worker
compose up -d --no-build --pull never --force-recreate api-a api-b worker web
deadline=$((SECONDS+180))
until ready; do
  if (( SECONDS >= deadline )); then echo 'Readiness failed' >&2; exit 1; fi
  sleep 3
done
compose exec -T web touch /tmp/orderly-ready
ln -sfn "$dir" current.next
mv -Tf current.next current
touch "$dir"
# Only prune app-owned references outside the most recent three deployments.
python3 - <<'PY'
import json, pathlib, shutil, subprocess
paths = sorted(pathlib.Path("releases").glob("*/manifest.json"), key=lambda p: p.parent.stat().st_mtime_ns, reverse=True)
def images(paths):
    return {json.loads(p.read_text())[k] for p in paths for k in ("backend_image","web_image")}
for ref in images(paths[3:]) - images(paths[:3]):
    subprocess.run(["docker","image","rm",ref], check=False)
for path in paths[3:]:
    shutil.rmtree(path.parent)
PY
