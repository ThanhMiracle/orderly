# Terraform cho CI/CD Orderly

[Bootstrap](TERRAFORM_OIDC.md) quản lý bucket state, GitHub OIDC provider và các role Terraform CI/CD dài hạn trong `shared/bootstrap-state/terraform.tfstate` trên máy quản trị. Mỗi môi trường dùng cấu hình `dev/` với state S3 riêng, gồm hai role publish và deploy, policy, ECR và hạ tầng ứng dụng. Khi hủy một môi trường, hai role ứng dụng của môi trường đó cũng bị xóa. Bootstrap và các môi trường còn lại được giữ nguyên.

| Môi trường | Workspace | S3 state key | Kiến trúc |
| --- | --- | --- | --- |
| shared | `default` | `shared/terraform.tfstate` | Budget và email cảnh báo tùy chọn |
| dev | `default` | `dev/terraform.tfstate` | Một EC2, hạ tầng ứng dụng, ECR của dev |
| staging | `default` | `staging/terraform.tfstate` | ASG, hai AZ, ALB, lưu trữ ứng dụng, ECR của staging |
| production | `default` | `production/terraform.tfstate` | ASG, hai AZ, ALB, RDS Multi-AZ, Valkey có failover, ECR của production |

Dùng cùng tài khoản và vùng AWS cho cấu hình mẫu. `make init ENV=<đích>` chọn key theo bảng. Staging và production lưu cấu hình backend cục bộ riêng trong `dev/.terraform/<đích>`. Xem các mục `moved` trong plan khi chuyển EC2 và ALB attachment sang địa chỉ có `[0]`.

Sau khi chuyển từ layout cũ, chạy `make init ENV=dev INIT_ARGS=-reconfigure` để Terraform đọc lại cấu hình backend. Key của dev vẫn là `dev/terraform.tfstate`. Với staging và production, chạy `make init ENV=<đích>` và tạo plan mới. Nếu còn dùng bucket có state tại `environments/<đích>/dev/terraform.tfstate`, hãy chuyển và xác minh state sang key mới trước khi chạy plan/apply bằng cấu hình này. Role Terraform cần quyền cho cả key state mới và file khóa tương ứng. [Cấu hình role Terraform CI](shared/bootstrap-state/terraform-ci.tf)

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

Mỗi AWS account đăng ký GitHub OIDC provider một lần. Khi apply một môi trường có cấu hình GitHub, Terraform tạo role publish và deploy cho đúng môi trường đó. Nếu chạy Terraform từ GitHub Actions, cấu hình role thực thi Terraform riêng cho đích cần dùng trước lần chạy đầu theo [hướng dẫn bootstrap](TERRAFORM_OIDC.md). Cột ECR là tiền tố tên, thêm `-backend` hoặc `-web` để có tên repository.

| Nhánh | GitHub Environment publish | GitHub Environment deploy | ECR | GitHub Environment Terraform |
| --- | --- | --- | --- | --- |
| `dev` | `publish-dev` | `dev` | `lab-oderly-dev` | `terraform-dev` |
| `staging` | `publish-staging` | `staging` | `lab-oderly-staging` | `terraform-staging` |
| `main` | `publish-production` | `production` | `lab-oderly-production` | `terraform-production` |

Trust policy kiểm tra nhánh, audience `sts.amazonaws.com`, GitHub Environment, tên repo và các ID GitHub đã cấu hình. Ví dụ role publish staging tin cậy subject `repo:ThanhMiracle/orderly:environment:publish-staging` cùng dạng có ID của repo đó. Role deploy staging tin cậy Environment `staging`. Giới hạn nhánh trong cài đặt từng GitHub Environment theo bảng. Áp dụng `terraform-shared` từ `main`.

## Dựng staging độc lập

1. Kiểm tra profile AWS và backend S3 của account đích. Dùng [hướng dẫn bootstrap](README.md) nếu chưa có backend. Khi đổi account, kiểm tra bucket và key trước khi chạy lại init với `INIT_ARGS=-reconfigure`. Mỗi account cần backend và state bootstrap tương ứng.
2. Kiểm tra output `github_oidc_provider_arn` của bootstrap. Nếu cần chạy Terraform bằng GitHub Actions, cấu hình `terraform-staging` theo [hướng dẫn OIDC](TERRAFORM_OIDC.md). Nếu cần budget alert, chạy `ENV=shared` riêng.
3. Sao chép `env/staging.tfvars.example` thành `env/staging.tfvars` và tạo `env/staging.tfvars.secret` với `db_password` và `admin_password` riêng. Hai file đều được bỏ qua trong Git. Kiểm tra `github_oidc_role.repository` và ID GitHub trong tfvars. Hai role dùng chung cấu hình repo này và có subject riêng. Chạy `make prepare-docker`, `make init ENV=staging`, `make plan ENV=staging`, kiểm tra rồi `make apply ENV=staging`.
4. Chạy `make output ENV=staging`. Dùng `github_publish_variables` cho GitHub Environment `publish-staging` và `github_deploy_variables` cho `staging`. Môi trường có thể dùng DNS mặc định của ALB qua HTTP hoặc domain và chứng chỉ riêng.
5. Đưa các workflow lên nhánh mặc định để bật thao tác thủ công và đưa mã cần chạy lên nhánh `staging`. Push sẽ chạy kiểm thử và publish cặp image staging. Khi EC2, SSM, ALB và khả năng phục hồi RDS đã sẵn sàng, chạy **Deploy Orderly** trên `staging` với đúng release ID của staging. Chọn `initialize` cho cụm mới chưa có target healthy. Chuẩn bị cửa hàng và món thử nghiệm để kiểm thử đặt và hủy đơn.

Dev và production dùng các bước tương ứng với bảng trên. Dev dùng `env/dev.tfvars` và một EC2. Production dùng `env/production.tfvars.example`, nhánh `main`, người phê duyệt độc lập và `PRODUCTION_DRILL_EVIDENCE` là URL HTTPS của biên bản diễn tập. Xem [quy trình phát hành](../../.github/DEPLOYMENT.md).

## Ngừng lưu release trên S3

Áp dụng Terraform cho từng môi trường trước lần chạy pipeline mới để role deploy có quyền tra digest trên ECR và quyền `ssm:GetParameter`, `ssm:PutParameter` trên đúng parameter của môi trường. Kiểm tra plan gỡ quyền truy cập bucket release, cập nhật launch template của ASG và tách `module.release_bucket` khỏi state bằng `removed` với `destroy = false`. Bucket cũ và các phiên bản object vẫn còn trên AWS. Terraform tiếp tục quản lý bucket state và media như trước.

Bỏ biến `RELEASE_BUCKET` nếu đã đặt trên GitHub. Không cần biến thay thế. Giữ image trên ECR, commit Git và phiên bản secret cần thiết cho bản đang chạy và bản trước. Khi chưa có parameter, pipeline đọc manifest cũ trên EC2 và đối chiếu với Git và ECR. Nếu chỉ còn một bản trên EC2, hãy deploy thành công một bản mới để có đích rollback.

## Vòng đời parameter lịch sử deploy

Dev và staging tạo parameter Standard String `/orderly/<prefix>-<project>-<env>/deployments` với hai mục `stable` và `previous` rỗng. Runner cập nhật giá trị sau khi xác minh deploy hoặc rollback. Terraform bỏ qua thay đổi của `value` khi lập plan cập nhật. State Terraform có thể chứa bản đọc của JSON này, gồm ID, digest, checksum và tham chiếu tới secret. `make destroy ENV=<env>` xóa parameter cùng stack dev hoặc staging. Khi chỉ thay EC2, parameter vẫn giữ lịch sử deploy. Production lưu lịch sử qua GitHub Actions ngoài state để giữ thông tin rollback khi hủy stack.

Nếu parameter dev hoặc staging đã tồn tại, thực hiện import sau khi nhánh của môi trường đã có khai báo `aws_ssm_parameter.deployment_history` và trước lần apply hạ tầng tiếp theo. Chạy `make bootstrap-state` bằng profile và bootstrap state của account tương ứng nếu dùng GitHub Actions để apply Terraform. Ví dụ import dev từ thư mục `terraform/terraform` với backend đã trỏ tới account dev.

```bash
export AWS_PROFILE=thanh-lab
make init ENV=dev
(
  source scripts/common.sh
  select_env dev
  load_secret_var_args
  terraform -chdir="$TARGET_DIR" import -lock-timeout=5m \
    -var-file="$VAR_FILE" "${SECRET_VAR_ARGS[@]}" "${ENVIRONMENT_VAR_ARGS[@]}" \
    'aws_ssm_parameter.deployment_history[0]' /orderly/lab-oderly-dev/deployments
)
```

Với staging, dùng profile, backend, tên môi trường và đường dẫn parameter của staging. Lập plan mới sau khi import và kiểm tra parameter hiện hữu chỉ được nhận vào state hoặc cập nhật tag. Môi trường chưa có parameter sẽ được tạo qua plan và apply thông thường.

## Chuyển GitHub OIDC về bootstrap

Nếu OIDC provider đã tồn tại, làm theo [hướng dẫn chuyển state](TERRAFORM_OIDC.md#chuyển-state-cũ) trước khi chạy `make bootstrap-state`. Giữ nguyên ARN provider trong cùng account. Các role ứng dụng chỉ tham chiếu ARN này.

## Chuyển từ cấu hình release dùng chung

Gỡ `release_image_prefix`, `release_bucket_name` và `create_github_oidc_provider` khỏi tfvars ứng dụng và `ENV_TFVARS`. Cập nhật biến theo từng Environment. Mỗi môi trường mới cần publish cặp image riêng.

## Chuyển role publish và ECR từ state shared

Kiểm tra quyền sở hữu của `module.github_publish`, `module.ecr`, `module.release_bucket` và `aws_iam_role_policy.github_publish_release` bằng `terraform -chdir=shared state list`. Nếu có kết quả, sao lưu state shared và state đích, tạm dừng apply đồng thời. Sau khi duyệt và apply plan shared tách các tài nguyên cũ khỏi state, chỉ import role và tài nguyên ECR còn sử dụng. Nếu role cũ còn policy `write-release-manifest` ngoài state, thu hồi quyền đó. Bảng dưới đây dùng staging làm ví dụ.

Nếu role từng thuộc root `app-oidc/`, tạm dừng các workflow liên quan, sao lưu hai state, rồi kiểm tra các địa chỉ `module.application["publish"].aws_iam_role.this` và `module.application["deploy"].aws_iam_role.this` ở nguồn. Dùng tên role đã xác minh để import vào môi trường. Sau khi xác nhận ARN trùng khớp, dùng `terraform state rm` tại root nguồn để tách đúng hai địa chỉ cũ trước khi tiếp tục apply. Nếu role đã có ở đích, bỏ qua import. Chỉ import inline policy nếu nó đã tồn tại.

| Địa chỉ trong state staging | ID import |
| --- | --- |
| `module.github_publish[0].aws_iam_role.this` | `lab-oderly-staging-github-publish` |
| `module.github_deploy[0].aws_iam_role.this` | `lab-oderly-staging-github-deploy` |
| `aws_iam_role_policy.github_deploy[0]` | `lab-oderly-staging-github-deploy:deploy-orderly-release` |
| `module.ecr.aws_ecr_repository.this["backend"]` | `lab-oderly-staging-backend` |
| `module.ecr.aws_ecr_repository.this["web"]` | `lab-oderly-staging-web` |
| `module.ecr.aws_iam_role_policy.this["github"]` | `lab-oderly-staging-github-publish:orderly-ecr-github` |

Ví dụ import role publish của staging. Lặp lại với từng cặp địa chỉ và ID đã xác minh từ bảng. Chỉ import tài nguyên đã tồn tại.

```bash
make init ENV=staging
(
  source scripts/common.sh
  select_env staging
  load_secret_var_args
  terraform -chdir="$TARGET_DIR" import -var-file="$VAR_FILE" "${SECRET_VAR_ARGS[@]}" "${ENVIRONMENT_VAR_ARGS[@]}" 'module.github_publish[0].aws_iam_role.this' lab-oderly-staging-github-publish
)
make plan ENV=staging
```

Kiểm tra plan đích để xác nhận giữ nguyên tài nguyên đã import. Với account mới, chạy `make bootstrap-state` để tạo provider, rồi apply môi trường để tạo hai role ứng dụng, ECR và các policy tương ứng.

## Vận hành cụm

ASG dùng health check EC2 để tránh thay máy khi runner đang rút target. ALB dùng `/alb-ready` để chờ ứng dụng sẵn sàng. User-data chỉ cài Docker. Khi ASG thay máy, chọn `repair` trong **Deploy Orderly** để máy trống nhận đúng bản đang chạy từ máy healthy còn lại. Deploy kế tiếp cũng có thể khôi phục máy trống trước khi cập nhật. Nếu mất toàn bộ cụm, chạy `deploy` với ID cụ thể và `initialize` khi không còn target healthy. Cập nhật launch template không tự thay các máy đang chạy. Kiểm tra việc thay máy trong cửa sổ hạ tầng riêng với lần phát hành ứng dụng.

Terraform tạo log group, topic SNS và ba alarm được workflow sử dụng trên staging và production. Ngưỡng khởi đầu là ít nhất một target đang phục vụ, 1% HTTP 5xx và p95 500 ms. Hiệu chỉnh theo staging. RAM, đĩa và độ tuổi hàng đợi liên tục cần cấu hình thu thập chỉ số bổ sung nếu dùng làm chỉ tiêu vận hành. Probe worker trong workflow vẫn kiểm tra độ tuổi task mỗi lần triển khai.

DNS mặc định của ALB dùng HTTP. Chỉ dùng tài khoản và đơn hàng thử nghiệm với cấu hình này vì thông tin đăng nhập, cookie và đơn hàng truyền giữa trình duyệt và ALB không được mã hóa. Khi có domain và chứng chỉ ACM, đặt `alb.domain`, `alb.certificate_arn` và tùy chọn `alb.hosted_zone_id` nếu muốn Terraform tạo alias. Cập nhật `ALB_URL` từ output mới và triển khai lại để ứng dụng đọc phiên bản secret mới. [Giới hạn HTTPS với DNS mặc định của ALB](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-troubleshooting.html#https-requests-sent-to-the-load-balancer-return-net-err-cert-common-name-invalid)
