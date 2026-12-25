# Luồng CI/CD Orderly

Mỗi workflow phát hành gọi [các bước kiểm thử và publish](../.github/workflows/orderly.yml) và [các bước deploy](../.github/workflows/deploy.yml) trong cùng commit. Mỗi môi trường có hai repository ECR riêng và dùng tag bất biến làm Release ID.

| Workflow | Nhánh | Khi push | GitHub Environments |
| --- | --- | --- | --- |
| [Orderly CI/CD · dev](../.github/workflows/dev.yml) | `dev` | Kiểm thử, publish, deploy | `publish-dev`, `dev` |
| [Orderly CI/CD · staging](../.github/workflows/staging.yml) | `staging` | Kiểm thử và publish | `publish-staging`, `staging` |
| [Orderly CI/CD · production](../.github/workflows/production.yml) | `main` | Kiểm thử và publish | `publish-production`, `production` |
| [Orderly verification and release](../.github/workflows/orderly.yml) | Các nhánh còn lại | Kiểm thử và quét mã | |

## 1. Kiểm thử và đóng gói

1. Khởi động PostgreSQL và Redis để test, kiểm tra Docker Compose, ShellCheck, Ruff và unit test các script triển khai.
2. Chạy test backend với PostgreSQL/Redis và test frontend. Ghi coverage vào `reports/backend-coverage.xml` và `reports/frontend-lcov.info`.
3. Build hai image Docker `orderly-backend` và `orderly-web`, rồi kiểm tra cấu hình Nginx.
4. Quét bảo mật, rồi lưu báo cáo bảo mật và coverage từ `application/reports/` vào artifact `security-<attempt>` trong 30 ngày, kể cả khi job lỗi.
5. Quét mã Python và React bằng SonarQube khi có `SONAR_HOST_URL`. Scanner nhập hai báo cáo coverage từ cùng job `verify`.
6. Với workflow phát hành của `dev`, `staging` hoặc `main`, lưu hai image đã kiểm thử vào artifact `images-<attempt>` trong một ngày.

Release ID có dạng `<git-sha>-<run-id>-<attempt>`. Chạy lại toàn bộ workflow tạo ID mới. Nếu kiểm thử lỗi, workflow dừng trước bước publish.

### Cấu hình SonarQube

1. Tạo một project SonarQube Community Build cho mỗi nhánh. Key mặc định là `orderly` cho `main`, `orderly-dev` cho `dev`, `orderly-staging` cho `staging` và `orderly-feature:2Fcheckout` cho `feature/checkout`. Job `verify` in key đã chọn ở bước **Resolve SonarQube project for branch**.
2. Nếu đã tạo project với key khác, đặt repository variable `SONAR_PROJECT_KEYS` là JSON ánh xạ nhánh tới key, ví dụ `{"main":"orderly-main","dev":"orderly-development"}`. Dùng một key riêng cho mỗi nhánh. Những nhánh ngoài bảng ánh xạ dùng key mặc định.
3. Trong **Repository → Settings → Secrets and variables → Actions**, đặt repository variable `SONAR_HOST_URL` thành URL SonarQube trên EC2 mà GitHub-hosted runner có thể truy cập. Đặt repository secret `SONAR_TOKEN` thành token có quyền **Execute Analysis** trên các project tương ứng, chẳng hạn token của tài khoản CI được cấp quyền trên từng project. Khi chưa đặt URL, workflow bỏ qua bước quét.
4. SonarQube lưu kết quả từ mỗi lần push và mỗi lần chạy thủ công workflow phát hành vào project của nhánh tương ứng. Job `verify` trên pull request vẫn chạy các bước kiểm thử và quét bảo mật. Bước SonarQube bỏ qua các lần chạy của Dependabot.

## 2. Publish bản đã kiểm thử

Job `publish` lấy quyền AWS qua OIDC từ GitHub Environment `publish-<env>` và kiểm tra đích ECR trước khi đăng nhập.

1. Tải lại artifact image từ `verify`, đăng nhập Amazon ECR.
2. Đẩy backend và web lên hai ECR repository có tag bất biến.
3. Lấy digest của từng image và ghi Release ID cùng hai digest vào Summary của job `publish`.

Deploy yêu cầu cả hai repository có cùng tag. Nếu job publish lỗi hoặc bị skip, lần chạy đó dừng trước khi deploy.

## 3. Triển khai tự động lên dev

Khi `publish` thành công, job `deploy` gọi workflow dùng chung **Deploy Orderly** với `target=dev` và release ID vừa tạo. Job triển khai gắn GitHub Environment `dev`, lấy AWS credentials bằng `AWS_DEPLOY_ROLE_ARN` của môi trường này. Runner gọi `application/scripts/send-release.sh` và `application/scripts/rollout.py`:

1. Đọc lịch sử trong SSM Parameter Store và đối chiếu với EC2 qua Run Command. Tra hai digest theo tag trên ECR. Đọc Compose và checksum migration từ đúng commit Git trong tag.
2. Kiểm tra lịch sử migration, chọn phiên bản secret cấu hình và gửi cấu hình trực tiếp qua SSM. GitHub Actions giới hạn một lần triển khai mỗi môi trường, EC2 dùng `flock` cho từng lệnh.
3. EC2 kéo image theo digest, chạy migration, khởi động lại container và kiểm tra readiness.
4. Sau khi máy đạt readiness, liên kết `/opt/orderly/current` trỏ tới thư mục vừa triển khai. Runner kiểm tra qua `ALB_URL`.
5. Khi tất cả kiểm tra đạt, runner cập nhật hai mục `stable` và `previous` trong một lần ghi vào Parameter Store. Summary của job deploy hiển thị hai ID. Publish hoặc seed riêng không cập nhật lịch sử.

Dev có một EC2 nên có thể gián đoạn khi cập nhật. Nếu cập nhật thất bại và còn thông tin bản trước, workflow thử khôi phục bản đó.

- Để cập nhật dev, chọn **Orderly CI/CD · dev → Run workflow** trên nhánh `dev` và bật `deploy`. Dev và staging tự chạy seed khi triển khai.
- Để chỉ chạy seed, chọn **Deploy Orderly → Run workflow** trên nhánh `dev`, đặt `target=dev`, `operation=seed` và để trống `release`. Workflow dùng image của bản dev đang stable, chạy seed và giữ các container đang phục vụ.

Seed bổ sung dữ liệu mẫu còn thiếu trên dev và staging. Production chỉ khởi tạo hoặc cập nhật admin trong bước deploy.

## 4. Triển khai staging và production

Trong **Actions**, chọn workflow CI/CD tương ứng, **Run workflow**, chọn đúng nhánh trong bảng và tích `deploy`. Hoặc mở **Deploy Orderly** trên cùng nhánh, chọn đúng `target`, `operation=deploy` và nhập Release ID trong Summary của job publish thuộc chính môi trường đó. Với cụm trống, chọn `initialize` cho lần đầu khi chưa có target healthy.

Hai môi trường này dùng Auto Scaling Group có nhiều EC2 và ALB. Workflow kiểm tra trạng thái ASG, target, CloudWatch alarms và khả năng khôi phục RDS. Nó chạy migration một lần, rồi lần lượt rút từng EC2 khỏi ALB, cập nhật qua SSM, đưa máy trở lại và chờ healthy. Sau đó smoke test, quan sát thêm tối thiểu 120 giây (mặc định 180 giây) và xác nhận lại từng máy. Staging còn thử tạo và hủy một đơn khách thử nghiệm.

Production kiểm tra release thuộc production, Git SHA khớp HEAD của `main`, URL HTTPS `PRODUCTION_DRILL_EVIDENCE` và người phê duyệt độc lập. Mỗi lần triển khai kiểm tra digest, hash Compose và lịch sử migration của môi trường nhận bản phát hành.

Khi ASG thay máy, chọn `operation=repair` để đưa bản stable lên các EC2 trống. Nếu toàn bộ EC2 đã thay mới, runner vẫn có thể khôi phục cụm từ Parameter Store, Git và ECR. Chỉ dùng `initialize` cho cụm chưa có bản stable.

## 5. Rollback và sự cố

Mở **Actions → Deploy Orderly → Run workflow**. Chọn đúng nhánh, chọn `operation=rollback` và bỏ chọn `initialize`.

| Nhánh | target | release |
| --- | --- | --- |
| `dev` | `dev` | Để trống |
| `staging` | `staging` | Để trống |
| `main` | `production` | Nhập ID ở dòng **Rollback** trong Summary của lần deploy thành công gần nhất. Cần phê duyệt độc lập |

Runner lấy `previous` trong `/orderly/<tên repository bỏ đuôi -backend>/deployments`, ví dụ `/orderly/lab-oderly-staging/deployments`. Runner đối chiếu digest của cả hai image với ECR, lấy Compose từ commit Git, kiểm tra checksum và dùng đúng phiên bản secret cấu hình. Lần đầu chuyển đổi, nếu chưa có parameter, runner có thể dùng manifest cũ trên EC2. Không đọc hay ghi release trên S3.

Rollback không chạy migration, seed hoặc tạo đơn thử. **Dữ liệu và schema database giữ nguyên.** Giữ các migration tương thích với bản cũ. Trên cụm nhiều máy, ALB phải còn đủ target healthy khi rút từng máy. Sau khi khôi phục, workflow kiểm tra lại ALB, ứng dụng và CloudWatch trước khi cập nhật lịch sử.

Ví dụ, sau khi deploy A rồi B, rollback đưa A trở lại và B thành bản trước. Deploy lại B với cùng phiên bản cấu hình khi B đang chạy sẽ giữ A làm đích rollback. Nếu chưa có bản trước, workflow dừng trước khi đổi container.

Nếu một bước cập nhật có lỗi xác định, script cố phục hồi các máy đã đổi về bản trước đó. Nếu kết quả SSM không rõ hoặc runner bị ngắt, cần đối chiếu log workflow, lệnh SSM, trạng thái máy và ALB trước khi chạy lại. Job báo lỗi qua SNS sau khi đã lấy được AWS credentials.

## Biến GitHub cần đặt ở đâu?

Vào **Repository → Settings → Secrets and variables → Actions → Variables** để đặt các biến cấp repository. Với biến theo môi trường, vào **Settings → Environments → tên môi trường → Environment variables**. Các workflow hiện tại dùng `vars.*`, tức **Actions Variables**, không đọc từ `secrets.*` cho các tên dưới đây.

1. Sau khi apply môi trường, chạy `make output ENV=<env>` trong `terraform/terraform`. Đặt cả ba biến từ `github_publish_variables` vào GitHub Environment `publish-<env>` tương ứng.
2. Với mỗi môi trường đã dựng, lấy `github_deploy_variables` từ `make output ENV=<env>` và nhập vào GitHub Environment `<env>`. Gỡ các biến release chung ở cấp repository sau khi chuyển sang biến theo môi trường.
3. Đặt thêm `PRODUCTION_DRILL_EVIDENCE` cho production và bật phê duyệt độc lập. Áp dụng giới hạn nhánh theo bảng cho cả publish và deploy.

Xem [danh sách biến và quyền](../.github/DEPLOYMENT.md) và [hướng dẫn dựng staging độc lập](../terraform/terraform/DELIVERY.md#dựng-staging-độc-lập).
