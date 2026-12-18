# Luồng CI/CD Orderly

Mỗi workflow gọi [các bước kiểm thử và publish](../.github/workflows/orderly.yml) và [các bước deploy](../.github/workflows/deploy.yml) trong cùng commit. Pull request chỉ chạy kiểm thử. Mỗi nhánh phát hành độc lập, có Release ID, image, manifest, khóa triển khai và lịch sử rollback riêng.

| Workflow | Nhánh | Khi push | GitHub Environments |
| --- | --- | --- | --- |
| [Orderly CI/CD · dev](../.github/workflows/dev.yml) | `dev` | Kiểm thử, publish, deploy | `publish-dev`, `dev` |
| [Orderly CI/CD · staging](../.github/workflows/staging.yml) | `staging` | Kiểm thử và publish | `publish-staging`, `staging` |
| [Orderly CI/CD · production](../.github/workflows/production.yml) | `main` | Kiểm thử và publish | `publish-production`, `production` |

## 1. Kiểm thử và đóng gói

1. Khởi động PostgreSQL và Redis để test, kiểm tra Docker Compose, ShellCheck, Ruff và unit test các script triển khai.
2. Chạy test backend với PostgreSQL/Redis và test frontend.
3. Build hai image Docker `orderly-backend` và `orderly-web`, rồi kiểm tra cấu hình Nginx.
4. Quét bảo mật, tải báo cáo từ `application/reports/` thành artifact `security-<attempt>` (lưu 30 ngày, kể cả khi job lỗi).
5. Với push và lần chạy thủ công trên nhánh tương ứng, lưu hai image đã kiểm thử vào artifact `images-<attempt>` trong một ngày.

Release ID có dạng `<git-sha>-<run-id>-<attempt>`. Chạy lại toàn bộ workflow tạo ID mới. Nếu kiểm thử lỗi, workflow dừng trước bước publish.

## 2. Publish bản đã kiểm thử

Job `publish` lấy quyền AWS qua OIDC từ GitHub Environment `publish-<env>` và kiểm tra đích ECR và S3 trước khi đăng nhập ECR.

1. Tải lại artifact image từ `verify`, đăng nhập Amazon ECR.
2. Đẩy backend và web lên hai ECR repository có tag bất biến.
3. Lấy digest của từng image, ghi manifest `builds/<release-id>.json` vào S3 release bucket. Manifest chứa môi trường, Git SHA, hai image digest, nội dung Compose và checksum migration.

Chỉ sau khi manifest được ghi thành công, release mới được coi là đã phát hành. Release ID và hai image được hiện trong Summary của job `publish`. Nếu job này lỗi hoặc bị skip thì bước triển khai của lần chạy đó cũng dừng.

## 3. Triển khai tự động lên dev

Khi `publish` thành công, job `deploy` gọi workflow dùng chung **Deploy Orderly** với `target=dev` và release ID vừa tạo. Job triển khai gắn GitHub Environment `dev`, lấy AWS credentials bằng `AWS_DEPLOY_ROLE_ARN` của môi trường này. Runner gọi `application/scripts/send-release.sh` và `application/scripts/rollout.py`:

1. Đọc manifest build trong S3, kiểm tra release, image digest, Compose và lịch sử migration.
2. Tạo hồ sơ lần triển khai `dev/runs/<run-id>-<attempt>.json` và khóa `dev/inflight.json` để tránh hai lần triển khai cùng lúc.
3. Gửi lệnh qua AWS Systems Manager (SSM) tới EC2 dev: chạy migration, kéo image theo digest, khởi động lại container và kiểm tra readiness.
4. Smoke test qua `ALB_URL`. Khi thành công, cập nhật `dev/stable.json` thành release hiện tại rồi xóa khóa.

Dev chỉ có một EC2, nên lúc cập nhật có thể gián đoạn. Dev có thể cập nhật khi thiếu liên kết `/opt/orderly/current` của bản cũ. Workflow kiểm tra bản mới trước khi cập nhật `stable.json` và khôi phục bản stable nếu lần cập nhật thất bại.

- Để cập nhật dev, chọn **Orderly CI/CD · dev → Run workflow** trên nhánh `dev`. Bật `seed_demo_data` nếu muốn chạy seed trong lần triển khai này.
- Để chỉ chạy seed, chọn **Deploy Orderly → Run workflow** trên nhánh `dev`, đặt `target=dev`, `operation=seed` và để trống `release`. Workflow dùng image của bản dev đang stable, chạy seed và giữ các container đang phục vụ.

Seed thêm bộ dữ liệu mẫu khi menu trống. Khi menu đã có món, script giữ dữ liệu hiện tại và báo bỏ qua.

## 4. Triển khai staging và production

Trong **Actions**, chọn workflow CI/CD tương ứng, **Run workflow**, chọn đúng nhánh trong bảng và tích `deploy`. Hoặc mở **Deploy Orderly** trên cùng nhánh, chọn đúng `target`, `operation=deploy` và nhập Release ID trong Summary của job publish thuộc chính môi trường đó. Với cụm mới chưa có `stable.json`, chọn `initialize` cho lần đầu khi chưa có target healthy.

Hai môi trường này dùng Auto Scaling Group có nhiều EC2 và ALB. Workflow kiểm tra trạng thái ASG, target, CloudWatch alarms và khả năng khôi phục RDS. Nó chạy migration một lần, rồi lần lượt rút từng EC2 khỏi ALB, cập nhật qua SSM, đưa máy trở lại và chờ healthy. Sau đó smoke test, quan sát thêm tối thiểu 120 giây (mặc định 180 giây) rồi mới ghi `<environment>/stable.json`. Staging còn thử tạo và hủy một đơn khách thử nghiệm.

Production kiểm tra release thuộc production, Git SHA khớp HEAD của `main`, URL HTTPS `PRODUCTION_DRILL_EVIDENCE` và người phê duyệt độc lập. Mỗi lần triển khai kiểm tra digest, hash Compose và lịch sử migration của môi trường nhận bản phát hành.

## 5. Rollback và sự cố

Trong **Deploy Orderly**, chọn `operation=rollback` và môi trường cần khôi phục. Script đọc bản `previous` từ `<environment>/stable.json`, triển khai lại image digest và phiên bản cấu hình đã lưu. Production yêu cầu nhập release ID của bản stable trước đó để xác nhận. Rollback không chạy migration hoặc seed, và **không hoàn tác dữ liệu database**.

Nếu một bước cập nhật có lỗi xác định, script cố phục hồi các máy đã đổi về bản stable trước đó. Nếu kết quả SSM không rõ, runner bị ngắt hoặc chưa chắc con trỏ stable đã được ghi, khóa `<environment>/inflight.json` có thể được giữ lại. Khi đó cần đối chiếu log workflow, lệnh SSM, trạng thái máy và ALB trước khi xử lý khóa. Job báo lỗi qua SNS sau khi đã lấy được AWS credentials.

## Biến GitHub cần đặt ở đâu?

Vào **Repository → Settings → Secrets and variables → Actions → Variables** để đặt các biến cấp repository. Với biến theo môi trường, vào **Settings → Environments → tên môi trường → Environment variables**. Các workflow hiện tại dùng `vars.*`, tức **Actions Variables**, không đọc từ `secrets.*` cho các tên dưới đây.

1. Sau khi apply môi trường, chạy `make output ENV=<env>` trong `terraform/terraform`. Đặt cả bốn biến từ `github_publish_variables` vào GitHub Environment `publish-<env>` tương ứng.
2. Với mỗi môi trường đã dựng, lấy `github_deploy_variables` từ `make output ENV=<env>` và nhập vào GitHub Environment `<env>`. Gỡ các biến release chung ở cấp repository sau khi chuyển sang biến theo môi trường.
3. Đặt thêm `PRODUCTION_DRILL_EVIDENCE` cho production và bật phê duyệt độc lập. Áp dụng giới hạn nhánh theo bảng cho cả publish và deploy.

Xem [danh sách biến và quyền](../.github/DEPLOYMENT.md) và [hướng dẫn dựng staging độc lập](../terraform/terraform/DELIVERY.md#dựng-staging-độc-lập).
