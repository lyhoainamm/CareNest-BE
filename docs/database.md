# Quy tắc migration của CareNest

Cấu hình dự kiến trên Supabase Cloud gồm Data API bật, tự cấp quyền API cho bảng mới tắt và tự bật RLS cho bảng mới bật. Các thiết lập này cần được kiểm tra trên Cloud khi liên kết dự án.

Với mỗi bảng nghiệp vụ, thực hiện trong migration tương ứng ở `supabase/migrations/`:

1. Bật RLS rõ ràng bằng `ALTER TABLE … ENABLE ROW LEVEL SECURITY`.
2. Viết policy cho từng thao tác. Kiểm tra thành viên và vai trò trong đúng gia đình, kể cả khi ghi hoặc đổi dữ liệu. Dùng `USING` và `WITH CHECK` phù hợp. Admin không mặc định được đọc dữ liệu sức khỏe.
3. Cấp quyền tối thiểu bằng `GRANT` cho đúng vai trò và thao tác cần thiết.
4. Kiểm thử với hai gia đình khác nhau. Xác nhận người có quyền thao tác được và người ngoài gia đình không thể đọc, sửa hoặc chuyển dữ liệu giữa các gia đình.
