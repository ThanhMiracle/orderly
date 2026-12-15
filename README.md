# Orderly

Ứng dụng đặt cà phê trước cho một chuỗi 3 cửa hàng. Khách đặt món trên web, theo dõi ly của mình được pha theo thời gian thực rồi ghé quầy lấy. Barista làm việc trên một bảng đơn cập nhật trực tiếp. Quản lý chỉnh thực đơn, chạy khuyến mãi và xem doanh thu.

## Cấu trúc thư mục

```
application/
  frontend/          React 18 + Vite, nginx phục vụ bản build
  backend/           Python 3.12 + FastAPI: API, worker, migration, seed, test
  scripts/           sinh ảnh minh hoạ cho thực đơn mẫu
  docker-compose.yml
  Makefile
terraform/
.github/workflows/
```

## Thành phần của ứng dụng

| Thành phần | Công nghệ | Vai trò |
| --- | --- | --- |
| Web | React, Vite, nginx | Giao diện cho khách, barista và quản lý. nginx chuyển `/api/*` tới API và `/media/*` tới kho ảnh |
| API | FastAPI, uvicorn | REST API dưới `/api`, cập nhật đơn trực tiếp bằng Server-Sent Events |
| Worker | Python | Xử lý việc nền từ Redis Stream: cộng doanh thu theo ngày, ghi biên nhận |
| Migrate | Python | Tạo bảng (file SQL trong `backend/migrations`) và nạp dữ liệu mẫu, rồi thoát |
| PostgreSQL | 16 | Người dùng, thực đơn, đơn hàng, đánh giá, khuyến mãi, doanh thu |
| Redis | 7 | Session đăng nhập, cache thực đơn, giới hạn số lần đăng nhập, pub/sub cho cập nhật trực tiếp, hàng đợi việc cho worker, xếp hạng món bán chạy |
| Kho ảnh | S3 API (LocalStack khi chạy local) | Ảnh món ăn: 15 ảnh mẫu do bước seed tải lên và ảnh quản lý upload |

API, worker và migrate dùng chung một Docker image, chỉ khác lệnh chạy.

## Chạy ứng dụng

Cần có Docker Desktop (đã kèm Docker Compose).

```bash
cd application
make up            # hoặc: docker compose up -d --build
```

Lần đầu mất vài phút để tải image và build. Khi xong:

- Ứng dụng: http://localhost:8080
- Tài liệu API (Swagger): http://localhost:8080/api/docs
- Kiểm tra sức khoẻ: http://localhost:8080/health (chỉ API) và http://localhost:8080/api/ready (API, PostgreSQL, Redis)

Các lệnh khác trong `application/`:

| Lệnh | Tác dụng |
| --- | --- |
| `make logs` | Xem log của tất cả container |
| `make test` | Chạy test API với PostgreSQL và Redis thật (dùng database riêng `orderly_test`) |
| `make down` | Dừng và xoá toàn bộ dữ liệu; lần `make up` sau sẽ nạp lại dữ liệu mẫu |

Sửa giao diện có hot reload (cần Node 22, stack vẫn chạy bằng `make up`):

```bash
cd application/frontend
npm install
npm run dev        # http://localhost:5173, tự chuyển /api và /media về :8080
```

### Tài khoản demo

| Vai trò | Email | Mật khẩu |
| --- | --- | --- |
| Khách hàng | `khach@orderly.vn` | `Khach@123` |
| Barista | `staff@orderly.vn` | `Staff@123` |
| Quản lý | `admin@orderly.vn` | `Admin@123` |

Trang đăng nhập có nút điền nhanh các tài khoản này. Mã giảm giá mẫu: `CHAOBAN` (20% đơn đầu tiên), `HAPPYHOUR` (15%), `DONLON` (10% cho đơn từ 150.000đ).

Mẹo: mở một cửa sổ đăng nhập khách và một cửa sổ ẩn danh đăng nhập barista, đặt đơn ở cửa sổ khách để thấy đơn xuất hiện và đổi trạng thái trực tiếp ở cả hai bên.

### Biến môi trường của backend

| Biến | Ý nghĩa | Mặc định |
| --- | --- | --- |
| `DATABASE_URL` | Chuỗi kết nối PostgreSQL. Có thể thay bằng `DB_HOST`, `DB_PORT`, `DB_NAME` và `DB_SECRET` (JSON có `username`, `password`) | |
| `REDIS_URL` | Chuỗi kết nối Redis (`redis://` hoặc `rediss://` khi có TLS) | `redis://localhost:6379/0` |
| `STORAGE` | `s3` hoặc `local` (thư mục, dùng cho test) | `local` |
| `MEDIA_BUCKET` | Bucket chứa ảnh, ảnh nằm dưới tiền tố `media/` | |
| `S3_ENDPOINT_URL` | Chỉ đặt khi dùng S3 giả lập như LocalStack | |
| `COOKIE_SECURE` | `true` để cookie chỉ gửi qua HTTPS | `true` |
| `ALLOWED_ORIGINS` | Danh sách origin cho CORS, chỉ cần khi web và API khác domain | |
| `APP_VERSION` | Phiên bản hiển thị ở `/health` | `dev` |

Frontend đọc `public/config.js` lúc chạy: để `apiBase` rỗng khi web và API cùng domain, hoặc đặt URL của API nếu khác domain.

### Docker Compose trên EC2 với S3, RDS và ElastiCache

File `application/docker-compose.ec2.yml` chạy web, hai API, worker và migrate. Terraform tạo bucket S3 riêng tư, RDS PostgreSQL, secret chứa trường `database_url` và một node ElastiCache Valkey trong VPC. Security group của cache cho phép EC2 kết nối qua TLS trên cổng 6379. Lấy URL cho `REDIS_URL` bằng lệnh `terraform -chdir=terraform/terraform/dev output -raw redis_url` từ thư mục gốc của repo.

Trên EC2, sao chép `.env.aws.example` thành `.env.aws`. Điền `APP_SECRET_ID` và `MEDIA_BUCKET` từ output `db_secret_arn` và `media_bucket_name` của Terraform, cùng vùng AWS và URL ElastiCache. Mã hóa phần tên người dùng hoặc mật khẩu trong URL nếu có ký tự đặc biệt. Đặt `COOKIE_SECURE=true` khi truy cập qua HTTPS. Compose mặc định chỉ chạy migration. Đặt `SEED_DEMO_DATA=true` để tạo dữ liệu mẫu và tài khoản có mật khẩu đã biết trong môi trường demo riêng tư.

```bash
cd application
cp .env.aws.example .env.aws
# Điền thông tin AWS vào .env.aws trước khi chạy lệnh sau.
docker compose --env-file .env.aws -f docker-compose.ec2.yml up -d --build
curl -fsS http://localhost:8080/api/ready
```

IAM role của EC2 cần quyền đọc secret, giải mã qua KMS nếu secret dùng khóa tự quản lý, và đọc/ghi đối tượng S3 dưới `media/`. Backend đọc ảnh từ bucket bằng IAM role và phục vụ qua `/media/items/`. Terraform hiện có cấu hình IAM role và IMDSv2 với response hop limit là `2`. EC2 cần kết nối đến registry và kho gói để build image. Khi dùng private subnet hiện tại, có thể bật NAT bằng `nat_gateway_enabled`. [Gắn IAM role vào EC2](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/attach-iam-role.html) · [Cấu hình IMDS](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/configuring-instance-metadata-options.html)

### GitHub Actions triển khai lên EC2

[Workflow Orderly CI/CD](.github/workflows/orderly.yml) chạy pytest với PostgreSQL 16 và Redis 7 rồi build hai image Linux x86_64. Khi chưa cấu hình `ECR_REPOSITORY_PREFIX`, workflow dừng sau khi kiểm tra bản build. Pull request luôn chỉ chạy CI.

Khi đã cấu hình ECR, mỗi lần push lên `dev` sẽ kích hoạt quy trình kiểm thử, build và đẩy image backend và web lên ECR. Tag gồm mã commit, ID lần chạy và số lần thử. Systems Manager gửi hai file Compose từ cùng commit tới EC2. EC2 dùng IAM role để kéo hai image theo tag rồi chạy Docker Compose. Quyền deploy cho phép chạy lệnh với quyền root trên máy này, vì vậy hãy giới hạn quyền push vào `dev`.

**Cấu hình một lần**

1. Trong `terraform/terraform/env/dev.tfvars`, đặt `github_deploy_repository` theo định dạng OIDC của repo, ví dụ `"nilnguyen2k/orderly"` hoặc `"nilnguyen2k@OWNER_ID/orderly@REPO_ID"` với ID số. Dùng `gh api repos/nilnguyen2k/orderly --jq '[.owner.id, .id]'` để lấy hai ID. Nếu tài khoản AWS đã có provider `token.actions.githubusercontent.com` với audience `sts.amazonaws.com`, đặt `create_github_oidc_provider = false`. [Định dạng OIDC của GitHub](https://docs.github.com/en/actions/reference/security/oidc#immutable-subject-claims)
2. Khi sẵn sàng tạo hai repository ECR riêng tư, đặt `enable_ecr = true` trong cùng file. Từ `terraform/terraform`, chạy `make prepare-docker`, `make init ENV=dev`, `make plan ENV=dev`, xem kế hoạch rồi chạy `make apply ENV=dev` và `make output ENV=dev`. Role chỉ tin cậy nhánh `dev`.
3. Mở phiên SSM bằng lệnh từ output `ec2_ssm_command`. Chạy `sudo install -d -m 700 /opt/orderly` và `sudoedit /opt/orderly/.env.aws`. Điền các giá trị theo [mẫu](application/.env.aws.example), đặt `APP_PORT=80` theo `alb_target_port` của dev, rồi chạy `sudo chmod 600 /opt/orderly/.env.aws`. Kiểm tra kết nối ElastiCache như hướng dẫn ở trên. Giữ URL Redis trên EC2.
4. Trong GitHub → Settings → Secrets and variables → Actions → Variables, tạo các biến repository sau.

| Biến GitHub | Giá trị |
| --- | --- |
| `AWS_DEPLOY_ROLE_ARN` | Output `github_deploy_role_arn` |
| `AWS_REGION` | `ap-southeast-1` theo `aws_region` của dev |
| `EC2_INSTANCE_ID` | Output `ec2_instance_id` |
| `ECR_REPOSITORY_PREFIX` | Output `ecr_repository_prefix`, ví dụ `123456789012.dkr.ecr.ap-southeast-1.amazonaws.com/team-orderly-dev`. Workflow tự thêm `-backend` và `-web`. |

Sau khi push lên `dev`, xem job `deploy` và kiểm tra `/api/ready` tại URL từ output `alb_url`. Khi thay đổi cấu hình máy chủ, có thể chạy lại workflow trên commit mới nhất của `dev`. Job ghi ID lệnh SSM để tra log. Compose tạo lại container nên ứng dụng có thể gián đoạn ngắn. Nếu khởi động hoặc kiểm tra sẵn sàng thất bại, script thử khôi phục bản ứng dụng thành công gần nhất trên máy. Các migration đã commit vẫn có hiệu lực, nên thay đổi schema cần tương thích với bản trước.

EC2 cần kết nối HTTPS tới ECR. Cấu hình dev bật NAT. Khi bật ECR, Terraform cho phép tải các lớp image từ bucket do AWS quản lý qua S3 gateway endpoint của VPC. Biến `MEDIA_BUCKET` trong `/opt/orderly/.env.aws` dành cho ảnh thực đơn. [Kết nối ECR trong VPC](https://docs.aws.amazon.com/AmazonECR/latest/userguide/vpc-endpoints.html)

**Nạp dữ liệu mẫu khi triển khai để kiểm thử**

Trong GitHub Actions, chọn **Orderly CI/CD → Run workflow**, chọn nhánh `dev` và đánh dấu **Seed demo data**. Với lần chạy thủ công, ô này quyết định có nạp dữ liệu mẫu hay không. Để tự động nạp khi push lên `dev`, đặt biến repository `SEED_DEMO_DATA=true`. Nếu chưa đặt biến này, lần push dùng cấu hình trong `/opt/orderly/.env.aws`.

Sau khi migration thành công, bước seed kiểm tra bảng `menu_items`. Nếu bảng đã có món, bước này bỏ qua việc nạp dữ liệu. Dữ liệu mẫu gồm tài khoản quản trị có mật khẩu công khai, nên chỉ bật trong môi trường kiểm thử giới hạn truy cập. Bỏ chọn ở lần triển khai tiếp theo vẫn giữ các tài khoản đã tạo.

## Tính năng theo nhóm người dùng

### Khách hàng
- Đăng ký, đăng nhập, đăng xuất. Mật khẩu băm bằng scrypt, phiên đăng nhập lưu trong Redis, cookie `HttpOnly`.
- Xem thực đơn theo danh mục, tìm kiếm không dấu, sắp xếp theo giá hoặc đánh giá.
- Xem chi tiết món, chọn size (S, M, L), lượng đường, lượng đá, số lượng.
- Giỏ hàng lưu trên trình duyệt, chọn cửa hàng nhận, ghi chú, nhập mã giảm giá.
- Đặt đơn, theo dõi trạng thái trực tiếp: chờ xác nhận, đang pha, sẵn sàng lấy, hoàn tất.
- Huỷ đơn khi quán chưa bắt đầu pha.
- Lịch sử đơn, món yêu thích, đánh giá món đã nhận, tích điểm (10.000đ = 1 điểm) và hạng thành viên.

### Barista
- Bảng đơn 3 cột: đơn mới, đang pha, chờ khách lấy. Đơn mới hiện ra ngay, không cần tải lại trang.
- Chuyển đơn sang bước tiếp theo hoặc huỷ. Hai người bấm cùng lúc thì chỉ một thao tác được nhận.
- Lọc theo cửa hàng, đơn chờ quá 10 phút được đánh dấu.

### Quản lý
- Dashboard: doanh thu và số đơn theo ngày, doanh thu theo cửa hàng, món bán chạy, số đơn đang xử lý. Tự cập nhật khi có đơn mới.
- Thực đơn: thêm, sửa món, upload ảnh, bật tắt "tạm hết", đánh dấu món gợi ý.
- Khuyến mãi: tạo mã, giới hạn mức giảm, đơn tối thiểu, chỉ dùng cho đơn đầu, bật tắt và xem số lần đã dùng.
- Người dùng: xem danh sách, số đơn, điểm và đổi vai trò khách, nhân viên, quản lý.

## API chính

Xem đầy đủ tại `/api/docs`.

| Nhóm | Endpoint |
| --- | --- |
| Đăng nhập | `POST /api/auth/register`, `POST /api/auth/login`, `POST /api/auth/logout`, `GET /api/auth/me` |
| Thực đơn | `GET /api/menu`, `GET /api/menu/popular`, `GET /api/menu/items/{id}`, `POST /api/menu/items/{id}/reviews`, `GET /api/stores` |
| Khách | `GET/PUT/DELETE /api/me/favorites`, `POST /api/promotions/validate` |
| Đơn hàng | `POST /api/orders`, `GET /api/orders`, `GET /api/orders/{code}`, `POST /api/orders/{code}/cancel`, `GET /api/events` (SSE) |
| Barista | `GET /api/staff/orders`, `POST /api/staff/orders/{code}/status` |
| Quản lý | `/api/admin/items`, `/api/admin/uploads`, `/api/admin/promotions`, `/api/admin/stats`, `/api/admin/users` |
| Sức khoẻ | `GET /health`, `GET /api/ready` |
