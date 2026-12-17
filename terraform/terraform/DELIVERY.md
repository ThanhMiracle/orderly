# Terraform cho CI/CD Orderly

Cả ba môi trường dùng cấu hình trong `dev/` và các module trong `modules/`. Chọn môi trường bằng `ENV` trong Makefile.

| Môi trường | Workspace | S3 state key | Kiến trúc |
| --- | --- | --- | --- |
| dev | `default` | `dev/terraform.tfstate` | Một EC2. Terraform quản lý ECR, kho release S3 và OIDC dùng chung |
| staging | `staging` | `environments/staging/dev/terraform.tfstate` | ASG, hai AZ, ALB, lưu trữ ứng dụng riêng |
| production | `production` | `environments/production/dev/terraform.tfstate` | ASG, hai AZ, ALB, RDS Multi-AZ và Valkey có failover |

Dùng cùng tài khoản và vùng AWS cho cấu hình mẫu. State dev hiện tại được giữ theo workspace mặc định. Xem các mục `moved` trong plan khi chuyển EC2 và ALB attachment sang địa chỉ có `[0]`. Nếu backend đã từng dùng workspace ngoài `default`, xác định state đang được quản lý trước khi đổi tiền tố workspace. Danh sách workspace và các key trong bảng cũng cần nằm trong quyền IAM của người vận hành Terraform.

Nếu nhận `Backend configuration changed` sau khi cập nhật repo, kiểm tra `env/backend.hcl` vẫn trỏ đúng bucket và vùng của dev. Nếu thay đổi duy nhất là `workspace_key_prefix`, chạy `make init ENV=dev INIT_ARGS=-reconfigure` một lần, rồi dùng `TF_WORKSPACE=default terraform -chdir=dev state list` để kiểm tra các tài nguyên dev hiện có trước khi lập plan. Prefix mới chỉ ảnh hưởng workspace ngoài `default`. Nếu bucket, key dev hoặc đường dẫn state của workspace đã dùng thay đổi, xác định vị trí state cũ trước khi khởi tạo lại.

## Module dùng chung

| Module | Cấu hình nhận từ môi trường |
| --- | --- |
| [asg](modules/asg) | AMI, instance profile, subnet, target group, các mức công suất và user-data. Module tạo launch template và ASG |
| [cloudwatch](modules/cloudwatch) | Log group tùy chọn, thời gian lưu log, alarm đơn hoặc metric math và đích nhận cảnh báo |
| [sns](modules/sns) | Tên topic và email nhận cảnh báo nếu có |
| [github-oidc-role](modules/github-oidc-role) | Provider ARN, subject của GitHub Environment và thời lượng phiên. Root gắn các policy truy cập riêng của Orderly |
| [alb](modules/alb) | Listener, target group, chứng chỉ và alias Route 53 tùy chọn |

Nếu đã apply cấu hình trước khi tách module, chạy lại init cho workspace và kiểm tra plan. Các block `moved` ánh xạ launch template, ASG, log group, alarm, SNS, DNS và IAM role sang địa chỉ module. Các tài nguyên này cần xuất hiện dưới dạng chuyển địa chỉ. Kiểm tra kỹ plan nếu có thay thế hoặc xóa tài nguyên.

## Role OIDC theo GitHub Environment

| GitHub Environment | Subject | Biến chứa ARN |
| --- | --- | --- |
| `publish` | `repo:nilnguyen2k/orderly:environment:publish` | `AWS_PUBLISH_ROLE_ARN` |
| `dev` | `repo:nilnguyen2k/orderly:environment:dev` | `AWS_DEPLOY_ROLE_ARN` |
| `staging` | `repo:nilnguyen2k/orderly:environment:staging` | `AWS_DEPLOY_ROLE_ARN` |
| `production` | `repo:nilnguyen2k/orderly:environment:production` | `AWS_DEPLOY_ROLE_ARN` |

Mỗi role cũng chấp nhận subject có ID của cùng môi trường. Trust policy yêu cầu audience
`sts.amazonaws.com`, nhánh `refs/heads/dev`, owner ID `107827974` và repository ID `1482085997` cho cả hai định dạng.
Đặt ARN ở cấp Environment để mỗi job lấy đúng role. Khi triển khai hạ tầng staging hoặc production,
Terraform sẽ gắn policy triển khai của môi trường đó vào role tương ứng.

## Thiết lập dev trước

1. Kiểm tra bucket state trong `env/backend.hcl` và `env/dev.tfvars.secret`. Tài liệu bootstrap ở [README Terraform](README.md).
2. Kiểm tra cấu hình OIDC trong `env/dev.tfvars`. Workspace dev quản lý provider GitHub dùng chung trong tài khoản AWS. Nếu provider thuộc một cấu hình khác, đặt `create_github_oidc_provider = false`. Giữ giá trị hiện tại nếu provider do state dev quản lý.
3. Từ thư mục này, dùng `make prepare-docker`, `make init ENV=dev` và `make plan ENV=dev`. Xem plan rồi dùng `make apply ENV=dev`. Tạo GitHub Environments `publish` và `dev`, chỉ cho phép nhánh `dev` đã bảo vệ.
4. Trong `make output ENV=dev`, đưa `github_repository_variables` vào biến cấp repo, `github_publish_role_arn` vào `AWS_PUBLISH_ROLE_ARN` của `publish` và `github_deploy_variables` vào `dev`. Trust policy đổi sang GitHub Environment nên role triển khai cần cài cùng workflow mới.
5. Đặt biến repository `ENABLE_AWS_RELEASE=true` sau khi cấu hình xong GitHub Environments và các biến ở bước trên. Chạy **Orderly CI/CD** trên nhánh `dev` để phát hành lên ECR và triển khai dev. Lần đầu chuyển từ workflow dùng tag cũ, hệ thống chưa có hồ sơ stable trên S3 để tự rollback. Giữ bản cũ và cấu hình cần thiết để khôi phục thủ công trong lần chuyển này.

## Tạo staging rồi production

1. Sao chép `env/staging.tfvars.example` hoặc `env/production.tfvars.example` thành file `.tfvars` tương ứng. Điền bucket release và ECR prefix từ output dev. Nếu dùng file sao chép từ bản cũ, đồng bộ `github_deploy_repository` và `github_deploy_repository_ids` với bản mẫu hiện tại. Nếu file riêng còn các giá trị mẫu `alb_domain`, `alb_certificate_arn`, `alb_hosted_zone_id` và `app_cookie_secure`, bỏ chúng để dùng cấu hình mặc định. Mở output `alb_url` để dùng trực tiếp DNS của ALB qua HTTP. Terraform tự cấu hình cookie theo giao thức của listener.
2. Tạo `env/staging.tfvars.secret` hoặc `env/production.tfvars.secret` với `db_password` riêng. File secret và hai file `.tfvars` của các môi trường triển khai được bỏ qua trong Git.
3. Chọn `make init ENV=staging` và `make plan ENV=staging`. Duyệt plan, apply và đưa `github_deploy_variables` vào GitHub Environment tương ứng. Với production dùng `ENV=production`. Các biến repo từ dev dùng chung.
4. Đợi các EC2 có SSM, ALB có DNS hợp lệ và RDS có thời điểm PITR. Cụm mới chưa có manifest stable sẽ chờ lần triển khai `initialize`. Dùng danh mục thử nghiệm riêng để staging chạy được kiểm thử đặt và hủy đơn. Xác nhận đăng ký SNS nếu có `alert_email`.
5. Diễn tập thay EC2, thiếu một máy, lỗi trên từng máy khi deploy và phục hồi dữ liệu ở staging. Xác nhận tải và điều chỉnh `fleet_size`, `min_serving_targets` và các ngưỡng alarm trước khi đặt `STAGING_DRILL_EVIDENCE` và mở phê duyệt production. [Cấu hình workflow và vận hành](../../.github/DEPLOYMENT.md)

ASG dùng health check EC2 để tránh thay máy khi runner đang rút target. ALB dùng `/alb-ready` để chờ ứng dụng sẵn sàng. Khi tạo hoặc thay máy, user-data lấy `stable.json` từ kho release và kéo hai digest cùng phiên bản cấu hình đã lưu. Cập nhật launch template không tự thay các máy đang chạy. Kiểm tra việc thay máy trong cửa sổ hạ tầng riêng với lần phát hành ứng dụng.

Terraform tạo log group, topic SNS và ba alarm được workflow sử dụng trên staging và production. Ngưỡng khởi đầu là ít nhất một target đang phục vụ, 1% HTTP 5xx và p95 500 ms. Hiệu chỉnh theo staging. RAM, đĩa và độ tuổi hàng đợi liên tục cần cấu hình thu thập chỉ số bổ sung nếu dùng làm chỉ tiêu vận hành. Probe worker trong workflow vẫn kiểm tra độ tuổi task mỗi lần triển khai.

DNS mặc định của ALB dùng HTTP. Chỉ dùng tài khoản và đơn hàng thử nghiệm với cấu hình này vì thông tin đăng nhập, cookie và đơn hàng truyền giữa trình duyệt và ALB không được mã hóa. Khi có domain và chứng chỉ ACM, đặt `alb_domain`, `alb_certificate_arn` và tùy chọn `alb_hosted_zone_id` nếu muốn Terraform tạo alias. Cập nhật `ALB_URL` từ output mới và triển khai lại để ứng dụng đọc phiên bản secret mới. [Giới hạn HTTPS với DNS mặc định của ALB](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-troubleshooting.html#https-requests-sent-to-the-load-balancer-return-net-err-cert-common-name-invalid)
