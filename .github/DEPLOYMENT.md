# Phát hành Orderly

## Chọn luồng

| Mục tiêu | Thao tác | Điều kiện thành công |
| --- | --- | --- |
| Kiểm tra pull request | Mở PR | Compose, ShellCheck, Ruff, test frontend, pytest với PostgreSQL và Redis, test điều phối, Nginx và quét bảo mật đều đạt |
| Dev | Push vào `dev` hoặc chọn **Orderly CI/CD · dev** trên nhánh này | Hai image trên ECR dev, EC2 dev chạy đúng release |
| Seed dev | Chọn **Deploy Orderly** trên `dev`, target `dev`, operation `seed` và để trống release | Chạy seed từ bản stable đang phục vụ. Script thêm dữ liệu mẫu khi menu trống |
| Seed staging | Chọn **Deploy Orderly** trên `staging`, target `staging`, operation `seed` và để trống release | Bản stable có hỗ trợ seed thực đơn sẽ bổ sung các cửa hàng, danh mục, món và ảnh mẫu còn thiếu |
| Staging | Push vào `staging`. Chọn **Deploy Orderly** trên `staging`, target `staging`, nhập ID từ **Orderly CI/CD · staging** | ALB trả đúng phiên bản, tạo và hủy được đơn thử nghiệm |
| Production | Push vào `main`. Chọn **Deploy Orderly** trên `main`, target `production`, nhập ID từ **Orderly CI/CD · production** | Dùng bản build cho HEAD của `main`, có phê duyệt độc lập và biên bản diễn tập |
| Khôi phục | Chọn `rollback` ở môi trường tương ứng. Với production, nhập cả ID bản ổn định trước đó | Triển khai lại hai digest và phiên bản cấu hình đã lưu. Không chạy migration hay seed |

Khi chạy thủ công workflow CI/CD của môi trường, có thể tích `deploy` để triển khai ngay sau khi publish thành công. Mỗi release chỉ dùng trong môi trường đã publish và có ID `<git-sha>-<run-id>-<attempt>`. Chạy lại toàn bộ CI sẽ tạo ID mới. Khi một lần push image bị ngắt giữa chừng, không dùng lại tag đã ghi. Chỉ coi cặp image là hợp lệ sau khi có `builds/<release>.json` trong S3.

CI lưu báo cáo Gitleaks đã che giá trị, Trivy và hai SBOM CycloneDX trong artifact `security-<attempt>` tối đa 30 ngày. Lỗi công cụ, secret bị phát hiện và lỗ hổng High hoặc Critical có bản vá đều chặn phát hành. Nhóm vận hành cần xem cả phát hiện chưa có bản vá trong báo cáo. Quy trình không có nút bỏ qua kiểm tra.

## Điều kiện bên ngoài workflow

Terraform tạo tài nguyên AWS và xuất các biến tương ứng cho GitHub Actions. Quy trình cấu hình từng môi trường và sơ đồ state nằm trong [hướng dẫn Terraform cho CI/CD](../terraform/terraform/DELIVERY.md).

Thiết lập dưới đây thuộc GitHub và AWS. Workflow không tự tạo hạ tầng hoặc chạy Terraform. Giữ state, secret, VPC và dữ liệu riêng cho mỗi môi trường. Lập và duyệt kế hoạch hạ tầng riêng trước khi chuyển từ cấu hình dev cũ.

1. Tạo hai GitHub Environment `publish-<env>` và `<env>` cho từng môi trường. Giới hạn cả hai theo nhánh tương ứng trong bảng. Bật required reviewers và ngăn tự phê duyệt ở production. Workflow kiểm tra thêm [lịch sử phê duyệt của lần chạy](https://docs.github.com/en/rest/actions/workflow-runs#get-the-review-history-for-a-workflow-run). Nếu thiếu phê duyệt độc lập, bước cấp thông tin AWS sẽ không chạy.
2. Mỗi môi trường dùng hai role OIDC dành cho publish và deploy với audience `sts.amazonaws.com` và [subject của GitHub Environment](https://docs.github.com/en/actions/reference/security/oidc) dạng `repo:<owner>/<repo>:environment:<tên>`. Dùng đúng định dạng có ID nếu repo bật immutable subjects. Role deploy cần cho phép phiên STS dài 7200 giây. Role cũ chỉ tin cậy `ref:refs/heads/dev` không dùng được cho job Environment.
3. Mỗi môi trường dùng hai repository ECR có tag bất biến và bucket S3 riêng tư bật versioning. Giữ image và phiên bản secret đủ lâu cho cả cửa sổ rollback. Tách quyền ghi `builds/*`, `dev/*`, `staging/*` và `production/*`. Bật chính sách [ghi có điều kiện](https://docs.aws.amazon.com/AmazonS3/latest/userguide/conditional-writes.html) cho `builds/*` và `*/runs/*`. Không áp dụng điều kiện chỉ tạo mới cho `stable.json`.
4. Trên staging và production, dùng ASG cố định ít nhất hai EC2 ở hai AZ, private subnet, ALB và target group instance kiểm tra `/alb-ready`. Trỏ `ALB_URL` vào output Terraform. Workflow chấp nhận HTTP với DNS mặc định do AWS cấp và HTTPS với domain có chứng chỉ. Giữ ASG health check loại `EC2`. Script tự deregister và register từng target, chờ hết draining tối đa 390 giây. Không chạy instance refresh, scale-in hoặc cơ chế phát hành khác đồng thời. Theo dõi riêng máy không qua readiness vì health check EC2 không tự phát hiện lỗi ứng dụng.
5. Trên EC2 cần Docker Compose hỗ trợ `!reset`, Python 3, AWS CLI, SSM Agent, IMDSv2 cho container, kết nối SSM, ECR, S3, Secrets Manager, CloudWatch Logs và log group có sẵn. Nếu dùng endpoint S3 có policy giới hạn, cấp thêm quyền đọc prefix release phù hợp. Cài `application/scripts/bootstrap-release.sh` và `deploy-ec2.sh` cùng thư mục trong launch template. User-data gọi bootstrap một lần sau khi Docker sẵn sàng với bốn biến `AWS_REGION`, `APP_ENV`, `RELEASE_BUCKET`, `LOG_GROUP`. Máy thay thế chỉ tải `<env>/stable.json`.
6. Với cụm mới chưa có stable, đợi Docker và SSM sẵn sàng rồi chọn `initialize` đúng lần đầu. Bootstrap không tìm thấy stable sẽ dừng và máy chưa nhận traffic. Chỉ khởi tạo khi không có target healthy. Lần đầu chưa có hồ sơ để tự khôi phục. Chuẩn bị dữ liệu cửa hàng và món có sẵn trên staging. Không trỏ staging đến URL hoặc cơ sở dữ liệu production.
7. Tạo alarm CloudWatch theo SLO thực tế. Theo dõi tỷ lệ lỗi ALB/target 5xx, p95, tải EC2, RDS, Valkey, độ tuổi task và số target healthy. Ngưỡng khi rút một máy phải phù hợp với tải đã đo. Cấu hình CloudWatch Agent nếu cần RAM và đĩa. Xác nhận subscription SNS và thử nhận cảnh báo. Không mở production trước khi diễn tập được ghi nhận.

### GitHub Actions Variables

| Phạm vi | Tên biến và mục đích |
| --- | --- |
| `publish-dev`, `publish-staging`, `publish-production` | `AWS_PUBLISH_ROLE_ARN`, `AWS_REGION`, `RELEASE_BUCKET`, `ECR_REPOSITORY_PREFIX` từ `github_publish_variables` của môi trường tương ứng |
| `dev`, `staging`, `production` | `AWS_REGION`, `RELEASE_BUCKET`, `ECR_REPOSITORY_PREFIX`, `AWS_DEPLOY_ROLE_ARN`, `APP_CONFIG_SECRET_ID`, `ALB_URL`, `LOG_GROUP`, `ALERT_TOPIC_ARN` từ `github_deploy_variables` của môi trường |
| dev | `EC2_INSTANCE_ID`. Cả tùy chọn `seed_demo_data` khi deploy và chế độ `seed` có thể tạo tài khoản demo có mật khẩu công khai |
| staging, production | `ASG_NAME`, `TARGET_GROUP_ARN`, `DB_IDENTIFIER`, `ROLLOUT_ALARMS` gồm tên metric alarm phân cách bằng dấu phẩy. `MIN_SERVING_TARGETS` mặc định 1, `OBSERVE_SECONDS` mặc định 180 và tối thiểu 120 |
| production | `PRODUCTION_DRILL_EVIDENCE` là URL HTTPS của biên bản đã được duyệt. Người duyệt phải kiểm tra nội dung. Pipeline chỉ kiểm tra định dạng đường dẫn |

### Phân quyền

- Publisher chỉ có quyền đăng nhập, mô tả repository, push, lấy digest ECR và ghi `builds/*`.
- Mỗi role deploy được đọc build, đọc và ghi hồ sơ môi trường mình, chỉ xóa `<env>/inflight.json`. Để phân biệt hồ sơ chưa tồn tại với lỗi truy cập, cần quyền liệt kê bucket phù hợp. Cấp `DescribeSecret` trên secret cấu hình, gửi SSM tới đúng instance hoặc tag môi trường với document AWS-RunShellScript, xem kết quả và publish vào SNS tương ứng.
- Role staging và production được mô tả ASG, target health, alarm và RDS. Giới hạn thay đổi target vào đúng ARN. Quyền chạy SSM tương đương chạy với quyền root. Giới hạn người được chỉnh workflow và phê duyệt.
- EC2 chỉ đọc release của môi trường mình, pull hai repository, ghi log, đọc secret cấu hình theo VersionId và credentials DB hiện hành, giải mã KMS và truy cập media theo quyền ứng dụng. Không cấp quyền ghi hồ sơ phát hành cho EC2.

## Xử lý sự cố và nghiệm thu

Mỗi lần chạy giữ khóa `<env>/inflight.json`, tạo hồ sơ `<env>/runs/<run-id>-<attempt>.json` và chỉ cập nhật `<env>/stable.json` khi hoàn tất. Trường `previous` trỏ đến hồ sơ có thể khôi phục. Khi có lỗi xác định, khôi phục máy đang cập nhật trước rồi lần lượt khôi phục các máy đã đổi theo thứ tự ngược. Không rút máy tiếp theo nếu thiếu công suất.

Nếu runner bị hủy, SSM mất phản hồi, rollback lỗi hoặc chưa chắc S3 đã ghi stable, giữ khóa. Đối chiếu run ID, command ID trong log, SSM Run Command, liên kết `/opt/orderly/current`, phiên bản từng API, worker và target health. Chỉ xóa đúng khóa môi trường sau khi xác nhận lệnh cũ đã kết thúc và cụm đã đồng nhất với stable. Không đăng ký lại máy chưa đạt readiness.

Migration chạy một lần trên máy đầu dưới khóa advisory PostgreSQL. Kiểm tra checksum các migration cũ và truy vấn menu bằng bản đang chạy chỉ phát hiện một phần lỗi tương thích. Dùng quy trình mở rộng rồi thu gọn schema. Trước thay đổi rủi ro cần kiểm chứng PITR và khôi phục RDS trong môi trường cô lập. Rollback ứng dụng không hoàn tác dữ liệu.

Biên bản diễn tập cần ghi release ID, tải khi thiếu một máy, kết quả thay EC2, lỗi readiness ở máy thứ nhất và thứ hai, rollback khi image cũ không còn trên đĩa, thay đổi secret, phục hồi DB, tình trạng worker và cảnh báo. Ghi người quyết định, thời gian bắt đầu, thời điểm phục hồi và liên kết log. Kiểm thử đặt hàng staging tạo một bản ghi đơn đã hủy. Production chỉ chạy kiểm tra đọc và probe worker.
