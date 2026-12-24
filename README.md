# Orderly

Ứng dụng đặt cà phê trước cho một chuỗi cửa hàng. Khách đặt món trên web, theo dõi ly của mình được pha theo thời gian thực rồi ghé quầy lấy. Barista làm việc trên một bảng đơn cập nhật trực tiếp. Quản lý thêm chi nhánh, phân công nhân viên, chỉnh thực đơn, chạy khuyến mãi và xem doanh thu.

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

### Đăng nhập bằng email hoặc số điện thoại

Trên trang đăng nhập, nhập email hoặc số điện thoại đăng nhập cùng với mật khẩu. Số Việt Nam có thể nhập dạng \`0901234567\` hoặc \`+84901234567\`. Trong **Tài khoản → Số điện thoại đăng nhập**, bạn có thể đặt hoặc đổi số bằng mật khẩu hiện tại.

Mỗi số điện thoại đăng nhập thuộc về một tài khoản. Tài khoản dùng chung số liên hệ có thể đăng nhập bằng email và chọn số đăng nhập riêng trong **Tài khoản**.

### Khôi phục mật khẩu

Khi đang đăng nhập, lưu số điện thoại tại **Tài khoản → Số điện thoại đăng nhập**. Sau đó vào **Mã khôi phục mật khẩu**, nhập mật khẩu hiện tại rồi lưu mã ở nơi an toàn. Mã chỉ hiển thị khi tạo và áp dụng cho số điện thoại đăng nhập hiện tại. Tạo mã mới hoặc đổi số điện thoại đăng nhập sẽ vô hiệu hóa mã cũ.

Khi quên mật khẩu, chọn **Quên mật khẩu?** trên trang đăng nhập, nhập số điện thoại đăng nhập hiện tại và mã đã lưu rồi đặt mật khẩu mới. Mã dùng một lần. Sau khi đăng nhập lại, bạn có thể tạo mã mới.

Sửa giao diện có hot reload (cần Node 22, stack vẫn chạy bằng `make up`):

```bash
cd application/frontend
npm install
npm run dev        # http://localhost:5173, tự chuyển /api và /media về :8080
```

### Tài khoản seed trên AWS

Sau migration, mỗi lần deploy đều chạy `application/backend/orderly/seed.py` với `APP_ENV` của môi trường đích.

| Môi trường | Tài khoản chính | Dữ liệu khác được thêm khi thiếu |
| --- | --- | --- |
| dev, staging | `admin@orderly.vn`, `staff@orderly.vn`, `khach@orderly.vn` | 6 khách mẫu, 3 cửa hàng, 4 danh mục, 15 món, 3 khuyến mãi, đánh giá, lịch sử đơn hàng 14 ngày, điểm và doanh thu |
| production | `admin@orderly.vn` | Không thêm dữ liệu mẫu |

1. Thêm `admin_password` (16–128 ký tự) vào `terraform/terraform/env/<môi-trường>.tfvars.secret` cùng với `db_password`. Dùng mật khẩu riêng cho từng môi trường. Giữ file này ngoài Git.
2. Nếu admin đã tồn tại và bạn muốn đổi mật khẩu, tăng `admin_password_version` trong `env/<môi-trường>.tfvars` từ giá trị mặc định `1` lên `2` cho lần đầu, rồi tăng tiếp mỗi lần đổi. Phiên bản 1 giữ mật khẩu của tài khoản đã tồn tại.
3. Plan và apply Terraform, sau đó deploy bản mới. Quá trình deploy chạy migration và seed. Thao tác `operation=seed` trên dev và staging dùng cấu hình đã ghim của bản ổn định, nên cần deploy để nhận phiên bản mật khẩu mới.

Trong Secrets Manager, secret có đuôi `-seed-accounts` lưu mật khẩu admin và số phiên bản. Staging dùng thêm secret `-demo-accounts` cho `staff` và `customer`. Nếu email admin đã thuộc vai trò khác, seed dừng để tránh cấp nhầm quyền. Seed giữ nguyên đơn và người dùng hiện có.

Ở dev, seed dùng lại mật khẩu local cho khách hàng và Barista, kể cả khi hai tài khoản mẫu đã tồn tại. Nút Quản lý chỉ điền email, còn mật khẩu admin lấy từ secret `-seed-accounts`. Ở staging, các nút chỉ điền email. Dùng trường `staff` hoặc `customer` trong secret `-demo-accounts` để đăng nhập hai vai trò tương ứng.

Khi cập nhật dev đang dùng secret `-demo-accounts`, deploy bản ứng dụng mới trước. Bản này sẽ cập nhật mật khẩu của hai tài khoản mẫu. Sau đó plan và apply Terraform để bỏ secret dev cũ, rồi deploy để dùng cấu hình mới không còn tham chiếu đến secret đó.

### Tài khoản demo của local và dev

| Vai trò | Email | Mật khẩu |
| --- | --- | --- |
| Khách hàng | `khach@orderly.vn` | `Khach@123` |
| Barista | `staff@orderly.vn` | `Staff@123` |
| Quản lý | `admin@orderly.vn` | Local dùng `Admin@123`. Dev dùng mật khẩu trong Secrets Manager. |

Trang đăng nhập có nút điền nhanh các tài khoản này. Mã giảm giá mẫu: `CHAOBAN` (20% đơn đầu tiên), `HAPPYHOUR` (15%), `DONLON` (10% cho đơn từ 150.000đ).

Để thử đặt đơn, mở một cửa sổ đăng nhập khách và một cửa sổ ẩn danh đăng nhập barista. Chọn đúng chi nhánh hiển thị trên quầy pha chế. Tài khoản barista mẫu được gán ban đầu cho Orderly Nguyễn Huệ.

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

Terraform lưu cấu hình chạy ứng dụng trong AWS Secrets Manager. Chỉnh `aws_region`, `alb_target_port`, `app_cookie_secure` và `app_seed_demo_data` trong `terraform/terraform/env/dev.tfvars`. Terraform lấy ARN của secret PostgreSQL, tên bucket S3 và URL ElastiCache từ các tài nguyên tương ứng. Sau khi apply, triển khai lại để EC2 đọc cấu hình mới.

Script triển khai bỏ qua file `.env`. EC2 đọc `APP_PORT` và mã phiên bản của secret cấu hình trước khi chạy Docker Compose. Khi khởi động, hai API, worker và migrate dùng IAM role của EC2 để đọc cùng phiên bản cấu hình từ Secrets Manager, sau đó lấy chuỗi kết nối PostgreSQL từ secret riêng qua `APP_SECRET_ID`. Backend đọc ảnh từ S3 bằng IAM role và phục vụ ảnh qua `/media/items/`.

### GitHub Actions triển khai lên EC2

Các workflow [dev](.github/workflows/dev.yml), [staging](.github/workflows/staging.yml) và [production](.github/workflows/production.yml) chạy từ `dev`, `staging` và `main`. Mỗi môi trường tự kiểm thử, build và publish vào cặp ECR riêng của mình. [Deploy Orderly](.github/workflows/deploy.yml) dùng ECR, Git và SSM Parameter Store để [rollback trong cùng môi trường](application/CI_CD_FLOW.md#5-rollback-và-sự-cố).

Xem [cấu hình và quy trình phục hồi](.github/DEPLOYMENT.md) trước khi bật CD. Luồng mới cần role OIDC theo GitHub Environment, hai repository ECR và các tài nguyên riêng của từng môi trường. Cấu hình một máy dev trước đây chưa đủ để chạy toàn bộ luồng này.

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
- Barista nhận thông báo, xem và xử lý đơn của chi nhánh được gán. Đơn chờ quá 10 phút được đánh dấu.
- Tin nhắn về đơn hàng đi theo chi nhánh của đơn. Hộp thư hỗ trợ chung và trạng thái bán của món vẫn dùng chung toàn chuỗi.

### Quản lý
- Dashboard: doanh thu và số đơn theo ngày, doanh thu theo cửa hàng, món bán chạy, số đơn đang xử lý. Tự cập nhật khi có đơn mới.
- Thực đơn: thêm, sửa món, upload ảnh, bật tắt "tạm hết", đánh dấu món gợi ý.
- Khuyến mãi: tạo mã, giới hạn mức giảm, đơn tối thiểu, chỉ dùng cho đơn đầu, bật tắt và xem số lần đã dùng.
- Người dùng: xem danh sách, số đơn, điểm và đổi vai trò khách, nhân viên, quản lý.

### Quản lý chi nhánh và phân công nhân viên

1. Vào **Quản trị → Chi nhánh → Thêm chi nhánh**, nhập tên riêng, địa chỉ, giờ mở và đóng cửa. Khách có thể chọn chi nhánh mới khi mở giỏ hàng.
2. Chọn **Sửa địa chỉ** trên chi nhánh cần cập nhật. Mã chi nhánh và liên kết tới các đơn cũ được giữ nguyên. Trang chi tiết đơn hiển thị địa chỉ hiện tại của chi nhánh.
3. Vào **Quản trị → Người dùng**. Chọn vai trò **Nhân viên** rồi chọn một chi nhánh trong cột **Chi nhánh**. Thay đổi được lưu ngay. Nhiều nhân viên có thể cùng phụ trách một chi nhánh.
4. Để chuyển nhân viên, chọn chi nhánh khác. Chọn **Chưa phân công** để ngừng nhận đơn. Người chưa được gán sẽ phải chờ quản lý phân công trước khi dùng quầy. Quản lý vẫn xem và lọc đơn của tất cả chi nhánh.
5. Chọn **Xóa** trên chi nhánh rồi xác nhận. Nếu chi nhánh còn đơn đang xử lý, hãy hoàn tất hoặc hủy các đơn trước. Sau khi xóa, chi nhánh biến mất khỏi danh sách nhận đơn, nhân viên trở về trạng thái **Chưa phân công** và lịch sử đơn vẫn xem được. Seed giữ nguyên trạng thái đã xóa.

Khi nâng cấp, chạy migration trước khi khởi động API mới như trong quy trình deploy hiện tại. Ngoài barista mẫu, các nhân viên có sẵn cần được quản lý phân công. Các lần seed sau giữ nguyên địa chỉ đã sửa, chi nhánh tự thêm và phân công hiện tại, kể cả khi đã bỏ gán.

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
| Chi nhánh và phân công | `POST /api/admin/stores`, `PATCH /api/admin/stores/{store_id}` (địa chỉ), `DELETE /api/admin/stores/{store_id}`, `PATCH /api/admin/users/{user_id}/store` (gửi `store_id` hoặc `null` để bỏ gán) |
| Sức khoẻ | `GET /health`, `GET /api/ready` |
