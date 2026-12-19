# Orderly CD Pipeline — Giải thích hai Bash script

> Tài liệu lịch sử về bản triển khai một máy. Với pipeline hiện tại, xem [hướng dẫn rollback](application/CI_CD_FLOW.md#5-rollback-và-sự-cố). Runner điều phối bằng `rollout.py`, tra lịch sử trong SSM Parameter Store và khôi phục đúng phiên bản cấu hình đã ghim.

Tài liệu giải thích cách `send-release.sh` và `deploy-ec2.sh` phối hợp để tự động triển khai ứng dụng Orderly từ Amazon ECR lên private EC2 bằng GitHub Actions, AWS Systems Manager (SSM), AWS Secrets Manager và Docker Compose.

## Mục lục

- [1. Tổng quan](#1-tổng-quan)
- [2. Script send-release.sh](#2-script-send-releasesh)
- [3. Script deploy-ec2.sh](#3-script-deploy-ec2sh)
- [4. Ví dụ deployment thực tế](#4-ví-dụ-deployment-thực-tế)
- [5. So sánh hai script](#5-so-sánh-hai-script)
- [6. IAM và điều kiện hoạt động](#6-iam-và-điều-kiện-hoạt-động)
- [7. Kiểm tra và troubleshooting](#7-kiểm-tra-và-troubleshooting)
- [8. Hạn chế và hướng cải thiện](#8-hạn-chế-và-hướng-cải-thiện)
- [9. Tóm tắt](#9-tóm-tắt)

---

## 1. Tổng quan

Hai file có trách nhiệm khác nhau:

| File | Nơi chạy | Vai trò |
| --- | --- | --- |
| `scripts/send-release.sh` | GitHub Actions Runner | Deployment Orchestrator: gửi yêu cầu triển khai và giám sát kết quả. |
| `scripts/deploy-ec2.sh` | EC2, dưới quyền root qua SSM | Deployment Executor: triển khai ứng dụng, kiểm tra và rollback khi cần. |

Trước khi hai script chạy, GitHub Actions đã kiểm thử ứng dụng, build Docker image, xác thực AWS bằng OIDC, tạo release tag dạng `v0.x` và push hai image backend/web lên Amazon ECR.

### Luồng triển khai

```mermaid
flowchart TD
    A[GitHub Actions: CI passed] --> B[Build and push images to ECR]
    B --> C[send-release.sh on GitHub Runner]
    C --> D[AWS SSM Run Command]
    D --> E[deploy-ec2.sh on private EC2]
    E --> F[Acquire deployment lock]
    F --> G[Read and validate Secrets Manager config]
    G --> H[Pull backend and web images from ECR]
    H --> I[Save release Compose files]
    I --> J[Docker Compose up]
    J --> K{Startup and readiness passed?}
    K -->|Yes| L[Update current link and clean up old images]
    K -->|No| M[Attempt rollback to previous release]
    L --> N[SSM Success]
    M --> O[SSM Failed]
    N --> P[GitHub Actions success]
    O --> Q[GitHub Actions failure]
```

Sơ đồ trên tập trung vào luồng chính; các lỗi trước khi khởi chạy container cũng có thể làm script dừng ngay mà không cần rollback.

**Điểm quan trọng:** GitHub Runner không cần SSH trực tiếp vào EC2. EC2 có thể nằm trong private subnet, không có public IP và không cần mở inbound port 22, miễn là SSM Agent và kết nối tới các dịch vụ AWS được cấu hình đúng.

---

## 2. Script `send-release.sh`

**Vai trò:** Điều phối và giám sát deployment từ GitHub Actions. Script không trực tiếp tạo Docker container.

### 2.1. Kiểm soát lỗi và kiểm tra biến bắt buộc

```bash
#!/usr/bin/env bash
set -euo pipefail

: "${APP_CONFIG_SECRET_ID:?APP_CONFIG_SECRET_ID is required}"
```

| Cú pháp | Ý nghĩa |
| --- | --- |
| `set -e` | Dừng khi có lỗi chưa được xử lý (có ngoại lệ trong các cấu trúc điều kiện). |
| `set -u` | Báo lỗi khi sử dụng biến chưa được khai báo. |
| `set -o pipefail` | Pipeline trả trạng thái lỗi nếu một command trong pipeline thất bại. |
| `${VAR:?message}` | Dừng nếu biến chưa được khai báo hoặc có giá trị rỗng. |
| `:` | Bash builtin không làm gì; dùng ở đây để kiểm tra biến thông qua parameter expansion. |

`APP_CONFIG_SECRET_ID` là tên hoặc ARN của application config secret, không phải nội dung bí mật của secret đó.

### 2.2. Đóng gói script và Compose files

```bash
parameters=$(jq -n \
  --rawfile script scripts/deploy-ec2.sh \
  --rawfile compose docker-compose.ec2.yml \
  --rawfile override docker-compose.release.yml \
  --arg region "$AWS_REGION" \
  --arg tag "$RELEASE_TAG" \
  --arg prefix "$ECR_REPOSITORY_PREFIX" \
  --arg seed "${SEED_DEMO_DATA:-}" \
  --arg secret_id "$APP_CONFIG_SECRET_ID" '
    ([
      $script,
      "deploy-ec2",
      $region,
      $tag,
      $prefix,
      $compose,
      $override,
      $seed,
      $secret_id
    ] | @sh) as $args |
    {
      commands: ["/bin/bash -c " + $args],
      executionTimeout: ["900"]
    }
  ')
```

- `jq -n`: tạo JSON mới mà không cần đọc JSON từ stdin.
- `--rawfile`: đọc toàn bộ nội dung file thành chuỗi.
- `--arg`: truyền biến Bash vào jq dưới dạng chuỗi.
- `@sh`: escape các chuỗi để sử dụng làm đối số shell, giữ được dấu nháy và ký tự đặc biệt.
- `commands`: danh sách lệnh mà SSM sẽ thực thi trên EC2.
- `executionTimeout`: giới hạn thời gian thực thi remote script là 900 giây.

Nhờ cách này, EC2 không cần clone repository hoặc nhận file qua SCP. Nội dung script và hai Compose file được truyền trực tiếp qua SSM Run Command.

### 2.3. Các tham số được gửi đến EC2

Command tạo ra có cấu trúc tương đương:

```bash
/bin/bash -c '<deploy-ec2.sh content>' deploy-ec2 \
  '<region>' '<release-tag>' '<ecr-prefix>' \
  '<compose-content>' '<override-content>' '<seed>' '<secret-id>'
```

| Tham số Bash | Giá trị |
| --- | --- |
| `$0` | `deploy-ec2` — tên quy ước của shell command. |
| `$1` | AWS Region, ví dụ `ap-southeast-1`. |
| `$2` | Release tag, ví dụ `v0.4`. |
| `$3` | ECR repository prefix. |
| `$4` | Nội dung `docker-compose.ec2.yml`. |
| `$5` | Nội dung `docker-compose.release.yml`. |
| `$6` | Giá trị override `SEED_DEMO_DATA`. |
| `$7` | `APP_CONFIG_SECRET_ID`. |

Trong `bash -c`, đối số ngay sau chuỗi command được gán cho `$0`, vì vậy `deploy-ec2` ở trên là cần thiết để region bắt đầu tại `$1`.

### 2.4. Gửi command thông qua AWS SSM

```bash
command_id=$(aws ssm send-command \
  --region "$AWS_REGION" \
  --document-name AWS-RunShellScript \
  --instance-ids "$INSTANCE_ID" \
  --timeout-seconds 120 \
  --parameters "$parameters" \
  --query Command.CommandId \
  --output text)

echo "SSM command $command_id"
```

| Option | Tác dụng |
| --- | --- |
| `--document-name AWS-RunShellScript` | Sử dụng SSM Document để chạy shell command trên Linux. |
| `--instance-ids` | Xác định EC2 instance đích. |
| `--timeout-seconds 120` | Timeout liên quan đến việc command được bắt đầu thực thi; khác với execution timeout 900 giây. |
| `--parameters` | Truyền nội dung command và tham số thực thi. |
| `--query Command.CommandId` | Chỉ lấy ID của command. |

SSM Agent trên EC2 nhận lệnh và thực thi script. GitHub Runner nhận `command_id` để theo dõi.

### 2.5. Theo dõi kết quả deployment (polling)

```bash
for attempt in {1..210}; do
  if ! result=$(aws ssm get-command-invocation \
    --region "$AWS_REGION" \
    --command-id "$command_id" \
    --instance-id "$INSTANCE_ID" \
    --query '[Status,ResponseCode]' \
    --output text 2>&1); then

    if [[ "$result" == *InvocationDoesNotExist* \
      && "$attempt" -le 6 ]]; then
      sleep 5
      continue
    fi

    echo "$result" >&2
    exit 1
  fi

  read -r status code <<< "$result"

  case "$status" in
    Success)
      echo "Deployed $RELEASE_TAG"
      exit 0
      ;;
    Pending|InProgress|Delayed)
      sleep 5
      ;;
    *)
      if [[ "$code" == 78 ]]; then
        echo "::error::Unable to load application configuration from AWS Secrets Manager." >&2
      fi
      echo "Deployment $status (exit $code)." >&2
      echo "See SSM command $command_id for logs." >&2
      exit 1
      ;;
  esac
done

echo "Timed out waiting for SSM command $command_id" >&2
exit 1
```

Cứ khoảng 5 giây, script kiểm tra trạng thái command trên EC2.

| SSM status | Hành động |
| --- | --- |
| `Pending` | Tiếp tục chờ. |
| `InProgress` | Tiếp tục chờ. |
| `Delayed` | Tiếp tục chờ. |
| `Success` | Trả `exit 0` cho GitHub Actions. |
| `Failed`, `TimedOut`, `Cancelled` hoặc trạng thái không được xử lý riêng | Trả `exit 1` cho GitHub Actions. |

`InvocationDoesNotExist` có thể xuất hiện trong những giây đầu sau khi gửi command. Script cho phép retry nếu lỗi này xảy ra trong sáu lần kiểm tra đầu tiên.

Exit code `78` được sử dụng để thông báo lỗi application configuration (secret bị thiếu, không đọc được hoặc có dữ liệu không hợp lệ).

### 2.6. Các giới hạn thời gian

| Thành phần | Giá trị |
| --- | --- |
| SSM send-command timeout | 120 giây |
| SSM execution timeout | 900 giây (15 phút) |
| Polling | Tối đa 210 lần, mỗi lần chờ 5 giây nếu chưa xong |
| GitHub job deploy timeout | 25 phút, bao gồm cả build và push image |

Thời gian polling tối đa theo các lần sleep là 1.050 giây (17 phút 30 giây), chưa tính thời gian gọi API. Nếu runner timeout hoặc bị hủy, script không chủ động hủy SSM command đang chạy trên EC2.

**Tóm lại:** `send-release.sh` gửi yêu cầu triển khai và chuyển kết quả thực thi trên EC2 thành trạng thái success hoặc failure của GitHub Actions.

---

## 3. Script `deploy-ec2.sh`

**Vai trò:** Thực hiện deployment trên EC2 dưới quyền root thông qua SSM. Đây là script trực tiếp thay đổi Docker container của ứng dụng.

### 3.1. Thiết lập bảo mật và nhận tham số

```bash
#!/usr/bin/env bash
set -euo pipefail
set +x
umask 077

region=${1:?AWS region is required}
tag=${2:?Release tag is required}
prefix=${3:?ECR repository prefix is required}
seed_override=${6:-}
secret_id=${7:-}

if [[ -z "$secret_id" ]]; then
  echo "APP_CONFIG_SECRET_ID is required (argument 7)." >&2
  exit 78
fi

[[ "$tag" =~ ^(v0\.(0|[1-9][0-9]*)|[0-9a-f]{40}-[0-9]+-[0-9]+)$ ]]

case "$seed_override" in
  true|false|"") ;;
  *) echo "SEED_DEMO_DATA must be true or false." >&2; exit 1 ;;
esac
```

- `set +x`: tắt shell tracing, giúp hạn chế lộ biến nhạy cảm trong log.
- `umask 077`: file mới thường có quyền `600`, thư mục mới thường có quyền `700` (nếu chương trình yêu cầu quyền mặc định tương ứng).
- Regex chỉ chấp nhận release tag dạng `v0.x` không có số 0 thừa ở đầu, hoặc tag cũ dạng Git SHA 40 ký tự + run ID + attempt.
- `seed_override` chỉ được là `true`, `false` hoặc chuỗi rỗng.

### 3.2. Thiết lập môi trường AWS và Compose

```bash
export AWS_REGION="$region" AWS_DEFAULT_REGION="$region" APP_CONFIG_SECRET_ID="$secret_id"
export COMPOSE_DISABLE_ENV_FILE=1
unset COMPOSE_ENV_FILES
```

Script sử dụng đúng AWS region và secret ID được gửi từ GitHub Actions.

`COMPOSE_DISABLE_ENV_FILE=1` vô hiệu hóa việc tự động đọc file `.env` mặc định. `unset COMPOSE_ENV_FILES` bỏ cấu hình đường dẫn env file thông qua biến đó. Các `env_file:` khai báo trực tiếp trong Compose, nếu có, không tự động bị vô hiệu hóa bởi thiết lập này.

### 3.3. Khóa deployment bằng flock

```bash
mkdir -p /opt/orderly
cd /opt/orderly
exec 9>deploy.lock
flock -w 30 9
```

`exec 9>deploy.lock` mở file `deploy.lock` bằng file descriptor số 9. `flock -w 30 9` lấy exclusive lock, chờ tối đa 30 giây.

Ví dụ: deployment A đang giữ lock. Deployment B đến sau phải chờ; nếu sau 30 giây vẫn chưa lấy được lock, deployment B thất bại.

Pipeline có hai lớp chống concurrent deployment:

| Lớp | Công cụ | Phạm vi |
| --- | --- | --- |
| GitHub Actions | `concurrency: orderly-ec2-dev` | Các job deploy trong cùng concurrency group của repository. |
| EC2 | Linux `flock` | Các script dùng chung file lock trên host. |

### 3.4. Xác định release thành công gần nhất

```bash
previous=""
legacy_rollback=false
if [[ -L current ]]; then
  previous=$(basename "$(readlink current)")
  if ! grep -q 'APP_CONFIG_SECRET_ID' current/docker-compose.ec2.yml; then
    legacy_rollback=true
  fi
fi
```

Ví dụ cấu trúc thư mục trên EC2:

```text
/opt/orderly/
├── deploy.lock
├── current -> releases/v0.3
└── releases/
    ├── v0.2/
    └── v0.3/
        ├── docker-compose.ec2.yml
        ├── docker-compose.release.yml
        └── image-prefix
```

- `[[ -L current ]]`: kiểm tra `current` có phải symbolic link không.
- `readlink current`: đọc đích của symbolic link, ví dụ `releases/v0.3`.
- `basename`: lấy tên cuối cùng, ví dụ `v0.3`.
- `legacy_rollback`: phát hiện release cũ không sử dụng cơ chế `APP_CONFIG_SECRET_ID` dựa trên nội dung Compose chính, để export thêm những biến cần thiết khi rollback.

`current` ghi nhận release đã deploy thành công gần nhất; nó không trực tiếp chuyển hướng traffic.

### 3.5. Đọc và kiểm tra AWS Secrets Manager

```bash
aws secretsmanager get-secret-value --region "$region" --secret-id "$secret_id" \
  --output json --no-cli-pager
```

Kết quả được truyền qua stdin cho đoạn Python trong script. Python đọc `SecretString` thành JSON, lấy `VersionId` và kiểm tra các field cần thiết.

Ví dụ application configuration (chỉ minh họa, không phải giá trị secret thực tế):

```json
{
  "APP_PORT": "80",
  "APP_SECRET_ID": "orderly-app-secret",
  "MEDIA_BUCKET": "orderly-dev-media",
  "REDIS_URL": "rediss://example-cache:6379",
  "COOKIE_SECURE": "true",
  "SEED_DEMO_DATA": "false",
  "AWS_DEFAULT_REGION": "ap-southeast-1"
}
```

| Field | Vai trò / validation |
| --- | --- |
| `APP_PORT` | Port ứng dụng trên host; phải là chuỗi số hợp lệ từ 1 đến 65535. |
| `APP_SECRET_ID` | Tham chiếu tới secret bổ sung của ứng dụng; không được trống. |
| `MEDIA_BUCKET` | S3 bucket chứa media; không được trống. |
| `REDIS_URL` | URL kết nối Redis/ElastiCache; không được trống. |
| `COOKIE_SECURE` | Phải là chuỗi `true` hoặc `false`. |
| `SEED_DEMO_DATA` | Phải là chuỗi `true` hoặc `false`. |
| `AWS_DEFAULT_REGION` | Phải khớp region triển khai. |
| `VersionId` (metadata từ AWS) | Phải là chuỗi không rỗng và không chứa ký tự xuống dòng hoặc NUL. |

Nếu đọc secret hoặc validation thất bại, script dừng với exit code 78 trước khi thay thế các container đang chạy.

Validation chỉ kiểm tra cấu trúc và giá trị cơ bản; chưa chứng minh được kết nối RDS, Redis hoặc S3 thực sự hoạt động.

### 3.6. Secret version pinning

Đoạn Python xuất ra các biến cần cho host:

```python
print(f"APP_PORT={int(port)}")
print(f"APP_CONFIG_SECRET_VERSION={version}")
```

Nếu cần tương thích release cũ, Python còn xuất `APP_SECRET_ID`, `MEDIA_BUCKET`, `REDIS_URL` và `COOKIE_SECURE`.

Bash nhận kết quả và export các biến:

```bash
while IFS= read -r assignment; do
  export "${assignment?}"
done <<< "$config_exports"
unset config_exports assignment

export SEED_DEMO_DATA="$seed_override"
```

- `IFS=` và `read -r`: đọc nguyên từng dòng, không xử lý backslash như escape.
- `export "${assignment?}"`: export từng cặp `KEY=value` mà không cần dùng `eval`.
- `unset`: xóa biến tạm sau khi xử lý.

Tại sao cần pin version? Nếu Terraform cập nhật application config secret trong lúc deployment đang diễn ra, API A và API B có thể đọc hai phiên bản khác nhau nếu mỗi container tự lấy bản mới nhất.

```mermaid
flowchart TD
    S[Secrets Manager: Version A] --> P[Pin APP_CONFIG_SECRET_VERSION=A]
    P --> A[API A: Version A]
    P --> B[API B: Version A]
    P --> W[Worker: Version A]
```

Điều này chỉ đảm bảo khi Compose truyền biến và backend entrypoint thực sự sử dụng `VersionId` để đọc secret. Những secret khác như database credentials không tự động được pin theo.

`SEED_DEMO_DATA` rỗng có nghĩa là entrypoint dự kiến dùng giá trị mặc định từ secret; `true` và `false` là override. Không nên bật seed demo data trên production nếu nó tạo tài khoản với mật khẩu đã biết.

### 3.7. Đăng nhập Amazon ECR và pull image

```bash
registry=${prefix%%/*}
[[ "$registry" =~ ^[0-9]{12}\.dkr\.ecr\.[a-z0-9-]+\.amazonaws\.com$ ]]
scratch=$(mktemp -d ./deploy.XXXXXXXX)
trap 'rm -rf -- "$scratch"' EXIT

aws ecr get-login-password --region "$region" |
  docker --config "$scratch" login --username AWS --password-stdin "$registry"
for service in backend web; do
  docker --config "$scratch" pull "$prefix-$service:$tag"
done
```

- `${prefix%%/*}`: tách hostname registry ra khỏi repository prefix.
- `mktemp -d`: tạo thư mục tạm chứa Docker authentication config.
- `trap ... EXIT`: dọn thư mục tạm khi Bash thoát theo cách cho phép trap thực thi.
- `--password-stdin`: nhận ECR login token từ stdin thay vì đưa token trực tiếp vào command line.
- EC2 dùng IAM instance role của chính nó để đăng nhập ECR; không dùng AWS credentials của GitHub Runner.

Ví dụ image được pull:

```text
<registry>/lab-oderly-dev-backend:v0.4
<registry>/lab-oderly-dev-web:v0.4
```

Cả hai image được tải về trước khi Compose thay đổi các container hiện tại. Nếu pull thất bại, script sẽ dừng.

### 3.8. Lưu cấu hình riêng cho từng release

```bash
mkdir -p "releases/$tag"
printf '%s' "$4" > "releases/$tag/docker-compose.ec2.yml"
printf '%s' "$5" > "releases/$tag/docker-compose.release.yml"
echo "$prefix" > "releases/$tag/image-prefix"
```

Script lưu snapshot của hai Compose file và repository prefix vào thư mục tương ứng với tag. Khi rollback, nó có thể đọc lại Compose file của release trước, thay vì sử dụng cấu hình của release mới.

### 3.9. Hàm release_compose

```bash
release_compose() {
  local version=$1
  shift
  local repository
  repository=$(<"releases/$version/image-prefix")
  ECR_REPOSITORY_PREFIX="$repository" RELEASE_TAG="$version" APP_VERSION="${version%%-*}" docker compose \
    -p orderly-aws \
    -f "releases/$version/docker-compose.ec2.yml" \
    -f "releases/$version/docker-compose.release.yml" "$@"
}
```

| Thành phần | Ý nghĩa |
| --- | --- |
| `local version=$1` | Lấy release cần thao tác. |
| `shift` | Bỏ argument đầu tiên để giữ lại các argument dành cho Compose. |
| `repository=$(<...)` | Đọc repository prefix đã lưu trong release. |
| `RELEASE_TAG="$version"` | Chọn đúng image tag. |
| `APP_VERSION="${version%%-*}"` | Với tag mới trả về `v0.x`; với tag cũ trả về Git commit SHA. |
| `-p orderly-aws` | Luôn sử dụng cùng Compose project. |
| Hai option `-f` | Merge cấu hình Compose chính với cấu hình release. |
| `"$@"` | Truyền tiếp các đối số còn lại, ví dụ `ps` hoặc `up -d`. |

Ví dụ:

```bash
release_compose v0.4 ps
```

Hàm sẽ sử dụng đúng file Compose và image tag của `v0.4` để thực hiện lệnh `ps`.

### 3.10. Validate và khởi chạy Docker Compose

```bash
release_compose "$tag" config --quiet
```

Lệnh trên kiểm tra cấu hình Compose trước khi deployment. Nếu lỗi, script dừng ngay.

Trong hàm `start_release`, script thực hiện:

```bash
release_compose "$version" up -d --no-build --pull never --force-recreate || return 1
```

| Option | Tác dụng |
| --- | --- |
| `-d` | Chạy container ở chế độ detached. |
| `--no-build` | Không build image trên EC2. |
| `--pull never` | Chỉ sử dụng image đã có trên EC2. |
| `--force-recreate` | Tạo lại container kể cả khi cấu hình không thay đổi. |
| `|| return 1` | Trả lỗi từ hàm nếu Compose không khởi chạy thành công. |

Vì project name vẫn là `orderly-aws`, release mới cập nhật stack hiện tại thay vì tạo stack độc lập cho mỗi version. Đây là **in-place deployment**.

```text
Trước deploy: web:v0.3 | api-a:v0.3 | api-b:v0.3 | worker:v0.3
                            |
                            v
                Docker Compose force-recreate
                            |
                            v
Sau deploy:   web:v0.4 | api-a:v0.4 | api-b:v0.4 | worker:v0.4
```

Các version trên biểu thị release của từng service; API A, API B và worker dự kiến dùng chung backend image theo cấu hình Compose.

### 3.11. Readiness check

```bash
start_release() {
  local version=$1
  release_compose "$version" up -d --no-build --pull never --force-recreate || return 1
  local deadline=$((SECONDS + 120))
  while (( SECONDS < deadline )); do
    # shellcheck disable=SC2016
    if release_compose "$version" exec -T web sh -ec '
      for host in api-a:8000 api-b:8000 127.0.0.1; do
        wget -q -T 5 -O - "http://$host/api/ready" | grep -Fq "\"version\":\"$1\""
      done
    ' sh "${version%%-*}" &&
      release_compose "$version" ps --status running --services | grep -Fxq worker; then
      return 0
    fi
    sleep 3
  done
  return 1
}
```

Docker container running không có nghĩa ứng dụng đã sẵn sàng nhận request. Script kiểm tra thêm:

| Thành phần | Kiểm tra |
| --- | --- |
| API A | `http://api-a:8000/api/ready` |
| API B | `http://api-b:8000/api/ready` |
| Web / Nginx | `http://127.0.0.1/api/ready` từ bên trong web container |
| Worker | Có tên `worker` trong danh sách service đang running |

`docker compose exec -T web` thực thi command trong web container mà không cấp TTY. `wget -q -T 5 -O -` truy vấn endpoint, đưa response về stdout; `grep -Fq` tìm chuỗi version mong muốn, ví dụ:

```json
{"status":"ready","version":"v0.4"}
```

Hàm trả `0` khi tất cả kiểm tra được thực hiện thành công, hoặc trả `1` nếu không đạt trước khi hết khoảng thời gian readiness. Vòng lặp kiểm tra lại sau mỗi lần chờ 3 giây; các command đang thực thi có thể làm tổng thời gian vượt mốc 120 giây.

Lưu ý: readiness hiện dựa vào chuỗi JSON chính xác (`"version":"v0.4"`), không phải JSON parser. Worker running cũng chưa chứng minh worker xử lý được job. Probe nội bộ chưa kiểm tra ALB hoặc khả năng truy cập từ Internet.

### 3.12. Automatic rollback

```bash
release_compose "$tag" config --quiet
if ! start_release "$tag"; then
  echo "Release $tag failed to start or become ready." >&2
  if [[ -n "$previous" && "$previous" != "$tag" ]]; then
    echo "Restoring $previous with the current database schema and configuration." >&2
    SEED_DEMO_DATA=false start_release "$previous" || { echo "Rollback failed." >&2; exit 1; }
    echo "Restored $previous." >&2
  fi
  exit 1
fi
```

Nếu Compose không thể khởi chạy release mới hoặc readiness check thất bại, script thử sử dụng release thành công gần nhất.

Ví dụ: `v0.3` đang chạy, `v0.4` thất bại, script thử start lại `v0.3` với Compose files và image cũ. Demo data seeding bị tắt khi rollback.

Rollback thành công vẫn trả `exit 1` vì deployment của release mới thất bại. Nếu không có release cũ, hoặc rollback cũng thất bại, pipeline báo lỗi và không đảm bảo ứng dụng đã được khôi phục.

**Phạm vi rollback:** Docker image và Compose configuration của ứng dụng. Nó không rollback database schema, database contents hoặc khôi phục secret version cũ; rollback dùng application configuration của lần deploy hiện tại. Image cũ phải còn trên host vì `--pull never` được sử dụng.

### 3.13. Đánh dấu release thành công

```bash
ln -sfn "releases/$tag" current.next
mv -Tf current.next current
```

- `ln -sfn`: tạo hoặc thay thế symbolic link tạm `current.next`.
- `mv -Tf`: thay thế link `current` bằng link mới thông qua rename trên cùng filesystem.

```text
Trước: current -> releases/v0.3
Sau:   current -> releases/v0.4
```

Chỉ sau khi readiness thành công thì `current` mới được cập nhật. Đây là metadata ghi nhận release thành công, không phải cơ chế chuyển traffic blue-green.

### 3.14. Dọn Docker image của release cũ

```bash
if [[ -n "$previous" && "$previous" != "$tag" ]]; then
  old_prefix=$(<"releases/$previous/image-prefix")
  docker image rm "$old_prefix-backend:$previous" "$old_prefix-web:$previous" || true
fi
```

Script chỉ xóa image tag của release thành công trước đó trên EC2 sau khi release mới thành công. Không xóa image trên ECR, không xóa release directory và không thực hiện global prune.

`|| true` cho phép deployment vẫn thành công nếu thao tác xóa Docker image gặp lỗi. Tuy nhiên, nếu đọc file `image-prefix` thất bại thì script vẫn có thể báo lỗi sau khi `current` đã được cập nhật.

Việc xóa tag không đảm bảo giải phóng toàn bộ dung lượng image layers nếu các layer đó vẫn đang được image khác dùng chung.

---

## 4. Ví dụ deployment thực tế

Giả sử ứng dụng đang chạy `v0.3` và GitHub Actions vừa push `v0.4` lên ECR.

| Thứ tự | Hoạt động | Thành phần thực hiện |
| --- | --- | --- |
| 1 | Gửi script, Compose files và tag `v0.4` | `send-release.sh` |
| 2 | Chuyển command đến EC2 | AWS SSM |
| 3 | Lấy deployment lock, xác định `previous=v0.3` | `deploy-ec2.sh` |
| 4 | Đọc và pin application config secret | `deploy-ec2.sh` |
| 5 | Pull backend và web image `v0.4` | EC2 / Docker |
| 6 | Lưu release files và recreate containers | EC2 / Docker Compose |
| 7 | Kiểm tra API A, API B, Nginx và worker | `deploy-ec2.sh` |
| 8A | Nếu thành công: cập nhật `current` tới `v0.4`, dọn image `v0.3` | `deploy-ec2.sh` |
| 8B | Nếu startup/readiness lỗi: thử khôi phục `v0.3` | `deploy-ec2.sh` |
| 9 | Nhận SSM status và trả trạng thái job | `send-release.sh` |

```mermaid
flowchart LR
    A[v0.3 running] --> B[Deploy v0.4]
    B --> C{Ready?}
    C -->|Yes| D[v0.4 running]
    C -->|No| E[Attempt restore v0.3]
    D --> F[Pipeline passed]
    E --> G[Pipeline failed]
```

## 5. So sánh hai script

| Chức năng | `send-release.sh` | `deploy-ec2.sh` |
| --- | --- | --- |
| Nơi thực thi | GitHub Runner | EC2 |
| IAM credentials | GitHub OIDC assumed role | EC2 instance role |
| Đóng gói script và Compose files | Có | Nhận nội dung qua arguments |
| Gửi lệnh SSM | Có | Không |
| Polling trạng thái SSM | Có | Không |
| Đọc Secrets Manager | Không | Có |
| Đăng nhập và pull ECR image | Không | Có |
| Quản lý release directory | Không | Có |
| Deployment lock trên host | Không | Có |
| Docker Compose deployment | Không | Có |
| Readiness check | Gián tiếp | Trực tiếp |
| Automatic rollback | Gián tiếp | Trực tiếp |
| Cleanup image cũ | Không | Có |
| Báo kết quả cho GitHub Actions | Trực tiếp | Qua exit code và SSM |

---

## 6. IAM và điều kiện hoạt động

### GitHub deployment role

Workflow hiện tại cần các quyền để publish image và gửi/giám sát SSM command:

- `ecr:GetAuthorizationToken`.
- `ecr:ListImages` — phục vụ tự động tạo version `v0.x`.
- `ecr:BatchCheckLayerAvailability`, `ecr:InitiateLayerUpload`, `ecr:UploadLayerPart`, `ecr:CompleteLayerUpload`, `ecr:PutImage`, `ecr:BatchGetImage` — phục vụ push image.
- `ssm:SendCommand`, `ssm:GetCommandInvocation`.

GitHub role không cần trực tiếp đọc nội dung application config secret cho luồng này. Nên giới hạn trust policy theo đúng repository và branch triển khai, đồng thời giới hạn quyền SSM tới instance/document phù hợp vì Run Command có thể chạy dưới quyền root trên EC2.

### EC2 instance role

- Quyền cho SSM Agent hoạt động, ví dụ managed policy `AmazonSSMManagedInstanceCore`.
- `ecr:GetAuthorizationToken`, `ecr:BatchGetImage`, `ecr:GetDownloadUrlForLayer`, `ecr:BatchCheckLayerAvailability` để pull image.
- `secretsmanager:GetSecretValue` cho các secret cần thiết.
- `kms:Decrypt` nếu cần giải mã secret dùng customer-managed KMS key.
- Các quyền S3 và quyền khác nếu ứng dụng cần sử dụng.

EC2 cần có Docker, Docker Compose plugin, AWS CLI, Python 3, `flock`, SSM Agent và đường kết nối phù hợp tới AWS services (NAT hoặc VPC endpoints tương ứng).

### GitHub Repository Variables

| Variable | Ý nghĩa |
| --- | --- |
| `AWS_REGION` | Region của AWS, ví dụ `ap-southeast-1`. |
| `EC2_INSTANCE_ID` | ID của EC2 instance đích. |
| `AWS_DEPLOY_ROLE_ARN` | IAM role dành cho GitHub Actions. |
| `ECR_REPOSITORY_PREFIX` | Registry hostname và repository prefix, không có hậu tố `-backend` hay `-web`. |
| `APP_CONFIG_SECRET_ID` | Secret name hoặc ARN của application config trong AWS Secrets Manager. |

---

## 7. Kiểm tra và troubleshooting

### Kiểm tra release đã deploy trên EC2

```bash
sudo readlink /opt/orderly/current
sudo ls -la /opt/orderly/releases/
sudo docker ps
sudo docker images
```

### Kiểm tra trạng thái SSM command

Chạy từ môi trường có AWS credentials được cấp quyền phù hợp. Thay các giá trị placeholder bằng ID thực tế lấy từ GitHub Actions log.

```bash
aws ssm get-command-invocation \
  --region ap-southeast-1 \
  --command-id '<command-id>' \
  --instance-id '<instance-id>' \
  --query '{Status:Status,Code:ResponseCode,Output:StandardOutputContent,Error:StandardErrorContent}' \
  --output json
```

Không chia sẻ log công khai nếu có thể chứa secret hoặc thông tin nhạy cảm.

### Kiểm tra ECR images

```bash
aws ecr list-images \
  --region ap-southeast-1 \
  --repository-name lab-oderly-dev-backend \
  --output table
```

Chạy bằng identity có quyền `ecr:ListImages`. Nếu kiểm tra quyền của pipeline, cần dùng chính GitHub deployment role; quyền trên máy cá nhân có thể khác.

### Kiểm tra metadata của application config secret

```bash
aws secretsmanager describe-secret \
  --region ap-southeast-1 \
  --secret-id '<application-config-secret-id>' \
  --query '{Name:Name,ARN:ARN,VersionIdsToStages:VersionIdsToStages}' \
  --output json
```

Lệnh trên không in `SecretString`, nhưng cần quyền `secretsmanager:DescribeSecret` (khác quyền `GetSecretValue` mà deployment script dùng).

### Các lỗi thường gặp

| Lỗi | Nơi cần kiểm tra |
| --- | --- |
| `AccessDeniedException: ecr:ListImages` | IAM policy của GitHub deployment role ở bước publish. |
| `AccessDeniedException` khi pull image | EC2 instance role và ECR repository policy. |
| SSM invocation timeout | SSM Agent, IAM, network, thời gian thực thi script. |
| Exit code `78` | Secret ID, quyền đọc secret, region, cấu trúc JSON và các field bắt buộc. |
| Không acquire được `flock` | Có deployment khác đang giữ lock trên EC2. |
| Readiness check thất bại | Container logs, `/api/ready`, version response, Docker network, database/Redis connectivity. |
| Rollback failed | Image cũ có còn trên EC2 không, Compose files cũ, secret compatibility và database migration. |

---

## 8. Hạn chế và hướng cải thiện

| Hạn chế hiện tại | Hướng cải thiện |
| --- | --- |
| In-place deployment có thể gây downtime | Rolling hoặc blue-green deployment qua ALB/ASG. |
| Chỉ deploy một `INSTANCE_ID` | Tự động xác định instance đang hoạt động hoặc dùng deployment strategy dành cho ASG. |
| Chưa rollback database | Migration tương thích ngược (expand/contract), backup và recovery strategy riêng. |
| Readiness chỉ kiểm tra response nội bộ | Bổ sung ALB target health, external smoke test, DB/Redis health. |
| Worker chỉ kiểm tra running status | Health check cho worker hoặc kiểm tra xử lý job thực tế. |
| Xóa image của release trước ngay khi thành công | Giữ một số release thành công gần nhất; có cơ chế pull lại image cũ nếu cần. |
| Tag `v0.x` chưa tự ghi nhận commit SHA | Lưu commit SHA trong release metadata hoặc OCI image labels; cân nhắc deploy theo digest. |
| Tính version từ tag lớn nhất có thể trùng nếu có publisher khác hoặc tag bị xóa | ECR tag immutability và cơ chế version allocation đáng tin cậy. |
| GitHub Runner timeout không tự cancel SSM command | Bổ sung cơ chế quản lý command lifecycle và recovery phù hợp. |

---

## 9. Tóm tắt

- **`send-release.sh` là người điều phối:** gửi yêu cầu deployment, truyền các file và tham số qua SSM, sau đó chờ kết quả.
- **`deploy-ec2.sh` là người thực thi:** khóa deployment, lấy cấu hình từ Secrets Manager, pull image từ ECR, lưu release, chạy Docker Compose, kiểm tra readiness, thử rollback khi cần và dọn image cũ.
- **Deployment strategy:** Single-instance, in-place, versioned deployment with readiness validation and automatic application rollback.

```text
GitHub Actions
    -> send-release.sh
    -> AWS SSM Run Command
    -> deploy-ec2.sh on EC2
    -> Secrets Manager + ECR
    -> Docker Compose
    -> Readiness check
    -> Success / Attempt rollback
    -> SSM status
    -> GitHub Actions result
```

Việc tách hai script giúp phân chia rõ trách nhiệm giữa Deployment Orchestration và Deployment Execution, dễ debug, bảo trì và mở rộng pipeline sau này.

> Phạm vi tài liệu: dựa trên GitHub Actions workflow và hai Bash script bạn cung cấp, với một số ví dụ minh họa và lưu ý bổ sung. Chưa kiểm tra trực tiếp Terraform, Docker Compose files, backend entrypoint, AWS permissions hoặc log thực tế. Các hành vi phụ thuộc những thành phần này cần được xác minh khi triển khai.
> **Tài liệu lịch sử.** Hai script dưới đây mô tả quy trình cũ. Dùng [hướng dẫn CI/CD hiện tại](.github/DEPLOYMENT.md) cho các lần phát hành mới.

