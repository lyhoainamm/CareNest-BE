# CareNest · Tài liệu thiết kế MVP

CareNest hỗ trợ gia đình chăm sóc người cao tuổi tại nhà. Bắt đầu với [quy tắc nghiệp vụ](business-rules.md) và [nhật ký quyết định](decision-log.md). Khi hình minh họa khác nội dung cập nhật, dùng đặc tả văn bản để nghiệm thu.

## 1. Mô hình dữ liệu

[Kiến trúc database](database.md) · [ERD và ràng buộc](erd.md) · [DBML](erd.dbml) · [Từ điển dữ liệu](data-dictionary.md)

![Quan hệ giữa các bảng CareNest](images/erd.png)

## 2. Phân quyền theo gia đình

Đối chiếu [ma trận quyền, RLS và các tình huống nghiệm thu](permissions.md). Thử so sánh quyền của người chăm sóc trước và sau khi thu hồi phân công.

![Quyền của ba vai trò trong gia đình](images/permissions.png)

## 3. Trải nghiệm người cao tuổi

[Xem mô tả sáu màn hình](wireframes.md) · [Tệp mở prototype](wireframes/index.html)

![Tổng quan sáu màn hình dành cho người cao tuổi](images/wireframes.png)

1. Tải ZIP repository và giải nén, giữ nguyên thư mục `docs/wireframes/` cùng ảnh, CSS và JavaScript.
2. Mở `docs/wireframes/index.html` bằng trình duyệt trên máy. GitHub chỉ hiển thị mã nguồn khi mở liên kết HTML.
3. Chọn một thao tác để vào chế độ tương tác, thử mở lịch thuốc và xác nhận uống. Tải lại trang để đặt lại dữ liệu minh họa.
