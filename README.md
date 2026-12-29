# CareNest-BE

Backend của ứng dụng chăm sóc người cao tuổi CareNest dùng Supabase Cloud. PostgreSQL lưu dữ liệu, Data API cung cấp truy vấn theo quyền và Edge Functions chạy TypeScript trên Deno. Kiến trúc dành Supabase Auth cho tài khoản và Storage cho tệp. Base Code hiện có một bảng metadata và một endpoint công khai.

## Cài đặt và liên kết

Cần Git, Node.js, npm và quyền truy cập dự án Supabase. Đã kiểm thử Node.js 22.16.0, npm 10.9.2 và Supabase CLI 2.122.1. CLI được cài theo repo. Các lệnh sau dùng PowerShell, trên macOS/Linux dùng `npm` và `npx` thay cho bản `.cmd`.

```powershell
git clone --branch develop https://github.com/lyhoainamm/CareNest-BE.git
Set-Location CareNest-BE
npm.cmd ci
npx.cmd supabase --version
npx.cmd supabase login
$projectRef = Read-Host "Project Reference ID trong Supabase Dashboard"
npx.cmd supabase link --project-ref $projectRef
```

Kiểm tra đúng dự án trước khi liên kết. Chỉ nhập thông tin xác thực vào lời nhắc của CLI. Không commit `.env`, mật khẩu, token hoặc `supabase/.temp/`. Function hiện tại không cần khóa Gemini.

## Migration và triển khai

Kiểm tra lịch sử và xem trước các migration đang chờ.

```powershell
npx.cmd supabase migration list --linked
npx.cmd supabase db push --linked --dry-run
```

Migration `20261228090549_create_app_metadata.sql` tạo bảng và bản ghi công khai đầu tiên. Nếu phiên bản đã có ở cột Remote, không chạy lại SQL thủ công. Chỉ khi đã duyệt toàn bộ migration đang chờ và cần áp dụng lên Cloud, chạy hai lệnh sau.

```powershell
npx.cmd supabase db push --linked
npx.cmd supabase migration list --linked
```

Khi cần phát hành function, chạy trong phiên PowerShell đã đặt `$projectRef`. Lệnh dùng API triển khai, không cần Docker.

```powershell
npx.cmd supabase functions deploy health-check --project-ref $projectRef --use-api
```

## Kiểm tra chỉ đọc

Trong PowerShell, nhập Project URL của cùng dự án. Lệnh đầu kiểm tra Edge Function, lệnh thứ hai đọc PostgreSQL qua Data API bằng Publishable Key.

```powershell
$url = (Read-Host "Project URL").TrimEnd('/')
Invoke-RestMethod -Method Get -Uri "$url/functions/v1/health-check"

$headers = @{ apikey = (Read-Host "Publishable Key") }
Invoke-RestMethod -Method Get -Headers $headers -Uri "$url/rest/v1/app_metadata?select=id,app_name,version&id=eq.1"
```

- Function trả HTTP 200, `success = true`, `service = CareNest Backend`, `status = healthy` và phiên bản. Function không truy vấn database.
- Data API cần trả đúng một dòng có `id = 1`, `app_name = CareNest` và phiên bản ban đầu `0.1.0`. Nếu trống, kiểm tra dự án, migration, quyền SELECT và policy. Một lần đọc thành công chưa xác minh toàn bộ RLS.

## Cấu trúc và phân quyền

- `supabase/config.toml` cấu hình môi trường cục bộ và function. Chỉ `health-check` có `verify_jwt = false`.
- `supabase/functions/` chứa từng function và mã chung trong `_shared/`. `supabase/tests/` dành cho kiểm thử.
- `supabase/migrations/` quản lý schema bằng SQL. Tạo migration mới cho thay đổi tiếp theo, giữ nguyên migration đã triển khai. `supabase/seed.sql` hiện chưa có dữ liệu nghiệp vụ.
- `anon` và `authenticated` chỉ được SELECT dòng metadata có `id = 1`. Không mở rộng policy công khai này sang dữ liệu gia đình hoặc sức khỏe.
- Với bảng nghiệp vụ, cấp GRANT tối thiểu, bật RLS rõ ràng và kiểm tra thành viên, vai trò theo từng gia đình. Xem [quy tắc migration](docs/database.md).
