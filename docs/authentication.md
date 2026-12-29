# CareNest · Xác thực email bằng OTP

CareNest dùng Supabase Auth cho tài khoản email và mật khẩu. Mã OTP xác nhận đăng ký hoặc cho phép đặt lại mật khẩu. Đăng nhập thông thường vẫn dùng mật khẩu.

## Luồng xác thực

| Thao tác | Xử lý | Kết quả |
|---|---|---|
| Đăng ký | Gọi `signUp` với email và mật khẩu tối thiểu 8 ký tự. Nhập mã 6 số rồi gọi `verifyOtp` với email, mã và loại `signup`. | Khi có phiên hợp lệ, mở Home. |
| Đăng nhập | Gọi `signInWithPassword` sau khi xác nhận email. | Duy trì phiên bằng SecureStore. Đăng xuất bằng `signOut`. |
| Quên mật khẩu | Gọi `resetPasswordForEmail` không kèm liên kết chuyển hướng. Xác minh bằng `verifyOtp` loại `recovery`. | Phiên khôi phục chỉ mở form đổi mật khẩu trên ứng dụng, kể cả khi mở lại. |
| Đặt lại | Kiểm tra hai lần nhập khớp nhau, gọi `updateUser` với mật khẩu mới rồi đăng xuất phiên hiện tại. | Trở về màn hình đăng nhập. |

Mã hết hạn sau 300 giây. Sau 60 giây, dùng `resend` loại `signup` để gửi lại mã đăng ký hoặc gọi lại `resetPasswordForEmail` cho khôi phục. Hạn mức của dịch vụ vẫn áp dụng. Không ghi mã, mật khẩu hoặc token vào log.

## Chạy local

1. Cài Node.js, Docker và khởi động Docker. Tại thư mục gốc CareNest-BE, chạy `npm.cmd ci`.
2. Kiểm tra [cấu hình](../supabase/config.toml). Nếu dịch vụ local đang chạy, dùng `npx.cmd supabase stop` rồi `npx.cmd supabase start` để nạp lại cấu hình và mẫu email.
3. Dùng `npx.cmd supabase status` để tìm URL API, khóa công khai và hộp thư thử nghiệm local. Không chia sẻ toàn bộ đầu ra. Trỏ ứng dụng thử nghiệm đến đúng dự án local. Trên điện thoại thật, dùng địa chỉ máy phát triển mà thiết bị truy cập được.
4. Đăng ký bằng tài khoản thử nghiệm. Mở hộp thư local để lấy mã. SMTP local thu thư thử nghiệm, không cần thông tin SMTP thật.

## Thiết lập Cloud thủ công

Cấu hình local không tự cập nhật Cloud. Trong Supabase Dashboard, chọn đúng dự án rồi kiểm tra mục Authentication.

1. Bật đăng ký, nhà cung cấp Email và xác nhận email. Đặt mật khẩu tối thiểu 8 ký tự, OTP dài 6 số, thời hạn 300 giây và khoảng cách gửi 60 giây.
2. Trong Email Templates, đối chiếu từng tiêu đề và nội dung HTML bên dưới. Giữ nguyên biến `{{ .Token }}` trong thân thư. Không đặt mã trong tiêu đề.
3. Trong SMTP Settings, bật SMTP tùy chỉnh khi cần gửi thư thật. Dùng tên gửi CareNest và địa chỉ dịch vụ thuộc tên miền đã xác minh. Nhập máy chủ, cổng, thông tin đăng nhập và thiết lập TLS theo nhà cung cấp. Chỉ nhập thông tin bí mật trong kênh quản trị bảo mật. Kiểm tra hạn mức gửi của dự án và nhà cung cấp trước khi thử.

| Mẫu trên Dashboard | Tiêu đề | Nội dung |
|---|---|---|
| Confirm signup | Xác nhận email CareNest | [confirmation.html](../supabase/templates/confirmation.html) |
| Reset password | Đặt lại mật khẩu CareNest | [recovery.html](../supabase/templates/recovery.html) |

## Checklist kiểm thử

- [ ] Mật khẩu 7 ký tự bị từ chối. Mật khẩu hợp lệ từ 8 ký tự và xác nhận khớp được chấp nhận.
- [ ] Chưa xác nhận email thì chưa vào Home. Mã đăng ký đúng tạo phiên. Đăng xuất và đăng nhập lại thành công.
- [ ] Cả hai thư hiển thị đúng tiếng Việt, mã 6 số kể cả số 0 đầu và thời hạn 5 phút.
- [ ] Mã sai, đã dùng, sai luồng hoặc quá 300 giây bị từ chối. Kiểm tra gửi lại trước và sau 60 giây, giới hạn gửi và mất mạng.
- [ ] Mở lại ứng dụng trong lúc khôi phục vẫn ở form đổi mật khẩu. Sau khi đổi thành công, phiên hiện tại đăng xuất. Mật khẩu cũ thất bại, mật khẩu mới đăng nhập được.

Tham khảo [mẫu email Supabase](https://supabase.com/docs/guides/auth/auth-email-templates), [cấu hình local](https://supabase.com/docs/guides/local-development/customizing-email-templates) và [SMTP](https://supabase.com/docs/guides/auth/auth-smtp).
