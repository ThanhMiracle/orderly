# CI/CD Terraform cho Orderly

[Orderly Terraform](../../.github/workflows/terraform.yml) quản lý hạ tầng AWS.
[Orderly CI/CD](../../.github/workflows/orderly.yml) phát hành ứng dụng. Mỗi môi trường dùng nhánh và role riêng theo [bảng phân quyền](DELIVERY.md#tài-nguyên-và-quyền-theo-môi-trường).

| Thao tác | Kết quả |
| --- | --- |
| Mở hoặc cập nhật PR, push lên `dev`, `staging` hoặc `main` | Chạy kiểm tra khi thay đổi `terraform/terraform/**`, hoặc workflow Terraform |
| Chạy thủ công với `plan` | Kiểm tra, đăng nhập AWS qua OIDC, đọc state và lập kế hoạch cho một đích |
| Chạy thủ công với `apply` | Kiểm tra lại, lập plan mới, so sánh với mã đã duyệt rồi áp dụng file plan vừa kiểm tra |

CI chạy `make fmt-check`, ShellCheck, `make validate-all` với backend tắt và `make test` dùng AWS giả lập cho VPC. Job này không cần biến AWS. Trên PR và push, job hạ tầng hiện **skipped** theo thiết kế. Workflow ứng dụng vẫn có thể chạy khi push vào nhánh tương ứng.

## Chạy một thay đổi sau khi đã thiết lập

1. Mở **Actions → Orderly Terraform → Run workflow**, chọn nhánh theo đích (`dev` cho dev, `staging` cho staging, `main` cho production hoặc shared), chọn `target` và `operation = plan`. Để trống `plan_sha256`.
2. Mở log bước **Plan and check approval before applying**. Kiểm tra tài nguyên được tạo, cập nhật, thay thế hoặc xóa. Nếu Summary báo `No changes`, quy trình đã xong.
3. Sao chép 64 ký tự của `plan_sha256` trong **Summary**. Chạy **Run workflow** lần mới trên cùng nhánh, cùng đích, chọn `apply` và dán mã. Nếu Environment có người duyệt, chờ họ duyệt lần chạy.
4. Kiểm tra thông báo `Apply complete!`. Nếu output của ứng dụng thay đổi, cập nhật các biến GitHub tương ứng theo [hướng dẫn triển khai](DELIVERY.md).

Mã xác nhận gắn với commit, đích, key state, bucket, vùng, role, biến Terraform và các thay đổi trong plan. Workflow tính lại mã trước khi áp dụng, kiểm tra commit vẫn là HEAD của nhánh đã chọn và chỉ apply file đã kiểm tra trong cùng job. Nếu mã khác, hãy xem lại plan mới. Mã này giúp phát hiện thay đổi, còn quyền phê duyệt do GitHub Environment kiểm soát.

File plan nằm tạm trên runner. Workflow không tải state hoặc plan nhị phân lên GitHub Artifacts. Log có thể hiển thị tên tài nguyên, địa chỉ và output không đánh dấu nhạy cảm. Mật khẩu DB là biến `ephemeral`, được truyền riêng trong mỗi lần chạy và không nằm trong mã xác nhận. Khi đổi mật khẩu, cập nhật secret và tăng `db_password_version` trước khi chạy plan mới.

## Thiết lập lần đầu

Chạy lệnh ở thư mục `terraform/terraform`. Khởi tạo backend và thiết lập stack `oidc` tại máy quản trị trước khi tạo role Terraform cho GitHub Actions. Stack `shared` chỉ quản lý budget và email cảnh báo, chạy khi cần. Đặt các biến của từng đích trong GitHub Environment tương ứng. [Thiết lập OIDC](DELIVERY.md#thiết-lập-github-oidc-độc-lập)

### 1. Backend S3

Dùng bucket hiện có trong `env/backend.hcl`. Bucket state khác bucket chứa release của ứng dụng. Root `shared/bootstrap-state` dùng state cục bộ, do người quản trị chạy riêng. Nếu đã có bucket, giữ nguyên state bootstrap đang quản lý bucket đó.

| Đích | Root | Workspace | Key trong bucket state |
| --- | --- | --- | --- |
| dev | `dev` | `default` | `dev/terraform.tfstate` |
| staging | `dev` | `default` | `staging/terraform.tfstate` |
| production | `dev` | `default` | `production/terraform.tfstate` |
| shared (budget tùy chọn) | `shared` | `default` | `shared/terraform.tfstate` |
| oidc (chạy từ máy quản trị) | `oidc` | `default` | `oidc/terraform.tfstate` |

Runner khởi tạo trực tiếp bằng key của đích. Các lần chạy dùng khóa S3 `.tflock` và chờ tối đa 5 phút để lấy khóa. Nhóm GitHub `orderly-<target>` cũng được dùng bởi job triển khai ứng dụng để tránh cập nhật cùng lúc.

### 2. Role AWS cho GitHub Actions

Dùng một role Terraform riêng cho mỗi đích. Ví dụ với dev, subject là `repo:ThanhMiracle/orderly:environment:terraform-dev`, nhánh `refs/heads/dev`, audience `sts.amazonaws.com`. Role cần cho phép phiên 7.200 giây. Role publish và deploy ứng dụng có quyền khác.

Nếu đã có role phù hợp, lấy ARN để điền ở bước 3. Để tạo role bằng [root bootstrap](shared/bootstrap-state/terraform-ci.tf), dùng OIDC provider GitHub đã có trong tài khoản AWS. Chuẩn bị policy IAM cho các tài nguyên mà root sẽ quản lý. Thêm khối sau vào `env/bootstrap.tfvars`, thay số tài khoản và tên policy bằng giá trị thật. Chỉ thêm các đích đã sẵn sàng.

```hcl
terraform_ci = {
  provider_arn  = "arn:aws:iam::<account-id>:oidc-provider/token.actions.githubusercontent.com"
  repository    = "ThanhMiracle/orderly"
  owner_id      = "127575961"
  repository_id = "1500069755"
  policy_arns = {
    dev = "arn:aws:iam::<account-id>:policy/orderly-terraform-dev"
    # staging    = "arn:aws:iam::<account-id>:policy/orderly-terraform-staging"
    # production = "arn:aws:iam::<account-id>:policy/orderly-terraform-production"
    # shared     = "arn:aws:iam::<account-id>:policy/orderly-terraform-shared"
  }
}
```

Mỗi policy trong `policy_arns` phải tồn tại. Policy `shared` cần quyền quản lý AWS Budgets nếu dùng workflow cho budget. Với các môi trường ứng dụng, cấp quyền theo tài nguyên của root `dev/` như mạng, EC2, ALB, ASG, RDS, ElastiCache, S3, IAM, SSM, KMS, Secrets Manager, CloudWatch, SNS và ECR. Role thực thi Terraform của môi trường cũng cần quyền quản lý hai role publish và deploy của môi trường đó cùng inline policy `orderly-ecr-github` trên role publish và quyền đọc digest ECR trên role deploy. Giới hạn quyền IAM và `iam:PassRole` vào các role ứng dụng cần quản lý. Bootstrap gắn thêm quyền liệt kê bucket, đọc/ghi đúng key state và quản lý file khóa của đích. Giữ role thực thi Terraform trong bootstrap để workflow có thể đăng nhập AWS trước khi chạy apply. Có thể apply bằng AWS profile tại máy quản trị nếu không dùng workflow Terraform.

Tại máy đang giữ state bootstrap, kiểm tra plan trước khi tạo role. Nếu bucket có sẵn mà plan đề xuất tạo lại, thay hoặc xóa bucket, kiểm tra lại state bootstrap trước khi tiếp tục.

```bash
terraform -chdir=shared/bootstrap-state init
terraform -chdir=shared/bootstrap-state plan -var-file=../../env/bootstrap.tfvars -out=tfplan
terraform -chdir=shared/bootstrap-state apply tfplan
terraform -chdir=shared/bootstrap-state output terraform_ci_role_arns
```

### 3. Cấu hình GitHub

Trong từng GitHub Environment `terraform-<đích>`, đặt `AWS_REGION` và `TF_STATE_BUCKET` theo `region` và `bucket` của account đích trong `env/backend.hcl`. Chỉ nhập tên bucket. Repo hiện cấu hình vùng `ap-southeast-1`.

Trong **Settings → Environments**, tạo từng Environment cần dùng. Chỉ cho phép nhánh tương ứng triển khai và bảo vệ nhánh đó. Nên bật **Required reviewers** và **Prevent self-review** cho `terraform-production`. Cả plan và apply đều dùng Environment tương ứng, nên quy tắc duyệt áp dụng cho cả hai.

| GitHub Environment | Environment variables | Environment secrets |
| --- | --- | --- |
| `terraform-dev` | `AWS_TERRAFORM_ROLE_ARN` | `TF_DB_PASSWORD` |
| `terraform-staging` | `AWS_TERRAFORM_ROLE_ARN`, `ENV_TFVARS` | `TF_DB_PASSWORD` |
| `terraform-production` | `AWS_TERRAFORM_ROLE_ARN`, `ENV_TFVARS` | `TF_DB_PASSWORD` |
| `terraform-shared` | `AWS_TERRAFORM_ROLE_ARN` | Không cần mật khẩu DB |

- `AWS_TERRAFORM_ROLE_ARN` lấy từ output `terraform_ci_role_arns` theo đúng tên Environment.
- `TF_DB_PASSWORD` chỉ chứa giá trị mật khẩu DB hiện tại của môi trường, bỏ phần `db_password =` và dấu nháy HCL. Không đưa mật khẩu vào Git hoặc `ENV_TFVARS`.
- Dev đọc [dev.tfvars](env/dev.tfvars). Shared đọc [shared.tfvars](env/shared.tfvars) và yêu cầu thay email mẫu trước khi chạy.
- Với staging và production, dán toàn bộ nội dung HCL đã chỉnh từ [staging.tfvars.example](env/staging.tfvars.example) hoặc [production.tfvars.example](env/production.tfvars.example) vào `ENV_TFVARS`. Terraform tự tính tên repository ECR theo môi trường. Xóa các trường `release_bucket_name` và `release_image_prefix` cũ. Giữ `environment` khớp đích.

## Khi gặp lỗi

- **Sai nhánh** — chọn nhánh trùng môi trường cho dev hoặc staging. Chọn `main` cho production và shared.
- **OIDC bị từ chối** — kiểm tra ARN, subject chứa `terraform-<target>`, ID repo, nhánh và thời lượng phiên.
- **State bị khóa** — kiểm tra run hoặc tiến trình Terraform đang giữ khóa. Nếu apply bị gián đoạn, xem trạng thái thực tế và lập lại plan trước khi tiếp tục.
- **Cần hoàn tác** — hoàn nguyên thay đổi cấu hình trong Git, xem plan mới và apply sau khi duyệt. Việc hoàn nguyên mã không tự khôi phục dữ liệu đã xóa.
