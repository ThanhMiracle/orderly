# Bootstrap và OIDC cho Terraform CI/CD

| Tài nguyên | Nơi quản lý | Vòng đời |
| --- | --- | --- |
| Terraform State Bucket | Bootstrap | Dài hạn |
| OIDC Provider | Bootstrap | Dài hạn |
| Terraform CI/CD Role | Bootstrap | Dài hạn |
| Application Deploy Role | Environment | Theo môi trường |
| EC2, ASG, RDS, ALB | Environment | Theo môi trường |

[Bootstrap](shared/bootstrap-state/) dùng state local cho từng AWS account. Tất cả các role GitHub trong account dùng chung một provider. Role CI mà workflow **Orderly Terraform** sử dụng qua GitHub Environment `terraform-<target>` tồn tại qua các lần hủy và dựng lại môi trường. Mỗi [môi trường ứng dụng](dev/github-actions.tf) quản lý cả role publish và deploy, các inline policy tương ứng và hạ tầng trong cùng state S3.

## 1. Bootstrap tài khoản AWS

Chạy từ `terraform/terraform` bằng profile có quyền quản lý S3 và IAM. Kiểm tra tên bucket, vùng, tên repo, ID GitHub và danh sách đích trong [env/bootstrap.tfvars](env/bootstrap.tfvars). `plan_workloads` ánh xạ tên môi trường với tiền tố tài nguyên thực tế. Ví dụ `dev = "lab-oderly-dev"` dùng tên workload riêng với tên bootstrap `lab-demo`.

```bash
aws sts get-caller-identity
terraform -chdir=shared/bootstrap-state init
terraform -chdir=shared/bootstrap-state state list
```

Nếu đây là cài đặt mới hoàn toàn, state chưa tồn tại. Nếu account đã có bucket, provider hoặc role, kiểm tra [cách chuyển state](#chuyển-state-cũ) trước khi tiếp tục. Giữ bản sao an toàn của `shared/bootstrap-state/terraform.tfstate` ngoài Git.

```bash
make bootstrap-state
terraform -chdir=shared/bootstrap-state output -raw github_oidc_provider_arn
terraform -chdir=shared/bootstrap-state output -json terraform_ci_github_variables
```

Lệnh `make bootstrap-state` hiển thị plan để xác nhận, áp dụng cấu hình và ghi bucket cùng region vào `env/backend.hcl`. Bucket và provider bật `prevent_destroy`. Bucket bật `force_destroy` để dọn dữ liệu khi hủy lab có chủ đích. Chạy lại bootstrap khi thay đổi quyền CI hoặc thêm đích Terraform.

### Chuyển state cũ

Tạm ngừng apply và destroy ở cả nguồn lẫn đích. Sao lưu state nguồn và đích, kiểm tra đúng account, workspace `default` và key S3. Tạo plan mới sau khi chuyển, bỏ qua mọi file `tfplan` tạo bằng cấu hình cũ. Chỉ chuyển tài nguyên chưa có trong state đích. Không xóa tài nguyên trên AWS trong quá trình chuyển.

**OIDC provider**. Nếu đã có `aws_iam_openid_connect_provider.github` trong bootstrap, giữ nguyên. Nếu provider đã tồn tại trên AWS nhưng bootstrap chưa quản lý, kiểm tra ARN và import vào bootstrap. Ví dụ dưới đây dùng partition `aws`.

```bash
account=$(aws sts get-caller-identity --query Account --output text)
provider="arn:aws:iam::${account}:oidc-provider/token.actions.githubusercontent.com"
aws iam get-open-id-connect-provider --open-id-connect-provider-arn "$provider"
terraform -chdir=shared/bootstrap-state import -var-file=../../env/bootstrap.tfvars \
  aws_iam_openid_connect_provider.github "$provider"
terraform -chdir=shared/bootstrap-state state show aws_iam_openid_connect_provider.github
```

Sau khi xác minh ARN trong bootstrap, nếu state cũ còn giữ cùng provider, chạy `terraform state rm aws_iam_openid_connect_provider.github` **tại root nguồn đã khởi tạo đúng backend**. Với key `oidc/terraform.tfstate`, dùng bản cấu hình cũ trong thư mục riêng để truy cập state nguồn. Với state `shared` hoặc môi trường cũ, các block `removed` có `destroy = false` cũng cho phép tách provider khi duyệt và apply plan nguồn. Kiểm tra lại danh sách state ở hai nơi trước khi mở lại workflow.

**Terraform CI**. Nếu role và policy đã có trong bootstrap thì giữ nguyên địa chỉ. Nếu đã chuyển sang state local riêng `terraform-ci/terraform.tfstate`, đối chiếu danh sách tài nguyên và chỉ chuyển những địa chỉ thực sự có ở nguồn và chưa có ở đích. Ví dụ cho dev, chạy từ `terraform/terraform` khi còn file state cũ.

```bash
terraform -chdir=shared/bootstrap-state state list -state=../../terraform-ci/terraform.tfstate
address='module.terraform_ci["dev"].aws_iam_role.this'
terraform -chdir=shared/bootstrap-state state mv \
  -state=../../terraform-ci/terraform.tfstate -state-out=terraform.tfstate \
  "$address" "$address"
```

Lặp lại với các policy `aws_iam_role_policy.terraform_state["dev"]`, `aws_iam_role_policy.terraform_plan["dev"]`, `aws_iam_role_policy.terraform_app_config_cleanup["dev"]` và attachment `aws_iam_role_policy_attachment.terraform_ci["dev"]` nếu có. Đối chiếu `plan_workloads`, `app_config_cleanup_targets` và `policy_arns` với state đã chuyển.

**Role ứng dụng**. Nếu đã dùng key `app-oidc/<env>/terraform.tfstate`, chuyển role publish và deploy về [state môi trường](DELIVERY.md#chuyển-role-publish-và-ecr-từ-state-shared). Cấu hình hiện tại cấp quyền bằng inline policy. Sau khi xác minh các quyền mới, rà soát và gỡ attachment, managed policy và role quản lý cũ đã hết sử dụng bằng cấu hình nguồn. Không chạy destroy toàn bộ root cũ khi nó còn giữ role đang dùng.

Trước khi xác nhận bootstrap, chạy `terraform -chdir=shared/bootstrap-state plan -var-file=../../env/bootstrap.tfvars`. Nếu Terraform đề xuất tạo lại, thay thế hoặc xóa tài nguyên đã tồn tại, kiểm tra lại state và biến đầu vào.

## 2. Cấu hình GitHub Environment

Trong **Settings → Environments → terraform-dev**, giới hạn nhánh triển khai ở `dev`. Điền ba Environment variables từ mục `terraform-dev` trong output ở trên.

| Environment variable | Giá trị |
| --- | --- |
| `AWS_REGION` | Vùng AWS của bootstrap |
| `TF_STATE_BUCKET` | Tên bucket state, không kèm đường dẫn |
| `AWS_TERRAFORM_ROLE_ARN` | ARN role dành riêng cho workflow Terraform |

Thêm hai **Environment secrets** `TF_DB_PASSWORD` và `TF_ADMIN_PASSWORD` với giá trị hiện tại của dev. Đây là đầu vào cấu hình hạ tầng. Workflow dùng `AWS_TERRAFORM_ROLE_ARN` để assume role. Bootstrap đưa `github_oidc_provider_arn` vào trust policy của role. [Biến đầu vào trong workflow](../../.github/workflows/terraform.yml)

## 3. Chạy plan và cấp quyền apply

1. Vào **Actions → Orderly Terraform → Run workflow**, chọn nhánh `dev`, `target=dev`, `operation=plan` và để trống `plan_sha256`.
2. Role Terraform có quyền đọc state, ghi hoặc xóa khóa `.tflock` và đọc các tài nguyên cần để Terraform refresh. AWS provider 6.0.0 đọc các phiên bản secret khi refresh, nên policy giới hạn quyền đọc giá trị vào các tên secret của workload và giới hạn giải mã theo Secrets Manager. [Quyền S3 backend](https://developer.hashicorp.com/terraform/language/backend/s3#permissions-required) · [Mã AWS provider 6.0.0](https://github.com/hashicorp/terraform-provider-aws/blob/v6.0.0/internal/service/secretsmanager/secret_version.go)
3. `terraform_ci.dev_apply_enabled` gắn các policy quản lý hạ tầng dev và quyền ghi state trên `dev/terraform.tfstate`. Bootstrap tạo permissions boundary cho ba role EC2, publish và deploy. `iam.use_workload_boundary` trong `env/dev.tfvars` gắn boundary đó khi Terraform tạo hoặc cập nhật role. Policy IAM của CI chỉ cho ghi inline policy lên các role dev có boundary này. [Cách AWS áp dụng permissions boundary](https://docs.aws.amazon.com/IAM/latest/UserGuide/access_policies_boundaries.html)
4. Chạy `make bootstrap-state` từ checkout chứa cấu hình mới. Plan bootstrap chuyển từ policy tạo role cũ sang các policy apply dev. Sau đó lập plan mới bằng workflow và dùng `plan_sha256` trong Summary cho lần chạy `operation=apply`. `terraform_ci.policy_arns` tiếp tục nhận ARN policy do quản trị viên quản lý, ví dụ để cấp quyền sửa bản ghi Route 53 trên hosted zone được chọn.

Policy mạng của dev giới hạn phần lớn thao tác theo tag `Environment=dev`. Khi tạo VPC,
Terraform dọn rule của default security group trước khi nhóm đó được gắn tag. Hai thao tác
thu hồi rule cũng được cấp cho security group chưa có tag `Environment` trong account và vùng dev.

Nếu dùng nhiều AWS account, giữ file biến, state bootstrap và backend riêng cho từng account. Thêm đích vào `plan_workloads` với tiền tố tài nguyên của đích, cấu hình Environment tương ứng và đặt `ENV_TFVARS` cùng hai secret mật khẩu. Với production, giới hạn `terraform-production` ở nhánh `main` và đặt người duyệt theo quy trình phát hành. [Luồng Terraform đầy đủ](../../ORDERLY_CI_CD_GUIDE.md#7-how-terraform-cicd-supplies-the-infrastructure)

### Khi lần apply trước báo không ghi được state

Lập và duyệt plan mới cho **root `shared/bootstrap-state/`** rồi áp dụng phần IAM. Trước khi chạy lại **Orderly Terraform**, đối chiếu state dev trên S3 với tài nguyên thực tế và xác nhận phiên bản app-config cũ đã hết được tham chiếu từ bản stable hoặc bản rollback. Nếu vẫn giữ được `errored.tfstate` từ lần chạy lỗi, bảo vệ file này như state chính và kiểm tra lineage, serial lẫn nội dung trước khi cân nhắc phục hồi. Một lần chạy mới phải tạo plan mới để xem Terraform còn cần thay đổi gì. [Phục hồi Terraform state](https://developer.hashicorp.com/terraform/cli/commands/state/push)

## 4. Hủy bootstrap và xóa bucket S3 chứa state

Lệnh ở cuối mục này xóa bucket S3 hiện tại, GitHub OIDC provider và các role Terraform CI/CD trong bootstrap. Kiểm tra đúng AWS account, sao lưu state bootstrap và xác nhận các role ứng dụng cùng workflow đã ngừng dùng OIDC provider này.

Nếu các stack vẫn cần lưu state trên S3, hãy chuyển state sang bucket mới trước khi xóa bucket cũ. Tạm dừng các lần apply, sao lưu state, rồi cập nhật bucket và region trong `env/backend.hcl`. Từ checkout đã khởi tạo với bucket cũ, chạy lệnh sau cho từng môi trường còn dùng, kể cả `shared`. [Tài liệu Terraform về chuyển backend](https://developer.hashicorp.com/terraform/cli/commands/init#backend-initialization)

```bash
make init ENV=dev INIT_ARGS=-migrate-state
```

Xác minh state đã có ở bucket mới và cập nhật `TF_STATE_BUCKET`, vùng và quyền truy cập backend ở những workflow còn dùng Terraform. Nếu đã hủy các stack phụ thuộc, bạn chỉ cần giữ bản sao state trước khi dọn bucket cũ.

Nếu bucket đã tồn tại, chạy `make bootstrap-state` và kiểm tra plan trước khi xác nhận. Terraform AWS Provider cần một lần apply thành công để ghi `force_destroy = true` vào state của bucket trước khi chạy destroy. Khi hủy bucket, Terraform sẽ xóa toàn bộ object, bao gồm các file state, phiên bản cũ và delete marker. [Tài liệu AWS Provider 6.0.0](https://github.com/hashicorp/terraform-provider-aws/blob/v6.0.0/website/docs/r/s3_bucket.html.markdown#argument-reference)

Khi sẵn sàng hủy toàn bộ bootstrap, tạm đặt `prevent_destroy = false` cho bucket trong `shared/bootstrap-state/main.tf` và cho OIDC provider trong `shared/bootstrap-state/oidc.tf`.

Chạy từ `terraform/terraform` trên máy giữ state bootstrap. Kiểm tra danh sách tài nguyên sẽ bị xóa trước khi xác nhận.

```bash
terraform -chdir=shared/bootstrap-state init
terraform -chdir=shared/bootstrap-state destroy -var-file=../../env/bootstrap.tfvars
```

Khôi phục `prevent_destroy = true` ở cả hai file sau khi kết thúc thao tác.
