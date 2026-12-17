# Luồng CI/CD Orderly hiện tại

Tài liệu này mô tả cấu hình trong `.github/workflows/orderly.yml` và `.github/workflows/deploy.yml` của nhánh `dev`. Repo GitHub được cấu hình trong Terraform là `ThanhMiracle/orderly`. Workflow dùng GitHub Actions để kiểm tra và phát hành ứng dụng; Terraform tạo hạ tầng AWS và xuất các giá trị cần nhập vào GitHub, chứ không chạy trong mỗi lần CI/CD.

## Nhìn nhanh

```text
Pull request ────────────────> verify
Push vào dev ────────────────> verify ──> publish ──> deploy dev
Chạy Orderly CI/CD trên dev ─> verify ──> publish ──> deploy dev
Chạy Deploy Orderly trên dev ────────────────────────> deploy staging / production / rollback
```

Mọi job triển khai chỉ chạy từ nhánh `dev`. Pull request chỉ chạy `verify`. `publish` là tên một GitHub Environment dùng cho job phát hành image; nó không phải môi trường chạy ứng dụng.

## 1. `verify`: kiểm tra và đóng gói

Workflow **Orderly CI/CD** tự chạy khi mở/cập nhật pull request hoặc push vào `dev`; cũng có thể chạy thủ công bằng **Run workflow**. Job `verify` thực hiện theo thứ tự:

1. Khởi động PostgreSQL và Redis để test, kiểm tra Docker Compose, ShellCheck, Ruff và unit test các script triển khai.
2. Chạy test backend với PostgreSQL/Redis và test frontend.
3. Build hai image Docker `orderly-backend` và `orderly-web`, rồi kiểm tra cấu hình Nginx.
4. Quét bảo mật, tải báo cáo từ `application/reports/` thành artifact `security-<attempt>` (lưu 30 ngày, kể cả khi job lỗi).
5. Chỉ khi đây là lần chạy trên `dev`, không phải pull request, **và** biến GitHub Actions `ECR_REPOSITORY_PREFIX` có giá trị: lưu đúng hai image vừa build vào artifact `images-<attempt>` (lưu 1 ngày) và xuất release ID cho job sau.

Release ID có dạng `<git-sha>-<run-id>-<attempt>`, ví dụ một SHA 40 ký tự theo sau bởi ID lần chạy và số lần thử. Chạy lại workflow sẽ tạo ID mới. Nếu bước kiểm tra thất bại thì `publish` và `dev` không chạy.

## 2. `publish`: đưa bản đã kiểm tra lên AWS

Job `publish` cần `verify` thành công, chạy từ `dev` và nhận được release ID. Job gắn GitHub Environment `publish`, lấy AWS credentials qua OIDC bằng role trong `AWS_PUBLISH_ROLE_ARN`, sau đó:

1. Tải lại artifact image từ `verify`, đăng nhập Amazon ECR.
2. Đẩy backend và web lên hai ECR repository có tag bất biến.
3. Lấy digest của từng image, ghi manifest `builds/<release-id>.json` vào S3 release bucket. Manifest chứa Git SHA, hai image digest, nội dung Compose và checksum migration.

Chỉ sau khi manifest được ghi thành công, release mới được coi là đã phát hành. Release ID và hai image được hiện trong Summary của job `publish`. Nếu job này lỗi hoặc bị skip thì deploy dev phụ thuộc vào nó cũng không chạy.

## 3. `dev`: triển khai tự động

Khi `publish` thành công, job `dev` gọi workflow dùng chung **Deploy Orderly** với `target=dev` và release ID vừa tạo. Job triển khai gắn GitHub Environment `dev`, lấy AWS credentials bằng `AWS_DEPLOY_ROLE_ARN` của môi trường này. Runner gọi `application/scripts/send-release.sh` và `application/scripts/rollout.py`:

1. Đọc manifest build trong S3, kiểm tra release, image digest, Compose và lịch sử migration.
2. Tạo hồ sơ lần triển khai `dev/runs/<run-id>-<attempt>.json` và khóa `dev/inflight.json` để tránh hai lần triển khai cùng lúc.
3. Gửi lệnh qua AWS Systems Manager (SSM) tới EC2 dev: chạy migration, kéo image theo digest, khởi động lại container và kiểm tra readiness.
4. Smoke test qua `ALB_URL`. Khi thành công, cập nhật `dev/stable.json` thành release hiện tại rồi xóa khóa.

Dev chỉ có một EC2, nên lúc cập nhật có thể gián đoạn. Tùy chọn `seed_demo_data` chỉ có khi chạy thủ công **Orderly CI/CD** và được chuyển vào lần triển khai dev.

## 4. `staging` và `production`: triển khai thủ công

Mở **Actions → Deploy Orderly → Run workflow** trên nhánh `dev`, chọn `target`, `operation=deploy` và nhập release ID lấy từ `publish`. Workflow còn xác nhận commit của lần chạy vẫn là HEAD hiện tại của nhánh `dev`. Với cụm mới chưa có `stable.json`, chọn `initialize` cho lần đầu khi chưa có target healthy.

Hai môi trường này dùng Auto Scaling Group có nhiều EC2 và ALB. Workflow kiểm tra trạng thái ASG, target, CloudWatch alarms và khả năng khôi phục RDS. Nó chạy migration một lần, rồi lần lượt rút từng EC2 khỏi ALB, cập nhật qua SSM, đưa máy trở lại và chờ healthy. Sau đó smoke test, quan sát thêm tối thiểu 120 giây (mặc định 180 giây) rồi mới ghi `<environment>/stable.json`. Staging còn thử tạo và hủy một đơn khách thử nghiệm.

Production có thêm điều kiện: phải triển khai **đúng release đang stable ở staging**, có `STAGING_DRILL_EVIDENCE` là URL HTTPS và có người khác phê duyệt GitHub Environment `production`. Workflow kiểm tra lịch sử phê duyệt của chính lần chạy. Production không seed dữ liệu demo.

## 5. Rollback và sự cố

Trong **Deploy Orderly**, chọn `operation=rollback` và môi trường cần khôi phục. Script đọc bản `previous` từ `<environment>/stable.json`, triển khai lại image digest và phiên bản cấu hình đã lưu. Production yêu cầu nhập release ID của bản stable trước đó để xác nhận. Rollback không chạy migration hoặc seed, và **không hoàn tác dữ liệu database**.

Nếu một bước cập nhật có lỗi xác định, script cố phục hồi các máy đã đổi về bản stable trước đó. Nếu kết quả SSM không rõ, runner bị ngắt hoặc chưa chắc con trỏ stable đã được ghi, khóa `<environment>/inflight.json` có thể được giữ lại. Khi đó cần đối chiếu log workflow, lệnh SSM, trạng thái máy và ALB trước khi xử lý khóa. Job báo lỗi qua SNS sau khi đã lấy được AWS credentials.

## Biến GitHub cần đặt ở đâu?

Vào **Repository → Settings → Secrets and variables → Actions → Variables** để đặt các biến cấp repository. Với biến theo môi trường, vào **Settings → Environments → tên môi trường → Environment variables**. Các workflow hiện tại dùng `vars.*`, tức **Actions Variables**, không đọc từ `secrets.*` cho các tên dưới đây.

| Phạm vi | Biến cần có | Nguồn tham khảo |
| --- | --- | --- |
| Repository | `AWS_REGION`, `RELEASE_BUCKET`, `ECR_REPOSITORY_PREFIX` | Terraform output `github_repository_variables` của dev |
| Environment `publish` | `AWS_PUBLISH_ROLE_ARN` | Output `github_publish_role_arn` của dev |
| Environment `dev` | `AWS_DEPLOY_ROLE_ARN`, `APP_CONFIG_SECRET_ID`, `ALB_URL`, `LOG_GROUP`, `ALERT_TOPIC_ARN`, `EC2_INSTANCE_ID` | Output `github_deploy_variables` của dev |
| Environment `staging` và `production` | Các biến chung của dev, thay `EC2_INSTANCE_ID` bằng `ASG_NAME`, `TARGET_GROUP_ARN`, `DB_IDENTIFIER`, `ROLLOUT_ALARMS`, `MIN_SERVING_TARGETS` | Output `github_deploy_variables` của từng môi trường |
| Environment `production` | Thêm `STAGING_DRILL_EVIDENCE` | URL HTTPS tới biên bản diễn tập staging |

`OBSERVE_SECONDS` là biến tùy chọn của staging/production, mặc định 180. `ECR_REPOSITORY_PREFIX` là prefix dạng `<account>.dkr.ecr.<region>.amazonaws.com/<tên-prefix>`, chưa có hậu tố `-backend` hoặc `-web`. `RELEASE_BUCKET` là **tên bucket**, không phải ARN. Tạo bốn GitHub Environments `publish`, `dev`, `staging`, `production`; cho phép nhánh `dev`, và cấu hình người duyệt độc lập cho production. Trust policy OIDC của các AWS role phải khớp repo hiện tại, GitHub Environment tương ứng và nhánh `dev`.

| Environment | OIDC subject theo tên repo | Role được dùng |
| --- | --- | --- |
| `publish` | `repo:ThanhMiracle/orderly:environment:publish` | `AWS_PUBLISH_ROLE_ARN` |
| `dev` | `repo:ThanhMiracle/orderly:environment:dev` | `AWS_DEPLOY_ROLE_ARN` của dev |
| `staging` | `repo:ThanhMiracle/orderly:environment:staging` | `AWS_DEPLOY_ROLE_ARN` của staging |
| `production` | `repo:ThanhMiracle/orderly:environment:production` | `AWS_DEPLOY_ROLE_ARN` của production |

Terraform hiện còn cho phép biến thể subject dùng owner/repository ID tương ứng. ARN của bốn role là khác nhau; không lấy role dev để gán cho staging hay production.

## Vì sao `publish` hoặc `dev` bị “skipped”?

| Trường hợp | Kết quả | Cần kiểm tra |
| --- | --- | --- |
| Chạy trên pull request | `verify` chạy; `publish` và `dev` skip theo thiết kế | Merge/push lên `dev` khi muốn phát hành |
| Bấm **Run workflow** nhưng chọn `main` hoặc nhánh khác | `verify` có thể xanh; `publish` và deploy skip | Chọn nhánh `dev` trong hộp **Run workflow** |
| Chạy trên `dev` nhưng thiếu `ECR_REPOSITORY_PREFIX` cấp repository | `Export verified images` skip, không có release ID; `publish` và `dev` skip | Đặt biến này tại **Actions → Variables** cấp repository, rồi tạo lần chạy mới |
| `verify` lỗi | Các job phụ thuộc không chạy | Xem bước test/build/scan bị lỗi |
| `publish` lỗi | `dev` không chạy | Xem `AWS_PUBLISH_ROLE_ARN`, OIDC trust policy, ECR và S3 |
| Chạy **Deploy Orderly** từ nhánh khác `dev` | Job deploy skip | Chọn nhánh `dev` |

Ba biến `AWS_REGION`, `RELEASE_BUCKET`, `ECR_REPOSITORY_PREFIX` là **biến cấp repository**, dùng chung cho `publish` và các môi trường deploy trong cấu hình hiện tại. Đặt chúng chỉ trong Environment `dev` sẽ không giúp bước `Export verified images` của `verify`, vì `verify` không gắn Environment. Màn hình workflow báo `Success` dù chỉ có `verify` xanh và các job sau bị skip; hãy xem trạng thái từng job.

Các file chính: [workflow CI/CD](../.github/workflows/orderly.yml), [workflow deploy](../.github/workflows/deploy.yml), [hướng dẫn vận hành](../.github/DEPLOYMENT.md), [hướng dẫn Terraform](../terraform/terraform/DELIVERY.md).
