# Terraform cho CI/CD Orderly

Cả ba môi trường ứng dụng dùng cấu hình trong `dev/`. Mỗi state ứng dụng quản lý hai role OIDC publish và deploy, hai ECR repository và một bucket release của môi trường tương ứng. Root `shared/` quản lý GitHub OIDC provider và budget cấp account. Chọn stack bằng `ENV` trong Makefile.

| Môi trường | Workspace | S3 state key | Kiến trúc |
| --- | --- | --- | --- |
| shared | `default` | `shared/terraform.tfstate` | OIDC provider và budget của account |
| dev | `default` | `dev/terraform.tfstate` | Một EC2, hạ tầng ứng dụng, ECR và bucket release của dev |
| staging | `default` | `staging/terraform.tfstate` | ASG, hai AZ, ALB, lưu trữ ứng dụng, ECR và bucket release của staging |
| production | `default` | `production/terraform.tfstate` | ASG, hai AZ, ALB, RDS Multi-AZ, Valkey có failover, ECR và bucket release của production |

Dùng cùng tài khoản và vùng AWS cho cấu hình mẫu. `make init ENV=<đích>` chọn key theo bảng. Staging và production lưu cấu hình backend cục bộ riêng trong `dev/.terraform/<đích>`. Xem các mục `moved` trong plan khi chuyển EC2 và ALB attachment sang địa chỉ có `[0]`.

Sau khi chuyển từ layout cũ, chạy `make init ENV=dev INIT_ARGS=-reconfigure` để Terraform đọc lại cấu hình backend. Key của dev vẫn là `dev/terraform.tfstate`. Với staging và production, chạy `make init ENV=<đích>` và tạo plan mới. Nếu còn dùng bucket có state tại `environments/<đích>/dev/terraform.tfstate`, hãy chuyển và xác minh state sang key mới trước khi chạy plan/apply bằng cấu hình này. Role Terraform hiện có cần quyền cho cả key state mới và file khóa tương ứng, xem cấu hình trong [root bootstrap](shared/bootstrap-state/terraform-ci.tf).

## Module dùng chung

| Module | Cấu hình nhận từ môi trường |
| --- | --- |
| [asg](modules/asg) | AMI, instance profile, subnet, target group, các mức công suất và user-data. Module tạo launch template và ASG |
| [cloudwatch](modules/cloudwatch) | Log group tùy chọn, thời gian lưu log, alarm đơn hoặc metric math và đích nhận cảnh báo |
| [sns](modules/sns) | Tên topic và email nhận cảnh báo nếu có |
| [github-oidc-role](modules/github-oidc-role) | Provider ARN, subject của GitHub Environment và thời lượng phiên. Root gắn các policy truy cập riêng của Orderly |
| [alb](modules/alb) | Listener, target group, chứng chỉ và alias Route 53 tùy chọn |

Nếu đã apply cấu hình trước khi tách module, chạy lại init cho môi trường và kiểm tra plan. Các block `moved` ánh xạ launch template, ASG, log group, alarm, SNS, DNS và IAM role sang địa chỉ module. Các tài nguyên này cần xuất hiện dưới dạng chuyển địa chỉ. Kiểm tra kỹ plan nếu có thay thế hoặc xóa tài nguyên.

## Tài nguyên và quyền theo môi trường

Mỗi AWS account đăng ký GitHub OIDC provider một lần. Khi apply một môi trường có cấu hình GitHub, Terraform tạo role publish và deploy cho đúng môi trường đó. Nếu chạy Terraform từ GitHub Actions, cấu hình role thực thi Terraform riêng cho đích cần dùng trước lần chạy đầu theo [hướng dẫn bootstrap](CI_CD.md). Cột ECR là tiền tố tên, thêm `-backend` hoặc `-web` để có tên repository.

| Nhánh | GitHub Environment publish | GitHub Environment deploy | ECR | GitHub Environment Terraform |
| --- | --- | --- | --- | --- |
| `dev` | `publish-dev` | `dev` | `lab-oderly-dev` | `terraform-dev` |
| `staging` | `publish-staging` | `staging` | `lab-oderly-staging` | `terraform-staging` |
| `main` | `publish-production` | `production` | `lab-oderly-production` | `terraform-production` |

Trust policy kiểm tra nhánh, audience `sts.amazonaws.com`, GitHub Environment, tên repo và các ID GitHub đã cấu hình. Ví dụ role publish staging tin cậy subject `repo:ThanhMiracle/orderly:environment:publish-staging` cùng dạng có ID của repo đó. Role deploy staging tin cậy Environment `staging`. Giới hạn nhánh trong cài đặt từng GitHub Environment theo bảng. Áp dụng `terraform-shared` từ `main`.

## Dựng staging độc lập

1. Kiểm tra profile AWS và backend S3 của account đích. Dùng [hướng dẫn bootstrap](README.md) nếu chưa có backend. Khi đổi account, kiểm tra bucket và key trước khi chạy lại init với `INIT_ARGS=-reconfigure`. Mỗi account cần backend và state bootstrap tương ứng.
2. Chạy `make init ENV=shared` và `make plan ENV=shared`, kiểm tra rồi `make apply ENV=shared` để đăng ký GitHub OIDC provider và áp dụng budget. Lần đầu tạo provider cần chạy từ máy đã có quyền AWS. Nếu provider đã tồn tại, kiểm tra state và import nếu cần.
3. Sao chép `env/staging.tfvars.example` thành `env/staging.tfvars` và tạo `env/staging.tfvars.secret` với `db_password` riêng. Hai file đều được bỏ qua trong Git. Kiểm tra `github_deploy_repository` và ID GitHub trong tfvars. Hai role dùng chung cấu hình repo này và có subject riêng. Chạy `make prepare-docker`, `make init ENV=staging`, `make plan ENV=staging`, kiểm tra rồi `make apply ENV=staging`.
4. Chạy `make output ENV=staging`. Dùng `github_publish_variables` cho GitHub Environment `publish-staging` và `github_deploy_variables` cho `staging`. Môi trường có thể dùng DNS mặc định của ALB qua HTTP hoặc domain và chứng chỉ riêng.
5. Đưa các workflow lên nhánh mặc định để bật thao tác thủ công và đưa mã cần chạy lên nhánh `staging`. Push sẽ chạy kiểm thử và publish cặp image staging. Khi EC2, SSM, ALB và khả năng phục hồi RDS đã sẵn sàng, chạy **Deploy Orderly** trên `staging` với đúng release ID của staging. Chọn `initialize` cho cụm mới chưa có target healthy. Chuẩn bị cửa hàng và món thử nghiệm để kiểm thử đặt và hủy đơn.

Dev và production dùng các bước tương ứng với bảng trên. Dev dùng `env/dev.tfvars` và một EC2. Production dùng `env/production.tfvars.example`, nhánh `main`, người phê duyệt độc lập và `PRODUCTION_DRILL_EVIDENCE` là URL HTTPS của biên bản diễn tập. Xem [quy trình phát hành](../../.github/DEPLOYMENT.md).

## Chuyển từ kho release chung

Nếu GitHub OIDC provider vẫn thuộc **state dev cũ**, sao lưu hai state và kiểm tra plan cập nhật dev. Block `removed` bỏ quản lý provider trong state dev. Sau khi cập nhật dev, dùng `terraform -chdir=shared import -var-file=../env/shared.tfvars aws_iam_openid_connect_provider.github '<ARN-provider>'` để đưa provider hiện có vào shared. Role publish trong state dev cũ tiếp tục do dev quản lý và dùng subject `publish-dev`.

Gỡ `release_image_prefix`, `release_bucket_name` và `create_github_oidc_provider` cũ khỏi tfvars ứng dụng và `ENV_TFVARS`. Cập nhật biến theo từng Environment, bỏ các biến release dùng chung cấp repo. Mỗi môi trường mới cần publish lại để có manifest và digest riêng. Nếu staging hoặc production đang phục vụ từ kho cũ, giữ cụm cũ và lịch sử phục hồi cho đến khi cụm mới qua kiểm thử. Cụm đang có target healthy sẽ từ chối `initialize`. Chỉ rollback trong cùng kho release.

## Chuyển role publish, ECR và bucket release từ state shared

Chạy `terraform -chdir=shared state list module.github_publish module.ecr module.release_bucket aws_iam_role_policy.github_publish_release`. Nếu có kết quả, sao lưu state shared và state đích, rồi tạm dừng các lần apply đồng thời. Kiểm tra plan cập nhật shared để xác nhận các địa chỉ cũ được bỏ khỏi state và tài nguyên AWS được giữ lại. Block `removed` áp dụng cho cả địa chỉ cũ như `module.release_bucket` và địa chỉ theo môi trường như `module.release_bucket["staging"]`. Lệnh `make destroy ENV=shared` chặn thao tác khi state shared còn giữ các tài nguyên này.

Apply plan shared đã kiểm tra, rồi import từng tài nguyên hiện có vào state của môi trường tương ứng. Giữ ARN role và tên bucket để các biến GitHub, manifest, hồ sơ stable và lịch sử rollback vẫn khớp. Với bucket hoặc policy đã có đúng địa chỉ trong state môi trường, Terraform tiếp tục quản lý theo địa chỉ đó. Bảng dưới đây dùng staging làm ví dụ. Thay tên môi trường, account ID và vùng theo tài nguyên thực tế.

| Địa chỉ trong state staging | ID import |
| --- | --- |
| `module.github_publish[0].aws_iam_role.this` | `lab-oderly-staging-github-publish` |
| `module.ecr.aws_ecr_repository.this["backend"]` | `lab-oderly-staging-backend` |
| `module.ecr.aws_ecr_repository.this["web"]` | `lab-oderly-staging-web` |
| `module.ecr.aws_iam_role_policy.this["github"]` | `lab-oderly-staging-github-publish:orderly-ecr-github` |
| `module.release_bucket[0].aws_s3_bucket.this` | Tên bucket release |
| `module.release_bucket[0].aws_s3_bucket_policy.this` | Tên bucket release |
| `module.release_bucket[0].aws_s3_bucket_public_access_block.this` | Tên bucket release |
| `module.release_bucket[0].aws_s3_bucket_ownership_controls.this` | Tên bucket release |
| `module.release_bucket[0].aws_s3_bucket_versioning.this` | Tên bucket release |
| `module.release_bucket[0].aws_s3_bucket_server_side_encryption_configuration.this` | Tên bucket release |
| `aws_iam_role_policy.github_publish_release[0]` | `lab-oderly-staging-github-publish:write-release-manifest` |

Ví dụ lệnh import role publish và bucket của staging. Lặp lại phần import với từng cặp địa chỉ và ID đã xác minh từ bảng. Chỉ import tài nguyên đã tồn tại.

```bash
make init ENV=staging
(
  source scripts/common.sh
  select_env staging
  load_secret_var_args
  terraform -chdir="$TARGET_DIR" import -var-file="$VAR_FILE" "${SECRET_VAR_ARGS[@]}" "${ENVIRONMENT_VAR_ARGS[@]}" 'module.github_publish[0].aws_iam_role.this' lab-oderly-staging-github-publish
  terraform -chdir="$TARGET_DIR" import -var-file="$VAR_FILE" "${SECRET_VAR_ARGS[@]}" "${ENVIRONMENT_VAR_ARGS[@]}" 'module.release_bucket[0].aws_s3_bucket.this' 'lab-oderly-staging-<account-id>-ap-southeast-1-releases'
)
make plan ENV=staging
```

Kiểm tra plan đích để xác nhận giữ nguyên tài nguyên đã import. Với account mới, apply shared để tạo provider, rồi apply môi trường để tạo hai role ứng dụng, ECR, bucket và các policy tương ứng.

## Vận hành cụm

ASG dùng health check EC2 để tránh thay máy khi runner đang rút target. ALB dùng `/alb-ready` để chờ ứng dụng sẵn sàng. Khi tạo hoặc thay máy, user-data lấy `stable.json` từ kho release và kéo hai digest cùng phiên bản cấu hình đã lưu. Cập nhật launch template không tự thay các máy đang chạy. Kiểm tra việc thay máy trong cửa sổ hạ tầng riêng với lần phát hành ứng dụng.

Terraform tạo log group, topic SNS và ba alarm được workflow sử dụng trên staging và production. Ngưỡng khởi đầu là ít nhất một target đang phục vụ, 1% HTTP 5xx và p95 500 ms. Hiệu chỉnh theo staging. RAM, đĩa và độ tuổi hàng đợi liên tục cần cấu hình thu thập chỉ số bổ sung nếu dùng làm chỉ tiêu vận hành. Probe worker trong workflow vẫn kiểm tra độ tuổi task mỗi lần triển khai.

DNS mặc định của ALB dùng HTTP. Chỉ dùng tài khoản và đơn hàng thử nghiệm với cấu hình này vì thông tin đăng nhập, cookie và đơn hàng truyền giữa trình duyệt và ALB không được mã hóa. Khi có domain và chứng chỉ ACM, đặt `alb_domain`, `alb_certificate_arn` và tùy chọn `alb_hosted_zone_id` nếu muốn Terraform tạo alias. Cập nhật `ALB_URL` từ output mới và triển khai lại để ứng dụng đọc phiên bản secret mới. [Giới hạn HTTPS với DNS mặc định của ALB](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-troubleshooting.html#https-requests-sent-to-the-load-balancer-return-net-err-cert-common-name-invalid)
